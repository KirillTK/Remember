// Returns one shared folder snapshot by id to a signed-in user.
//
// - POST { "id": "<uuid>" } with the user's bearer token. The gateway verifies the JWT; the token is
//   validated again with auth.getUser (the anon/publishable key JWT has no user -> 401).
// - public.shared_folders has no SELECT grant for any API role: only this function reads it, with the
//   service-role key (injected by Supabase, read only from the environment). Shares cannot be listed;
//   the unguessable uuid is the only way in. Never returns user_id.
// - Logs carry status codes only.
import { createClient } from "jsr:@supabase/supabase-js@2.120.0";
import { handle, json } from "./handler.ts";

Deno.serve((req: Request): Promise<Response> => {
  const url = Deno.env.get("SUPABASE_URL");
  const adminKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !adminKey) return Promise.resolve(json(500, { error: "misconfigured" }));

  const admin = createClient(url, adminKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  return handle(req, {
    isUser: async (token) => {
      const { data, error } = await admin.auth.getUser(token);
      return !error && !!data?.user;
    },
    find: async (id) => {
      const { data, error } = await admin
        .from("shared_folders")
        .select("name, term_language, translation_language, words")
        .eq("id", id)
        .maybeSingle();
      if (error) throw error;
      return data;
    },
  });
});
