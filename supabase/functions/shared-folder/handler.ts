// Request handling of the shared-folder function, with injected dependencies so it is unit-tested
// without Supabase (index_test.ts).
export interface SharedFolderRow {
  name: string;
  term_language: string;
  translation_language: string;
  words: unknown;
}

export interface Deps {
  // Resolves true when the bearer token belongs to a real user (the anon/publishable key has none).
  isUser(token: string): Promise<boolean>;
  // The snapshot row, null when unknown; throws on a storage error.
  find(id: string): Promise<SharedFolderRow | null>;
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function json(status: number, body: Record<string, unknown>): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

export async function handle(req: Request, deps: Deps): Promise<Response> {
  if (req.method !== "POST") return json(405, { error: "method_not_allowed" });

  const token = req.headers.get("Authorization")?.replace(/^Bearer\s+/i, "");
  if (!token || !(await deps.isUser(token))) return json(401, { error: "unauthorized" });

  const body = await req.json().catch(() => null);
  const id = body?.id;
  if (typeof id !== "string" || !UUID.test(id)) return json(400, { error: "bad_id" });

  let row: SharedFolderRow | null;
  try {
    row = await deps.find(id.toLowerCase());
  } catch (_error) {
    console.error("find_failed");
    return json(500, { error: "read_failed" });
  }
  if (!row) return json(404, { error: "not_found" });

  // Explicit fields: user_id is never returned.
  return json(200, {
    name: row.name,
    term_language: row.term_language,
    translation_language: row.translation_language,
    words: row.words,
  });
}
