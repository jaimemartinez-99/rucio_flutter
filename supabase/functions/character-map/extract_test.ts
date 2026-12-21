import { extract } from "./extract.ts";

Deno.test("count bounds prevent paid requests", async () => {
  let calls = 0;
  try {
    await extract({}, "test", () => {
      calls++;
      return Promise.resolve(Response.json({ input_tokens: 12001 }));
    });
    throw new Error("accepted");
  } catch (e) {
    if (!(e instanceof Error) || e.message !== "size" || calls !== 1) throw e;
  }
});

Deno.test("schema and fixed model, no web, record actual usage", async () => {
  const result = await extract({}, "test", (url, init) => {
    const body = JSON.parse(String(init?.body));
    if (
      body.tools || body.model !== "claude-haiku-5-5" ||
      body.output_config.format.type !== "json_schema"
    ) throw new Error();
    return Promise.resolve(
      Response.json(
        String(url).endsWith("count_tokens") ? { input_tokens: 23 } : {
          content: [{ type: "text", text: '{"entries":[]}' }],
          stop_reason: "end_turn",
          usage: { input_tokens: 24, output_tokens: 8 },
        },
      ),
    );
  });
  if (result.usage.input !== 24 || result.entries.length) throw new Error();
});
