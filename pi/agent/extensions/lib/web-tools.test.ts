// Run with: node --test pi/agent/extensions/lib/
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { createServer, type Server } from "node:http";
import type { AddressInfo } from "node:net";
import { createSseParser, readResponseStream } from "./sse.ts";
import { fetchText, htmlToText, runWebFetch } from "./fetch-text.ts";

function streamOf(chunks: (string | Uint8Array)[]): ReadableStream<Uint8Array> {
  const encoder = new TextEncoder();
  return new ReadableStream({
    start(controller) {
      for (const chunk of chunks) controller.enqueue(typeof chunk === "string" ? encoder.encode(chunk) : chunk);
      controller.close();
    },
  });
}

function delta(text: string): string {
  return `event: response.output_text.delta\ndata: ${JSON.stringify({ type: "response.output_text.delta", delta: text })}\n\n`;
}

test("sse parser: an event line split across two chunks comes out once, whole", () => {
  const parser = createSseParser();
  const event = delta("Node.js v24.12.0 release notes");
  const cut = event.indexOf("v24.") + 2;
  const first = parser.push(event.slice(0, cut));
  const second = parser.push(event.slice(cut));
  assert.deepEqual(first, []);
  assert.equal(second.length, 1);
  assert.equal(JSON.parse(second[0]).delta, "Node.js v24.12.0 release notes");
  assert.deepEqual(parser.end(), []);
});

test("sse parser: a last event with no trailing newline is flushed at end", () => {
  const parser = createSseParser();
  assert.deepEqual(parser.push('data: {"a":1}'), []);
  assert.deepEqual(parser.end(), ['{"a":1}']);
});

test("sse parser: CRLF line endings split between chunks", () => {
  const parser = createSseParser();
  assert.deepEqual(parser.push('data: {"a":1}\r'), []);
  assert.deepEqual(parser.push("\n\r\n"), ['{"a":1}']);
});

test("readResponseStream: deltas split mid-line and mid-character keep every character", async () => {
  const body = delta("release notes v24.12.0") + delta(" - As of December 14, 2026, Node.js ✓") + "data: [DONE]\n\n";
  const bytes = new TextEncoder().encode(body);
  // Cut every 7 bytes, so lines and the multi-byte check mark span chunks.
  const chunks: Uint8Array[] = [];
  for (let i = 0; i < bytes.length; i += 7) chunks.push(bytes.slice(i, i + 7));
  const { text, errors } = await readResponseStream(streamOf(chunks));
  assert.equal(text, "release notes v24.12.0 - As of December 14, 2026, Node.js ✓");
  assert.deepEqual(errors, []);
});

test("readResponseStream: a malformed event is reported, not dropped", async () => {
  const { text, errors } = await readResponseStream(
    streamOf([delta("before "), "data: {not json\n\n", delta("after")]),
  );
  assert.equal(text, "before after");
  assert.equal(errors.length, 1);
  assert.match(errors[0], /unparseable event/);
  assert.match(errors[0], /\{not json/);
});

test("readResponseStream: an API error event is reported", async () => {
  const { errors } = await readResponseStream(
    streamOf([`data: ${JSON.stringify({ type: "error", message: "rate limited" })}\n\n`]),
  );
  assert.deepEqual(errors, ["error event: rate limited"]);
});

const PAGE = `<!doctype html>
<html><head><title>Fixture &amp; Page</title>
<style>body { color: red }</style>
<script>window.secret = "do not show";</script></head>
<body>
<nav><a href="/">Home</a> <a href="/x">Menu item</a></nav>
<main>
<h1>Release notes</h1>
<p>Version <b>24.12.0</b> is out &mdash; see&nbsp;below.</p>
<ul><li>First change</li><li>Second change</li></ul>
<pre>const x = 1;
  indented();</pre>
</main>
<footer>Footer links</footer>
</body></html>`;

let server: Server;
let base: string;

before(async () => {
  server = createServer((req, res) => {
    if (req.url === "/page") {
      res.writeHead(200, { "Content-Type": "text/html; charset=utf-8" });
      res.end(PAGE);
    } else if (req.url === "/old") {
      res.writeHead(301, { Location: "/page" });
      res.end();
    } else if (req.url === "/plain") {
      res.writeHead(200, { "Content-Type": "text/plain" });
      res.end("x".repeat(100));
    } else if (req.url === "/image") {
      res.writeHead(200, { "Content-Type": "image/png" });
      res.end(Buffer.alloc(32));
    } else {
      res.writeHead(404, { "Content-Type": "text/html" });
      res.end("<html><body><h1>Not here</h1></body></html>");
    }
  });
  await new Promise<void>((resolve) => server.listen(0, "127.0.0.1", resolve));
  base = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
});

after(() => {
  server.close();
});

test("web_fetch: follows a redirect and returns readable text, final URL and status", async () => {
  const result = await runWebFetch({ url: `${base}/old` });
  const text = result.content[0].text;
  assert.equal(result.details.status, 200);
  assert.equal(result.details.finalUrl, `${base}/page`);
  assert.match(text, new RegExp(`^URL: ${base}/page\nStatus: 200 OK\n`));
  assert.match(text, /Title: Fixture & Page/);
  assert.match(text, /# Release notes/);
  assert.match(text, /Version 24\.12\.0 is out - see below\./);
  assert.match(text, /- First change\n- Second change/);
  assert.match(text, /const x = 1;\n  indented\(\);/);
  assert.doesNotMatch(text, /do not show|color: red|Menu item|Footer links/);
});

test("web_fetch: a 404 is reported plainly as a failed call", async () => {
  await assert.rejects(runWebFetch({ url: `${base}/missing` }), (err: Error) => {
    assert.match(err.message, new RegExp(`^HTTP 404 Not Found for ${base}/missing`));
    assert.match(err.message, /Not here/);
    return true;
  });
  const raw = await fetchText(`${base}/missing`);
  assert.equal(raw.ok, false);
  assert.equal(raw.status, 404);
});

test("web_fetch: max_length cuts the text and says so", async () => {
  const result = await runWebFetch({ url: `${base}/plain`, max_length: 10 });
  assert.equal(result.details.truncated, true);
  assert.match(result.content[0].text, /\n\nxxxxxxxxxx\n\n\[truncated: showing the first 10 of 100 characters/);
});

test("web_fetch: binary content is described, not dumped", async () => {
  const result = await runWebFetch({ url: `${base}/image` });
  assert.match(result.content[0].text, /\[image\/png content, 32 bytes, not shown as text\]/);
});

test("web_fetch: refuses non-http URLs and reports unreachable hosts plainly", async () => {
  await assert.rejects(runWebFetch({ url: "ftp://files.invalid/notes.txt" }), /Only http and https URLs/);
  await assert.rejects(runWebFetch({ url: "not a url" }), /Invalid URL: not a url/);
  const port = (server.address() as AddressInfo).port;
  const closed = createServer();
  await new Promise<void>((resolve) => closed.listen(0, "127.0.0.1", resolve));
  const deadPort = (closed.address() as AddressInfo).port;
  await new Promise<void>((resolve) => closed.close(() => resolve()));
  assert.notEqual(deadPort, port);
  await assert.rejects(runWebFetch({ url: `http://127.0.0.1:${deadPort}/` }), /Could not fetch http:\/\/127\.0\.0\.1:\d+\//);
});

test("htmlToText: decodes numeric entities and drops comments", () => {
  assert.equal(htmlToText("<p>a &#x41; &#66;<!-- hidden --> c</p>"), "a A B c");
});
