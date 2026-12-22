import { extract, TruncatedOutput } from "./extract.ts";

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
    const items = body.output_config.format.schema.properties.entries.items;
    if (
      !items.required.includes("distinct_from") ||
      !items.required.includes("role") ||
      items.properties.role.enum.join(",") !== ",parent,child,spouse,sibling"
    ) throw new Error("identity schema");
    if (
      body.tools || body.model !== "claude-haiku-5-5" ||
      body.output_config.effort !== "low" ||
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
Deno.test("distinguish truncated paid output from a refusal", async () => {
  for (const reason of ["max_tokens", "refusal"]) {
    try {
      await extract({}, "test", (url, init) => {
        if (String(url).endsWith("count_tokens")) {
          return Promise.resolve(Response.json({ input_tokens: 5190 }));
        }
        if (JSON.parse(String(init?.body)).max_tokens !== 8192) {
          throw new Error("unexpected output budget");
        }
        return Promise.resolve(
          Response.json({
            stop_reason: reason,
            usage: { input_tokens: 5190, output_tokens: 8192 },
          }),
        );
      });
      throw new Error("unexpected success");
    } catch (e) {
      if (
        reason === "refusal" && e instanceof Error && e.message === "refusal"
      ) continue;
      if (
        !(e instanceof TruncatedOutput) || e.input !== 5190 || e.output !== 8192
      ) throw e;
    }
  }
});
Deno.test("low credits are separate from length failures", async () => {
  try {
    await extract(
      {},
      "test",
      () =>
        Promise.resolve(
          Response.json({
            error: { message: "Your credit balance is too low" },
          }, { status: 400 }),
        ),
    );
    throw new Error("accepted");
  } catch (e) {
    if (!(e instanceof Error) || e.message !== "credits") throw e;
  }
});
