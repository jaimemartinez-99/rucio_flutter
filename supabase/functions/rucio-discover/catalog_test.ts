import { checkEpub, download, parseArchive, read } from "./catalog.ts";
import { strToU8, zipSync } from "npm:fflate@0.8.2";
import assert from "node:assert/strict";

Deno.test("Archive results retain unique EPUB identifiers and readable titles", () => {
  const id = "a".repeat(32);
  const link = '<a class="js-vim-focus" href="/md5/' + id + '">A &amp; B</a>';
  assert.deepEqual(
    parseArchive("<html><body>" + link + link + "</body></html>"),
    [{ id, title: "A & B", author: "" }],
  );
  assert.throws(
    () => parseArchive("<html><body>captcha</body></html>"),
    /verification/,
  );
  assert.deepEqual(
    parseArchive("<html><body>No results found</body></html>"),
    [],
  );
});

Deno.test("Only EPUB containers and numeric Gutenberg identifiers are accepted", async () => {
  await assert.rejects(download("../1"), /invalid_id/);
  assert.throws(() => checkEpub(new Uint8Array([0, 1])));
  assert.throws(() => checkEpub(zipSync({ "other": strToU8("junk") })));
  checkEpub(zipSync({
    mimetype: strToU8("application/epub+zip"),
    "META-INF/container.xml": strToU8(
      '<container><rootfile full-path="package.opf"/></container>',
    ),
  }));
});

Deno.test("Only bounded downloads and trusted redirects are allowed", async () => {
  const original = globalThis.fetch;
  try {
    globalThis.fetch = () =>
      Promise.resolve(Response.redirect("https://other.example/book"));
    await assert.rejects(
      read("https://www.gutenberg.org/start", 8),
      /redirect/,
    );
    globalThis.fetch = () => Promise.resolve(new Response("too large"));
    await assert.rejects(
      read("https://www.gutenberg.org/start", 2),
      /too_large/,
    );
  } finally {
    globalThis.fetch = original;
  }
});
