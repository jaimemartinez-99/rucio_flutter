import { DOMParser } from "npm:linkedom@0.18.12";
import { unzipSync } from "npm:fflate@0.8.2";

const gutenberg = "https://www.gutenberg.org";
const origins = [
  "https://annas-archive.gd",
  "https://annas-archive.gl",
  "https://annas-archive.pk",
];

export async function read(url: string, limit: number, timeout = 12000) {
  const signal = AbortSignal.timeout(timeout);
  let res: Response;
  for (let hop = 0;; hop++) {
    res = await fetch(url, { redirect: "manual", signal }).catch((e) => {
      throw Error(e.name === "TimeoutError" ? "timeout" : "connection");
    });
    if (![301, 302, 303, 307, 308].includes(res.status)) break;
    await res.body?.cancel();
    const location = res.headers.get("location");
    if (!location || hop >= 3) throw Error("redirect");
    const next = new URL(location, url);
    const origin = new URL(url).origin;
    if (
      next.username || next.password || (origin !== next.origin &&
        !(origins.includes(origin) && origins.includes(next.origin)))
    ) throw Error("redirect");
    url = next.href;
  }
  if (!res.ok || !res.body) {
    await res.body?.cancel();
    throw Error("upstream_" + res.status);
  }
  const chunks: Uint8Array[] = [];
  let length = 0;
  for await (const chunk of res.body) {
    length += chunk.length;
    if (length > limit) throw Error("too_large");
    chunks.push(chunk);
  }
  const bytes = new Uint8Array(length);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.length;
  }
  return bytes;
}

const xml = (bytes: Uint8Array) =>
  new DOMParser().parseFromString(new TextDecoder().decode(bytes), "text/xml");

export function parseArchive(html: string) {
  const doc = new DOMParser().parseFromString(html, "text/html");
  const found = new Map<
    string,
    { id: string; title: string; author: string }
  >();
  for (const link of doc.querySelectorAll('a.js-vim-focus[href^="/md5/"]')) {
    const id = link.getAttribute("href")?.match(/^\/md5\/([a-f0-9]{32})$/)?.[1];
    const title = link.textContent?.trim();
    if (!id || !title) continue;
    const author =
      link.parentElement?.querySelector('a[href*="search?q="]')?.textContent
        ?.trim() ?? "";
    found.set(id, { id, title, author });
  }
  if (
    !found.size &&
    !/no results found|no matches found/i.test(doc.body.textContent ?? "")
  ) {
    throw Error(
      /captcha|challenge|checking your browser|ddos-guard|just a moment/i.test(
          html,
        )
        ? "verification"
        : "unknown_format",
    );
  }
  return [...found.values()].slice(0, 25);
}

export async function search(source: string, query: string, spanish: boolean) {
  if (source === "anna") {
    const args = new URLSearchParams({ q: query, ext: "epub" });
    if (spanish) args.set("lang", "es");
    for (const origin of origins) {
      try {
        const bytes = await read(origin + "/search?" + args, 3000000, 5500);
        return parseArchive(new TextDecoder().decode(bytes));
      } catch (e) {
        if (
          !(e instanceof Error) ||
          !["connection", "timeout"].includes(e.message) ||
          origin === origins.at(-1)
        ) throw e;
      }
    }
    throw Error("connection");
  }
  const url = gutenberg + "/ebooks/search.opds/?" +
    new URLSearchParams({ query });
  const doc = xml(await read(url, 3000000));
  if (!doc.querySelector("feed")) throw Error("unavailable");
  return [...doc.querySelectorAll("entry")].flatMap((entry) => {
    const id = entry.querySelector("id")?.textContent?.match(
      /ebooks\/(\d+)\.opds$/,
    )?.[1];
    const title = entry.querySelector("title")?.textContent?.trim();
    if (!id || !title || (spanish && !title.includes("(Spanish)"))) return [];
    return [{
      id,
      title,
      author: entry.querySelector("content")?.textContent?.trim() ?? "",
    }];
  });
}

export function checkEpub(bytes: Uint8Array) {
  const entries = unzipSync(bytes, {
    filter: (entry) =>
      entry.originalSize <= 65536 &&
      ["mimetype", "META-INF/container.xml"].includes(entry.name),
  });
  const container = entries["META-INF/container.xml"];
  if (
    new TextDecoder().decode(entries.mimetype).trim() !==
      "application/epub+zip" ||
    !container ||
    !xml(container).querySelector("rootfile")?.getAttribute("full-path")
  ) {
    throw Error("invalid_epub");
  }
}

export async function download(id: string) {
  if (!/^[1-9]\d{0,6}$/.test(id)) throw Error("invalid_id");
  const doc = xml(await read(gutenberg + "/ebooks/" + id + ".opds", 1000000));
  const entry = doc.querySelector("entry");
  const title = entry?.querySelector("title")?.textContent?.trim();
  if (
    !title ||
    !entry?.querySelector("rights")?.textContent?.includes("Public domain")
  ) throw Error("unavailable");
  const author = entry.querySelector("author name")?.textContent?.trim() ||
    null;
  const base = gutenberg + "/cache/epub/" + id + "/pg" + id;
  const bytes = await read(base + "-images-3.epub", 20 * 1024 * 1024, 40000);
  checkEpub(bytes);
  const cover = await read(base + ".cover.medium.jpg", 200000, 4000).catch(() =>
    null
  );
  let cover_url = null;
  if (cover && cover[0] === 255 && cover[1] === 216) {
    let binary = "";
    for (let i = 0; i < cover.length; i += 8192) {
      binary += String.fromCharCode(...cover.subarray(i, i + 8192));
    }
    cover_url = "data:image/jpeg;base64," + btoa(binary);
  }
  return { bytes, title, author, cover_url };
}
