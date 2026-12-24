// deno test supabase/functions/push-dispatch/
// Runs without Apple and without a network: keys are generated here and every
// request goes to a fake fetch.
import { deepStrictEqual as equal, ok } from "node:assert";
import { host, providerToken, send, TokenCache } from "./apns.ts";
import { handle, loggable, sameSecret, secretKey } from "./handler.ts";
import { type Claimed, clip, type ListNews, listPushes, pushes, taskList, text, whoAdded } from "./message.ts";

const pair = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
const pkcs8 = new Uint8Array(await crypto.subtle.exportKey("pkcs8", pair.privateKey));
const pem = `-----BEGIN PRIVATE KEY-----\n${btoa(String.fromCharCode(...pkcs8))}\n-----END PRIVATE KEY-----`;
const key = { teamID: "TEAM123456", keyID: "KEY1234567", privateKey: pem };

function decode(part: string) {
  return JSON.parse(atob(part.replace(/-/g, "+").replace(/_/g, "/")));
}

function fromBase64url(text: string): Uint8Array<ArrayBuffer> {
  const binary = atob(text.replace(/-/g, "+").replace(/_/g, "/"));
  return Uint8Array.from(binary, (character) => character.charCodeAt(0));
}

const group: Claimed = {
  household: "h1",
  household_name: "Zuhause",
  user_name: "Anna",
  items: [{ task: "t1", day: "2026-12-16", title: "Wäsche", points: 3, list: "Wohnung" }],
  devices: [
    { token: "aa".repeat(32), environment: "production", alert: true },
    { token: "bb".repeat(32), environment: "sandbox", alert: false },
  ],
};

Deno.test("provider token is a valid ES256 JWT", async () => {
  const token = await providerToken(key, 1_800_000_000);
  const [header, claims, signature] = token.split(".");
  equal(decode(header), { alg: "ES256", kid: "KEY1234567" });
  equal(decode(claims), { iss: "TEAM123456", iat: 1_800_000_000 });
  const valid = await crypto.subtle.verify(
    { name: "ECDSA", hash: "SHA-256" }, pair.publicKey, fromBase64url(signature),
    new TextEncoder().encode(`${header}.${claims}`),
  );
  ok(valid);
});

Deno.test("key pasted with \\n instead of line breaks works", async () => {
  const token = await providerToken({ ...key, privateKey: pem.replace(/\n/g, "\\n") }, 1);
  equal(token.split(".").length, 3);
});

Deno.test("provider token is renewed after 40 minutes, not before", async () => {
  const cache = new TokenCache(key);
  const first = await cache.get(1000);
  equal(await cache.get(1000 + 39 * 60), first);
  const renewed = await cache.get(1000 + 41 * 60);
  ok(renewed !== first);
  equal(decode(renewed.split(".")[1]).iat, 1000 + 41 * 60);
});

Deno.test("texts", () => {
  equal(text(group), { title: "Wohnung", body: "Anna hat Wäsche gemacht (+3)" });
  equal(taskList(["A", "B"]), "A und B");
  equal(taskList(["A", "B", "C"]), "A, B und C");
  equal(taskList(["A", "B", "C", "D", "E"]), "A, B und 3 weitere Aufgaben");
  const several: Claimed = {
    ...group,
    user_name: " ",
    items: [
      { task: "t1", day: "2026-12-16", title: "Spülmaschine", points: 1, list: "Wohnung" },
      { task: "t1", day: "2026-12-16", title: "Spülmaschine", points: 1, list: "Wohnung" },
      { task: "t2", day: "2026-12-16", title: "Rasen", points: 4, list: "Garten" },
    ],
  };
  // Same task twice: named once, counted twice. Two lists: household name.
  equal(text(several), { title: "Zuhause", body: "Jemand hat Spülmaschine und Rasen gemacht (+6)" });
  equal(text({ ...several, household_name: null }).title, "Haushalt");
});

Deno.test("alert for others, silent for the rest", () => {
  const [alert, silent] = pushes(group);
  equal(alert.kind, "alert");
  equal(alert.payload, {
    aps: {
      alert: { title: "Wohnung", body: "Anna hat Wäsche gemacht (+3)" },
      sound: "default",
      "thread-id": "chores-h1",
      "content-available": 1,
    },
    vita: { kind: "chores", done: [{ task: "t1", day: "2026-12-16" }] },
  });
  equal(silent.kind, "background");
  equal(silent.environment, "sandbox");
  equal(silent.payload, {
    aps: { "content-available": 1 },
    vita: { kind: "chores", done: [{ task: "t1", day: "2026-12-16" }] },
  });
  equal(pushes({ ...group, items: [] }), []);
});

Deno.test("payload stays small with many tasks", () => {
  const many: Claimed = {
    ...group,
    items: Array.from({ length: 200 }, (_, index) => ({
      task: crypto.randomUUID(), day: "2026-12-16", title: `Aufgabe ${index} mit langem Namen`, points: 5,
      list: "Wohnung",
    })),
  };
  const [alert] = pushes(many);
  ok(new TextEncoder().encode(JSON.stringify(alert.payload)).length < 4096);
});

Deno.test("long names and titles are cut, payload stays small", () => {
  const long = "Ä".repeat(5000);
  const huge: Claimed = {
    ...group,
    household_name: long,
    user_name: long,
    items: Array.from({ length: 200 }, (_, index) => ({
      task: crypto.randomUUID(), day: "2026-12-16", title: `${index}${long}`, points: 5, list: long,
    })),
  };
  const [alert, silent] = pushes(huge);
  for (const push of [alert, silent]) ok(new TextEncoder().encode(JSON.stringify(push.payload)).length < 4096);
  const { title } = text(huge);
  equal(Array.from(title).length, 40);
  ok(title.endsWith("…"));
  equal(clip("  Wäsche  "), "Wäsche");
  // Characters, not UTF-16 units: an emoji is not cut in half.
  equal(clip("😀".repeat(50), 3), "😀😀…");
});

type Call = { url: string; init: RequestInit };

function fakeFetch(answer: (call: Call) => Response) {
  const calls: Call[] = [];
  const request = ((url: string, init: RequestInit) => {
    const call = { url: String(url), init };
    calls.push(call);
    return Promise.resolve(answer(call));
  }) as typeof fetch;
  return { calls, request };
}

Deno.test("send uses the right host and headers", async () => {
  equal(host("sandbox"), "https://api.sandbox.push.apple.com");
  const { calls, request } = fakeFetch(() => new Response(null, { status: 200 }));
  const [alert, silent] = pushes(group);
  const sent = await send(alert, "de.example", "jwt", 100, request);
  equal(sent, { token: alert.token, status: 200, reason: undefined, invalid: false });
  equal(calls[0].url, `https://api.push.apple.com/3/device/${alert.token}`);
  const headers = calls[0].init.headers as Record<string, string>;
  equal(headers.authorization, "bearer jwt");
  equal(headers["apns-topic"], "de.example");
  equal(headers["apns-push-type"], "alert");
  equal(headers["apns-priority"], "10");
  equal(headers["apns-expiration"], "3700");
  await send(silent, "de.example", "jwt", 100, request);
  equal(calls[1].url, `https://api.sandbox.push.apple.com/3/device/${silent.token}`);
  equal((calls[1].init.headers as Record<string, string>)["apns-priority"], "5");
  equal((calls[1].init.headers as Record<string, string>)["apns-push-type"], "background");
});

Deno.test("which answers remove a token", async () => {
  const cases: [number, string, boolean][] = [
    [410, "Unregistered", true],
    [400, "BadDeviceToken", true],
    [400, "DeviceTokenNotForTopic", true],
    [400, "PayloadTooLarge", false],
    [403, "ExpiredProviderToken", false],
    [429, "TooManyRequests", false],
  ];
  for (const [status, reason, invalid] of cases) {
    const { request } = fakeFetch(() => new Response(JSON.stringify({ reason }), { status }));
    const outcome = await send(pushes(group)[0], "de.example", "jwt", 1, request);
    equal([outcome.reason, outcome.invalid], [reason, invalid], `${status} ${reason}`);
  }
});

Deno.test("secret comparison", () => {
  ok(sameSecret("abc", "abc"));
  ok(!sameSecret("abd", "abc"));
  ok(!sameSecret("ab", "abc"));
  ok(!sameSecret("abcd", "abc"));
  ok(!sameSecret("", "abc"));
});

Deno.test("secret key: new keys first, legacy as fallback", () => {
  equal(secretKey(from({ SUPABASE_SECRET_KEYS: '{"default":"sb_secret_x"}', SUPABASE_SERVICE_ROLE_KEY: "ey" })),
    "sb_secret_x");
  equal(secretKey(from({ SUPABASE_SERVICE_ROLE_KEY: "eyJ" })), "eyJ");
  equal(secretKey(from({ SUPABASE_SECRET_KEYS: "kaputt" })), undefined);
});

const from = (values: Record<string, string>) => (name: string): string | undefined => values[name];

const env: Record<string, string> = {
  PUSH_DISPATCH_SECRET: "geheim",
  APNS_TEAM_ID: key.teamID,
  APNS_KEY_ID: key.keyID,
  APNS_PRIVATE_KEY: key.privateKey,
  SUPABASE_URL: "https://projekt.supabase.co",
  SUPABASE_SECRET_KEYS: '{"default":"sb_secret_test"}',
};

const dispatch = (headers: Record<string, string>, method = "POST") =>
  new Request("https://projekt.supabase.co/functions/v1/push-dispatch", { method, headers });

Deno.test("refuses callers without the secret, claims nothing", async () => {
  const { calls, request } = fakeFetch(() => new Response("[]"));
  equal((await handle(dispatch({}), from(env), request)).status, 401);
  equal((await handle(dispatch({ "x-dispatch-secret": "falsch" }), from(env), request)).status, 401);
  equal((await handle(dispatch({ "x-dispatch-secret": "geheim" }, "GET"), from(env), request)).status, 405);
  // Without a configured secret nobody gets in, not even with an empty header.
  const noSecret = { ...env, PUSH_DISPATCH_SECRET: "" };
  equal((await handle(dispatch({ "x-dispatch-secret": "" }), from(noSecret), request)).status, 500);
  equal(calls.length, 0);
});

Deno.test("without an APNs key nothing is claimed", async () => {
  const { calls, request } = fakeFetch(() => new Response("[]"));
  const missing = { ...env, APNS_PRIVATE_KEY: "" };
  equal((await handle(dispatch({ "x-dispatch-secret": "geheim" }), from(missing), request)).status, 500);
  equal(calls.length, 0);
});

Deno.test("claims, sends and removes tokens Apple rejects", async () => {
  const { calls, request } = fakeFetch((call) => {
    if (call.url.endsWith("/rpc/push_claim")) return new Response(JSON.stringify([group]));
    if (call.url.endsWith("/rpc/list_news_claim")) return new Response("[]");
    if (call.url.endsWith("/rpc/push_forget_tokens")) return new Response("1");
    if (call.url.includes("sandbox")) return new Response(JSON.stringify({ reason: "BadDeviceToken" }), { status: 400 });
    return new Response(null, { status: 200 });
  });
  const response = await handle(dispatch({ "x-dispatch-secret": "geheim" }), from(env), request);
  equal(response.status, 200);
  equal(await response.json(), { groups: 1, lists: 0, sent: 1, failed: 1, removed: 1 });
  const claim = calls[0];
  equal(claim.url, "https://projekt.supabase.co/rest/v1/rpc/push_claim");
  const claimHeaders = claim.init.headers as Record<string, string>;
  equal(claimHeaders.apikey, "sb_secret_test");
  // A new secret key is no JWT and must not go into Authorization.
  equal(claimHeaders.Authorization, undefined);
  const forget = calls.find((call) => call.url.endsWith("/rpc/push_forget_tokens"));
  equal(JSON.parse(String(forget?.init.body)), { tokens: ["bb".repeat(32)] });
});

Deno.test("legacy service_role key also goes into Authorization", async () => {
  const legacy = { ...env, SUPABASE_SECRET_KEYS: "", SUPABASE_SERVICE_ROLE_KEY: "eyJlegacy" };
  const { calls, request } = fakeFetch(() => new Response("[]"));
  equal((await handle(dispatch({ "x-dispatch-secret": "geheim" }), from(legacy), request)).status, 200);
  equal((calls[0].init.headers as Record<string, string>).Authorization, "Bearer eyJlegacy");
  equal(calls.map((call) => call.url.split("/").pop()), ["push_claim", "list_news_claim"]);
});

Deno.test("a failed claim sends nothing", async () => {
  const { calls, request } = fakeFetch(() => new Response("nope", { status: 500 }));
  equal((await handle(dispatch({ "x-dispatch-secret": "geheim" }), from(env), request)).status, 502);
  equal(calls.length, 1);
});

Deno.test("network errors are logged without the device token", () => {
  const token = "ab".repeat(32);
  const url = `https://api.push.apple.com/3/device/${token}`;
  const older = new TypeError(`error sending request for url (${url}): connection closed`);
  const newer = new TypeError("fetch failed", { cause: new Error(`error sending request for url (${url})`) });
  for (const error of [older, newer]) {
    const text = loggable(error);
    ok(!text.includes(token), text);
    ok(text.includes("<token>"), text);
  }
});

const news: ListNews = {
  household: "00000000-0000-4000-8000-000000000001",
  area: "shopping",
  authors: ["Anna"],
  expires_in: 14400,
  devices: [
    { token: "cc".repeat(32), environment: "production" },
    { token: "dd".repeat(32), environment: "sandbox" },
  ],
};

Deno.test("list news: who", () => {
  equal(whoAdded(["Anna"]), "Anna hat");
  equal(whoAdded(["Anna", "Ben"]), "Anna und Ben haben");
  equal(whoAdded(["Anna", "Ben", "Cem"]), "Anna und 2 weitere haben");
  equal(whoAdded([""]), "Jemand hat");
  equal(whoAdded([]), "Jemand hat");
  equal(whoAdded(["", "Ben"]), "Ben und jemand anderes haben");
  equal(whoAdded(["", "Ben", ""]), "Ben und 2 weitere haben");
  equal(whoAdded([" ", ""]), "Mehrere Personen haben");
  equal(Array.from(whoAdded(["Ä".repeat(500)])).length, 40 + " hat".length);
});

Deno.test("list news: payload and headers", async () => {
  const id = `shopping-${news.household}`;
  const [first, second] = listPushes(news);
  equal(first.payload, {
    aps: {
      alert: { title: "Einkauf", body: "Anna hat etwas auf die Einkaufsliste gesetzt." },
      sound: "default",
      "thread-id": id,
      "interruption-level": "active",
    },
    vita: { kind: "list_news", area: "shopping", household: news.household },
  });
  equal(second.environment, "sandbox");
  const { calls, request } = fakeFetch(() => new Response(null, { status: 200 }));
  await send(first, "de.example", "jwt", 100, request);
  const headers = calls[0].init.headers as Record<string, string>;
  equal(headers["apns-collapse-id"], id);
  ok(new TextEncoder().encode(id).length <= 64);
  equal(headers["apns-expiration"], String(100 + 14400));
  equal(headers["apns-push-type"], "alert");
  // Chores keep their hour and are not collapsed.
  await send(pushes(group)[0], "de.example", "jwt", 100, request);
  const chores = calls[1].init.headers as Record<string, string>;
  equal(chores["apns-collapse-id"], undefined);
  equal(chores["apns-expiration"], "3700");
});

Deno.test("list news: an area this version does not know is not sent", () => {
  equal(listPushes({ ...news, area: "todo" }), []);
  equal(listPushes({ ...news, area: "constructor" }), []);
});

Deno.test("both sources are sent in one run", async () => {
  const { calls, request } = fakeFetch((call) => {
    if (call.url.endsWith("/rpc/push_claim")) return new Response(JSON.stringify([group]));
    if (call.url.endsWith("/rpc/list_news_claim")) return new Response(JSON.stringify([news]));
    return new Response(null, { status: 200 });
  });
  const response = await handle(dispatch({ "x-dispatch-secret": "geheim" }), from(env), request);
  equal(await response.json(), { groups: 1, lists: 1, sent: 4, failed: 0, removed: 0 });
  equal(calls.filter((call) => call.url.includes("push.apple.com")).length, 4);
});

Deno.test("a missing or failing list_news_claim does not stop the chores", async () => {
  const answers = [
    () => new Response('{"code":"PGRST202"}', { status: 404 }),
    () => new Response("nope", { status: 500 }),
    () => new Response("no json"),
    () => {
      throw new TypeError("connection closed");
    },
  ];
  for (const answer of answers) {
    const { request } = fakeFetch((call) => {
      if (call.url.endsWith("/rpc/push_claim")) return new Response(JSON.stringify([group]));
      if (call.url.endsWith("/rpc/list_news_claim")) return answer();
      return new Response(null, { status: 200 });
    });
    const response = await handle(dispatch({ "x-dispatch-secret": "geheim" }), from(env), request);
    equal(response.status, 200);
    equal(await response.json(), { groups: 1, lists: 0, sent: 2, failed: 0, removed: 0 });
  }
});
