// Ends a "Sign in with Apple" grant, as Apple requires when an account is
// deleted. No Deno APIs here, so it can be tested with Node.

export interface AppleKey {
  teamID: string;
  keyID: string;
  /** Contents of the .p8 file. */
  privateKey: string;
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

/** The short-lived token that identifies this app to Apple. */
export async function clientSecret(key: AppleKey, clientID: string, now = Math.floor(Date.now() / 1000)): Promise<string> {
  const body = key.privateKey.replace(/-----[^-]+-----/g, "").replace(/\\n|\s/g, "");
  const signingKey = await crypto.subtle.importKey(
    "pkcs8", fromBase64(body), { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"],
  );
  const header = { alg: "ES256", kid: key.keyID };
  const claims = {
    iss: key.teamID, iat: now, exp: now + 300,
    aud: "https://appleid.apple.com", sub: clientID,
  };
  const input = [header, claims]
    .map((part) => base64url(encoder.encode(JSON.stringify(part))))
    .join(".");
  const signature = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, signingKey, encoder.encode(input));
  return `${input}.${base64url(signature)}`;
}

/** The Apple user an identity token was issued for. */
export function subject(idToken: string): string | undefined {
  try {
    return JSON.parse(new TextDecoder().decode(fromBase64(idToken.split(".")[1]))).sub;
  } catch {
    return undefined;
  }
}

/**
 * Exchanges the code from a fresh sign-in and revokes the resulting grant.
 * `appleUser` is the Apple identity of the account being deleted.
 */
export async function revoke(
  key: AppleKey,
  clientID: string,
  code: string,
  appleUser: string,
  send: typeof fetch = fetch,
): Promise<void> {
  const secret = await clientSecret(key, clientID);
  const post = (path: string, fields: Record<string, string>) =>
    send(`https://appleid.apple.com/auth/${path}`, {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({ client_id: clientID, client_secret: secret, ...fields }),
    });

  const exchange = await post("token", { grant_type: "authorization_code", code });
  if (!exchange.ok) throw new Error(`token exchange failed: ${exchange.status}`);
  const tokens = await exchange.json();
  if (subject(tokens.id_token ?? "") !== appleUser) throw new Error("code belongs to another Apple user");
  const token = tokens.refresh_token ?? tokens.access_token;
  if (!token) throw new Error("no token to revoke");

  const result = await post("revoke", {
    token,
    token_type_hint: tokens.refresh_token ? "refresh_token" : "access_token",
  });
  if (!result.ok) throw new Error(`revocation failed: ${result.status}`);
}
