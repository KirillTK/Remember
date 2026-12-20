import { assertEquals } from "jsr:@std/assert@1";
import { Deps, handle } from "./handler.ts";

const ID = "00000000-0000-4000-8000-0000000a06f1";
const row = {
  name: "Food",
  term_language: "pl",
  translation_language: "ru",
  words: [{ term: "chleb", translation: "хлеб" }],
  user_id: "secret",
};
const deps: Deps = {
  isUser: (token) => Promise.resolve(token === "user-jwt"),
  find: (id) => Promise.resolve(id === ID ? row : null),
};
const call = (init: RequestInit & { token?: string }, body: unknown = { id: ID }) =>
  handle(
    new Request("https://x/shared-folder", {
      method: "POST",
      headers: init.token ? { Authorization: `Bearer ${init.token}` } : {},
      body: JSON.stringify(body),
      ...init,
    }),
    deps,
  );

Deno.test("no header -> 401", async () => assertEquals((await call({})).status, 401));
Deno.test("anon key jwt -> 401", async () => assertEquals((await call({ token: "anon-jwt" })).status, 401));
Deno.test("bad uuid -> 400", async () => assertEquals((await call({ token: "user-jwt" }, { id: "nope" })).status, 400));
Deno.test("unknown id -> 404", async () =>
  assertEquals((await call({ token: "user-jwt" }, { id: "00000000-0000-4000-8000-000000000000" })).status, 404));
Deno.test("non-POST -> 405", async () => {
  const res = await handle(new Request("https://x/shared-folder", { method: "GET" }), deps);
  assertEquals(res.status, 405);
});
Deno.test("found -> 200 without user_id", async () => {
  const res = await call({ token: "user-jwt" });
  assertEquals(res.status, 200);
  const body = await res.json();
  assertEquals(body.name, "Food");
  assertEquals("user_id" in body, false);
});
