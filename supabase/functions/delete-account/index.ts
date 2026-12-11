// Deletes the calling user's account: hard-deletes the auth.users row, and every public table's
// `user_id ... on delete cascade` removes the user's synced rows (see supabase/tests/account_deletion.sql).
//
// - POST only; the user id comes solely from the validated bearer token. The body is read only for
//   Apple-identity users: `apple_refresh_token` (from the app's fresh Apple re-auth).
// - The service-role key is injected by Supabase into hosted functions and read only from the
//   environment here; nothing is committed or set by hand.
// - Logs carry status codes only: no user id, email or token.
// - Feedback attachments (private Storage bucket `feedback`, folder <user id>/<feedback id>/) are not removed by the
//   cascade, so they are deleted first. Any Storage error answers 500 and the user is NOT deleted; a retry is safe
//   (an empty folder is a no-op). Only counts are logged.
// - Apple identities: the token is revoked at Apple first (secrets APPLE_TEAM_ID, APPLE_KEY_ID, APPLE_CLIENT_ID
//   = the Services ID, APPLE_PRIVATE_KEY = the .p8 contents). A failed revoke answers 502 and nothing is
//   deleted; the retry re-authenticates in the app, so it carries a fresh token.
// - Idempotent: a token of an already-deleted user answers 200, so a retry after a lost response works.
import { createClient } from "jsr:@supabase/supabase-js@2.120.0";
import { revokeAppleToken } from "./apple.ts";

function json(status: number, body: Record<string, unknown>): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

const FEEDBACK_BUCKET = "feedback";
const PAGE_SIZE = 100;

type Storage = ReturnType<typeof createClient>["storage"];

// Names directly under `prefix`, following pagination until a short page.
async function listAll(storage: Storage, prefix: string): Promise<string[]> {
  const names: string[] = [];
  for (let offset = 0;; offset += PAGE_SIZE) {
    const { data, error } = await storage.from(FEEDBACK_BUCKET).list(prefix, { limit: PAGE_SIZE, offset });
    if (error) throw error;
    const page = data ?? [];
    for (const entry of page) names.push(entry.name);
    if (page.length < PAGE_SIZE) return names;
  }
}

// Removes every object under `<userId>/` in the feedback bucket; returns the removed count.
async function removeFeedbackFiles(storage: Storage, userId: string): Promise<number> {
  const paths: string[] = [];
  for (const feedbackId of await listAll(storage, userId)) {
    for (const file of await listAll(storage, `${userId}/${feedbackId}`)) {
      paths.push(`${userId}/${feedbackId}/${file}`);
    }
  }
  for (let start = 0; start < paths.length; start += PAGE_SIZE) {
    const { error } = await storage.from(FEEDBACK_BUCKET).remove(paths.slice(start, start + PAGE_SIZE));
    if (error) throw error;
  }
  return paths.length;
}

Deno.serve(async (req: Request): Promise<Response> => {
  if (req.method !== "POST") return json(405, { error: "method_not_allowed" });

  const token = req.headers.get("Authorization")?.replace(/^Bearer\s+/i, "");
  if (!token) return json(401, { error: "unauthorized" });

  const url = Deno.env.get("SUPABASE_URL");
  const adminKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !adminKey) return json(500, { error: "misconfigured" });

  const admin = createClient(url, adminKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  // Server-validated JWT: the authoritative check (the gateway's verify_jwt is defense in depth).
  const { data, error } = await admin.auth.getUser(token);
  if (error || !data?.user) {
    return error?.code === "user_not_found"
      ? json(200, { deleted: true })
      : json(401, { error: "unauthorized" });
  }

  if (data.user.identities?.some((i) => i.provider === "apple")) {
    const body = await req.json().catch(() => null);
    const appleToken = body?.apple_refresh_token;
    if (typeof appleToken !== "string" || appleToken.length < 1 || appleToken.length > 4096) {
      return json(400, { error: "apple_reauth_required" });
    }
    const teamId = Deno.env.get("APPLE_TEAM_ID");
    const keyId = Deno.env.get("APPLE_KEY_ID");
    const clientId = Deno.env.get("APPLE_CLIENT_ID");
    const privateKeyPem = Deno.env.get("APPLE_PRIVATE_KEY");
    if (!teamId || !keyId || !clientId || !privateKeyPem) return json(500, { error: "misconfigured" });
    const status = await revokeAppleToken(appleToken, { teamId, keyId, clientId, privateKeyPem });
    if (status !== 200) {
      console.error("apple_revoke_failed", status);
      return json(502, { error: "apple_revoke_failed" });
    }
    console.log("apple_revoked");
  }

  try {
    const removed = await removeFeedbackFiles(admin.storage, data.user.id);
    console.log("feedback_files_removed", removed);
  } catch (_error) {
    console.error("feedback_cleanup_failed");
    return json(500, { error: "delete_failed" });
  }

  const { error: deleteError } = await admin.auth.admin.deleteUser(data.user.id);
  if (deleteError && deleteError.code !== "user_not_found") {
    console.error("delete_failed", deleteError.status ?? 0);
    return json(500, { error: "delete_failed" });
  }
  return json(200, { deleted: true });
});
