// Called every minute by pg_cron (private.push_dispatch) when something is
// due. Setup: docs/push.md. No Deno APIs here, so the tests can pass their
// own environment and a fake fetch.
import { type APNsKey, type Outcome, send, TokenCache } from "./apns.ts";
import { type Claimed, type ListNews, listPushes, pushes } from "./message.ts";

export type Env = (name: string) => string | undefined;

const reply = (status: number, body: Record<string, unknown>) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });

/** Compares without leaking through timing how much of the secret matched. */
export function sameSecret(given: string, expected: string): boolean {
  const a = new TextEncoder().encode(given);
  const b = new TextEncoder().encode(expected);
  let difference = a.length ^ b.length;
  for (let index = 0; index < b.length; index++) difference |= (a[index] ?? 0) ^ b[index];
  return difference === 0;
}

/** The secret API key: new keys ("sb_secret_…") first, the legacy service_role key otherwise. */
export function secretKey(env: Env): string | undefined {
  try {
    const keys = JSON.parse(env("SUPABASE_SECRET_KEYS") ?? "{}");
    if (typeof keys?.default === "string" && keys.default) return keys.default;
  } catch {
    // Not set or not JSON: fall back.
  }
  return env("SUPABASE_SERVICE_ROLE_KEY") || undefined;
}

/**
 * Error text for the log. Network errors can name the request URL, and the
 * APNs URL ends in the device token (also in error.cause in newer Deno).
 */
export function loggable(error: unknown): string {
  let text = String(error);
  if (error instanceof Error && error.cause !== undefined) text += ` (${String(error.cause)})`;
  return text.replace(/[0-9a-fA-F]{64,}/g, "<token>");
}

let cache: { keyID: string; tokens: TokenCache } | undefined;

function tokens(key: APNsKey): TokenCache {
  if (!cache || cache.keyID !== key.keyID) cache = { keyID: key.keyID, tokens: new TokenCache(key) };
  return cache.tokens;
}

/**
 * News from shared lists, the second source. Whatever goes wrong here must not
 * lose the groups already claimed. A 404 means the database does not know the
 * function yet: the migration comes after this deployment.
 */
async function claimListNews(rpc: (name: string, body: unknown) => Promise<Response>): Promise<ListNews[]> {
  try {
    const claimed = await rpc("list_news_claim", {});
    if (claimed.ok) return await claimed.json();
    await claimed.body?.cancel();
    if (claimed.status !== 404) console.error(`list_news_claim failed: ${claimed.status}`);
  } catch (error) {
    console.error(`list_news_claim failed: ${loggable(error)}`);
  }
  return [];
}

export async function handle(request: Request, env: Env, request_: typeof fetch = fetch): Promise<Response> {
  if (request.method !== "POST") return reply(405, { message: "POST only" });

  const expected = env("PUSH_DISPATCH_SECRET") ?? "";
  if (!expected) return reply(500, { message: "PUSH_DISPATCH_SECRET is not set" });
  if (!sameSecret(request.headers.get("x-dispatch-secret") ?? "", expected)) {
    return reply(401, { message: "unauthorized" });
  }

  // Check everything before claiming: claimed groups are never sent again.
  const key: APNsKey = {
    teamID: env("APNS_TEAM_ID") ?? "",
    keyID: env("APNS_KEY_ID") ?? "",
    privateKey: env("APNS_PRIVATE_KEY") ?? "",
  };
  const topic = env("APNS_TOPIC") || "de.pasukistudio.elyra-vita";
  const base = env("SUPABASE_URL");
  const apiKey = secretKey(env);
  if (!key.teamID || !key.keyID || !key.privateKey) return reply(500, { message: "APNs key is not set up" });
  if (!base || !apiKey) return reply(500, { message: "Supabase URL or secret key missing" });

  let providerToken: string;
  try {
    providerToken = await tokens(key).get();
  } catch (error) {
    console.error(`APNs key unusable: ${String(error)}`);
    return reply(500, { message: "APNs key unusable" });
  }

  const rpc = (name: string, body: unknown) =>
    request_(`${base}/rest/v1/rpc/${name}`, {
      method: "POST",
      headers: {
        apikey: apiKey,
        // Only the legacy key is a JWT; new secret keys go in apikey alone.
        ...(apiKey.startsWith("sb_") ? {} : { Authorization: `Bearer ${apiKey}` }),
        "Content-Type": "application/json",
      },
      body: JSON.stringify(body),
    });

  const claimed = await rpc("push_claim", {});
  if (!claimed.ok) {
    console.error(`push_claim failed: ${claimed.status}`);
    return reply(502, { message: "claim failed" });
  }
  const groups: Claimed[] = await claimed.json();
  const news = await claimListNews(rpc);
  const all = [...groups.flatMap(pushes), ...news.flatMap(listPushes)];

  // A few at a time; Apple keeps the connection open.
  const outcomes: Outcome[] = [];
  for (let start = 0; start < all.length; start += 10) {
    outcomes.push(...await Promise.all(all.slice(start, start + 10).map(async (push) => {
      try {
        return await send(push, topic, providerToken, undefined, request_);
      } catch (error) {
        console.error(`APNs request failed: ${loggable(error)}`);
        return { token: push.token, status: 0, invalid: false };
      }
    })));
  }

  const invalid = outcomes.filter((outcome) => outcome.invalid).map((outcome) => outcome.token);
  if (invalid.length > 0) {
    const forgotten = await rpc("push_forget_tokens", { tokens: invalid });
    if (!forgotten.ok) console.error(`push_forget_tokens failed: ${forgotten.status}`);
    else await forgotten.body?.cancel();
  }
  // Never log tokens or message texts; status and reason are enough.
  for (const outcome of outcomes.filter((outcome) => outcome.status !== 200)) {
    console.error(`APNs ${outcome.status} ${outcome.reason ?? ""}`.trim());
  }
  return reply(200, {
    groups: groups.length,
    lists: news.length,
    sent: outcomes.filter((outcome) => outcome.status === 200).length,
    failed: outcomes.filter((outcome) => outcome.status !== 200).length,
    removed: invalid.length,
  });
}
