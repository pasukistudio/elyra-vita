// Sends pushes to Apple (APNs) with a token-based key (.p8). No Deno APIs
// here, so the tests run without Apple and without a network.

export interface APNsKey {
  teamID: string;
  keyID: string;
  /** Contents of the .p8 file. */
  privateKey: string;
}

export type Environment = "sandbox" | "production";

export interface Push {
  token: string;
  environment: Environment;
  /** Visible message, or a silent background push. */
  kind: "alert" | "background";
  payload: unknown;
  /** A newer push with the same ID replaces the older one on the device (at most 64 bytes). */
  collapseID?: string;
  /** How long Apple keeps trying, in seconds. An hour if not given. */
  expiresIn?: number;
}

export interface Outcome {
  token: string;
  status: number;
  reason?: string;
  /** Apple says this token will never work again: remove it. */
  invalid: boolean;
}

const encoder = new TextEncoder();

function base64url(data: Uint8Array | ArrayBuffer): string {
  let binary = "";
  for (const byte of new Uint8Array(data)) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function fromBase64(text: string): Uint8Array<ArrayBuffer> {
  const binary = atob(text.replace(/-/g, "+").replace(/_/g, "/"));
  return Uint8Array.from(binary, (character) => character.charCodeAt(0));
}

/** The provider token Apple expects in the authorization header. */
export async function providerToken(key: APNsKey, now = Math.floor(Date.now() / 1000)): Promise<string> {
  const body = key.privateKey.replace(/-----[^-]+-----/g, "").replace(/\\n|\s/g, "");
  const signingKey = await crypto.subtle.importKey(
    "pkcs8", fromBase64(body), { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"],
  );
  const input = [{ alg: "ES256", kid: key.keyID }, { iss: key.teamID, iat: now }]
    .map((part) => base64url(encoder.encode(JSON.stringify(part))))
    .join(".");
  const signature = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, signingKey, encoder.encode(input));
  return `${input}.${base64url(signature)}`;
}

/**
 * Apple wants the token renewed at most every 20 minutes and accepts it for an
 * hour. One token per running function instance, renewed after 40 minutes.
 */
export class TokenCache {
  private value?: { token: string; issued: number };
  constructor(private key: APNsKey) {}

  async get(now = Math.floor(Date.now() / 1000)): Promise<string> {
    if (!this.value || now - this.value.issued > 40 * 60) {
      this.value = { token: await providerToken(this.key, now), issued: now };
    }
    return this.value.token;
  }
}

export function host(environment: Environment): string {
  return environment === "sandbox" ? "https://api.sandbox.push.apple.com" : "https://api.push.apple.com";
}

// Answers after which a token is useless. BadDeviceToken also comes for a
// token of the other environment; the app registers again on its next start.
const invalidReasons = new Set(["BadDeviceToken", "Unregistered", "DeviceTokenNotForTopic"]);

export async function send(
  push: Push,
  topic: string,
  token: string,
  now = Math.floor(Date.now() / 1000),
  request: typeof fetch = fetch,
): Promise<Outcome> {
  const response = await request(`${host(push.environment)}/3/device/${push.token}`, {
    method: "POST",
    headers: {
      authorization: `bearer ${token}`,
      "apns-topic": topic,
      "apns-push-type": push.kind,
      // Background pushes must use priority 5.
      "apns-priority": push.kind === "alert" ? "10" : "5",
      // After that the message is stale; Apple then drops it.
      "apns-expiration": String(now + (push.expiresIn ?? 3600)),
      ...(push.collapseID ? { "apns-collapse-id": push.collapseID } : {}),
      "content-type": "application/json",
    },
    body: JSON.stringify(push.payload),
  });
  let reason: string | undefined;
  if (response.status !== 200) {
    reason = await response.json().then((body) => body?.reason, () => undefined);
  } else {
    await response.body?.cancel();
  }
  return {
    token: push.token,
    status: response.status,
    reason,
    invalid: response.status === 410 || (response.status === 400 && invalidReasons.has(reason ?? "")),
  };
}
