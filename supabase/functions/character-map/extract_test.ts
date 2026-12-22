import { extract, TruncatedOutput } from "./extract.ts";

Deno.test("count bounds prevent paid requests", async () => {
  let calls = 0;
  try {
    await extract({ passages: [{ text: "a".repeat(9000) }] }, "test", () => {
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
    if (String(url).endsWith("count_tokens")) {
      throw new Error("Unnecessary preflight");
    }
    const items = body.output_config.format.schema.properties.entries.items;
    if (
      !items.anyOf[0].properties.x ||
      !items.anyOf[1].required.includes("r") ||
      items.anyOf[1].properties.r.enum.join(",") !==
        ",parent,child,spouse,sibling"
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
Deno.test("Full blocks count first and expand short entries for old clients", async () => {
  let calls = 0;
  const response = await extract(
    { passages: [{ text: "á".repeat(5000) }] },
    "test",
    (url) => {
      if (calls++ === 0) {
        if (!String(url).endsWith("count_tokens")) {
          throw new Error(
            "missing preflight",
          );
        }
        return Promise.resolve(Response.json({ input_tokens: 11200 }));
      }
      const entries = [{
        k: "person",
        p: "n1",
        d: "Luz",
        i: 0,
        q: "Otra Luz",
        x: "a",
      }, {
        k: "relationship",
        p: "n1",
        t: "b",
        r: "child",
        c: "family",
        d: "Hija de",
        i: 1,
        q: "su hija Luz",
        f: true,
      }];
      return Promise.resolve(
        Response.json({
          content: [{ type: "text", text: JSON.stringify({ entries }) }],
          stop_reason: "end_turn",
          usage: { input_tokens: 11200, output_tokens: 90 },
        }),
      );
    },
  );
  const [a, b] = response.entries;
  if (
    calls !== 2 || !response.usage.counted || a.distinct_from !== "a" ||
    a.inferred || a.target !== "" || a.description !== "Luz" ||
    b.kind !== "relationship" || b.category !== "family" ||
    b.role !== "child" || !b.inferred || b.person !== "n1" ||
    b.target !== "b" || b.passage !== 1 || b.quote !== "su hija Luz"
  ) throw new Error("bad expansion");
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
