import { createClient } from "npm:@supabase/supabase-js@2.49.4";
import { extract, TruncatedOutput } from "./extract.ts";

const fail = (status: number, error: string) =>
  Response.json({ error }, { status });

Deno.serve(async (req) => {
  if (req.method !== "POST") return fail(405, "method");
  const authorization = req.headers.get("Authorization");
  if (!authorization) return fail(401, "session");
  const client = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_ANON_KEY")!,
    {
      global: { headers: { Authorization: authorization } },
      auth: { persistSession: false, autoRefreshToken: false },
    },
  );
  const { data: { user } } = await client.auth.getUser(
    authorization.replace(/^Bearer /i, ""),
  );
  if (!user) return fail(401, "session");
  const body = await req.json().catch(() => null);
  if (
    typeof body?.book !== "string" || !Array.isArray(body?.input?.passages) ||
    !body.input.passages.length
  ) return fail(400, "input");
  if (JSON.stringify(body.input).length > 30000) return fail(413, "size");
  const key = Deno.env.get("RUCIO_MAP_CLAUDE_KEY");
  if (!key) return fail(503, "key");
  const { data, error } = await client.schema("rucio").rpc(
    "reserve_character_request",
    { book: body.book },
  );
  if (error) return fail(503, "db");
  if (!data) return fail(429, "limit");
  try {
    return Response.json(await extract(body.input, key));
  } catch (e) {
    const reason = e instanceof Error ? e.message : "";
    if (e instanceof TruncatedOutput) {
      return Response.json({
        error: "max_tokens",
        input: e.input,
        output: e.output,
      }, { status: 422 });
    }
    if (reason === "refusal") return fail(422, "refusal");
    if (reason === "credits") return fail(402, "credits");
    if (reason === "size") return fail(413, "size");
    if (reason === "incomplete") return fail(422, "incomplete");
    return fail(502, "provider");
  }
});
