import { createClient } from "npm:@supabase/supabase-js@2.49.4";
import { download, search } from "./catalog.ts";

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
  if (!body || !["anna", "gutenberg"].includes(body.source)) {
    return fail(400, "source");
  }
  try {
    if (body.action === "search") {
      const query = typeof body.query === "string" ? body.query.trim() : "";
      if (!query || query.length > 200) return fail(400, "query");
      return Response.json({
        results: await search(body.source, query, body.spanish === true),
      });
    }
    if (
      body.action !== "import" || body.source !== "gutenberg" ||
      typeof body.id !== "string" || !/^[1-9]\d{0,6}$/.test(body.id)
    ) return fail(400, "import");
    const path = user.id + "/gutenberg-" + body.id + ".epub";
    const books = client.schema("rucio").from("books");
    const { data: existing, error: lookup } = await books.select("id")
      .eq("user_id", user.id).eq("file_path", path).maybeSingle();
    if (lookup) return fail(502, "lookup");
    if (existing) return Response.json({ id: existing.id, duplicate: true });
    const { bytes, ...metadata } = await download(body.id);
    const storage = client.storage.from("libros");
    const { error: upload } = await storage.upload(path, bytes, {
      contentType: "application/epub+zip",
      upsert: false,
    });
    if (upload) return fail(409, "upload");
    const { data, error } = await books.insert({
      ...metadata,
      user_id: user.id,
      file_path: path,
      file_size: bytes.length,
    }).select("id").single();
    if (error) {
      if (!error.code) return fail(502, "unknown");
      await storage.remove([path]);
      return fail(502, "insert");
    }
    return Response.json({ id: data.id, duplicate: false });
  } catch (e) {
    const reason = e instanceof Error ? e.message : "";
    return fail(
      502,
      /^(redirect|timeout|connection|too_large|upstream_\d{3}|verification|unknown_format|invalid_epub)$/
          .test(reason)
        ? reason
        : "unavailable",
    );
  }
});
