import { assertEquals } from "jsr:@std/assert@1";
import { clientSecret, revokeAppleToken } from "./apple.ts";

async function makeEnv() {
  const pair = await crypto.subtle.generateKey({ name: "ECDSA", namedCurve: "P-256" }, true, ["sign", "verify"]);
  const der = new Uint8Array(await crypto.subtle.exportKey("pkcs8", pair.privateKey));
  const pem = `-----BEGIN PRIVATE KEY-----\n${btoa(String.fromCharCode(...der))}\n-----END PRIVATE KEY-----`;
  return { pair, env: { teamId: "TEAM", keyId: "KEY", clientId: "com.example.web", privateKeyPem: pem } };
}

const decode = (s: string) => Uint8Array.from(atob(s.replace(/-/g, "+").replace(/_/g, "/")), (c) => c.charCodeAt(0));

Deno.test("clientSecret builds a verifiable ES256 JWT", async () => {
  const { pair, env } = await makeEnv();
  const jwt = await clientSecret(env, 1000);
  const [h, p, s] = jwt.split(".");
  assertEquals(JSON.parse(new TextDecoder().decode(decode(h))), { alg: "ES256", kid: "KEY" });
  assertEquals(JSON.parse(new TextDecoder().decode(decode(p))), {
    iss: "TEAM", iat: 1000, exp: 1300, aud: "https://appleid.apple.com", sub: "com.example.web",
  });
  const ok = await crypto.subtle.verify(
    { name: "ECDSA", hash: "SHA-256" }, pair.publicKey, decode(s), new TextEncoder().encode(`${h}.${p}`),
  );
  assertEquals(ok, true);
});

Deno.test("revokeAppleToken posts the form and returns the status", async () => {
  const { env } = await makeEnv();
  let seen: { url: string; form: URLSearchParams } | undefined;
  const fake = (status: number) =>
  (url: string | URL | Request, init?: RequestInit) => {
    seen = { url: String(url), form: new URLSearchParams(init?.body as URLSearchParams) };
    return Promise.resolve(new Response(null, { status }));
  };
  assertEquals(await revokeAppleToken("tok", env, fake(200) as typeof fetch), 200);
  assertEquals(seen?.url, "https://appleid.apple.com/auth/revoke");
  assertEquals(seen?.form.get("token"), "tok");
  assertEquals(seen?.form.get("token_type_hint"), "refresh_token");
  assertEquals(seen?.form.get("client_id"), "com.example.web");
  assertEquals(seen?.form.get("client_secret")?.split(".").length, 3);
  assertEquals(await revokeAppleToken("tok", env, fake(400) as typeof fetch), 400);
  assertEquals(await revokeAppleToken("tok", env, (() => Promise.reject(new Error("x"))) as typeof fetch), 0);
});
