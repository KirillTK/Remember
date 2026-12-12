// Sign in with Apple token revocation (REST /auth/revoke); secrets come from the function environment only.
export interface AppleEnv {
  teamId: string;
  keyId: string;
  clientId: string;
  privateKeyPem: string;
}

// Null when any secret is missing.
export function appleEnvFromDeno(): AppleEnv | null {
  const teamId = Deno.env.get("APPLE_TEAM_ID");
  const keyId = Deno.env.get("APPLE_KEY_ID");
  const clientId = Deno.env.get("APPLE_CLIENT_ID");
  const privateKeyPem = Deno.env.get("APPLE_PRIVATE_KEY");
  return teamId && keyId && clientId && privateKeyPem ? { teamId, keyId, clientId, privateKeyPem } : null;
}

const APPLE_AUD = "https://appleid.apple.com";

function b64url(bytes: Uint8Array): string {
  let bin = "";
  for (const b of bytes) bin += String.fromCharCode(b);
  return btoa(bin).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

const enc = (value: unknown) => b64url(new TextEncoder().encode(JSON.stringify(value)));

// ES256 client_secret JWT, valid 5 minutes.
export async function clientSecret(env: AppleEnv, nowSeconds: number): Promise<string> {
  const der = Uint8Array.from(
    atob(env.privateKeyPem.replace(/-----[A-Z ]+-----/g, "").replace(/\s+/g, "")),
    (c) => c.charCodeAt(0),
  );
  const key = await crypto.subtle.importKey("pkcs8", der, { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
  const input = `${enc({ alg: "ES256", kid: env.keyId })}.${
    enc({ iss: env.teamId, iat: nowSeconds, exp: nowSeconds + 300, aud: APPLE_AUD, sub: env.clientId })
  }`;
  // WebCrypto already returns raw r||s, which is the JWS ES256 format.
  const sig = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, new TextEncoder().encode(input));
  return `${input}.${b64url(new Uint8Array(sig))}`;
}

// Returns the HTTP status (200 = revoked), or 0 on a network/signing error.
export async function revokeAppleToken(
  refreshToken: string,
  env: AppleEnv,
  fetchFn: typeof fetch = fetch,
): Promise<number> {
  try {
    const body = new URLSearchParams({
      client_id: env.clientId,
      client_secret: await clientSecret(env, Math.floor(Date.now() / 1000)),
      token: refreshToken,
      token_type_hint: "refresh_token",
    });
    const res = await fetchFn(`${APPLE_AUD}/auth/revoke`, {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body,
    });
    await res.body?.cancel();
    return res.status;
  } catch (_error) {
    return 0;
  }
}
