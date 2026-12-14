// Fetches a URL and turns the page into readable text for web_fetch.
// The ai-gateway has no fetch route, so pages are fetched from the pi process.

export const DEFAULT_MAX_LENGTH = 50_000;
const MAX_BODY_BYTES = 5 * 1024 * 1024;
const DEFAULT_TIMEOUT_MS = 30_000;

export interface FetchTextOptions {
  maxLength?: number;
  signal?: AbortSignal;
  timeoutMs?: number;
}

export interface FetchTextResult {
  ok: boolean;
  status: number;
  statusText: string;
  finalUrl: string;
  contentType: string;
  title?: string;
  text: string;
  totalLength: number;
  truncated: boolean;
}

const NAMED_ENTITIES: Record<string, string> = {
  amp: "&",
  lt: "<",
  gt: ">",
  quot: '"',
  apos: "'",
  nbsp: " ",
  ndash: "-",
  mdash: "-",
  hellip: "...",
  lsquo: "'",
  rsquo: "'",
  ldquo: '"',
  rdquo: '"',
  laquo: "<<",
  raquo: ">>",
  bull: "*",
  middot: "*",
  copy: "(c)",
  reg: "(R)",
  trade: "(TM)",
  times: "x",
};

export function decodeEntities(text: string): string {
  return text.replace(/&(#x[0-9a-f]+|#\d+|[a-z][a-z0-9]*);/gi, (match, body: string) => {
    if (body[0] === "#") {
      const code = body[1] === "x" || body[1] === "X" ? parseInt(body.slice(2), 16) : parseInt(body.slice(1), 10);
      if (!Number.isFinite(code) || code < 0 || code > 0x10ffff) return match;
      try {
        return String.fromCodePoint(code);
      } catch {
        return match;
      }
    }
    return NAMED_ENTITIES[body.toLowerCase()] ?? match;
  });
}

function stripTags(html: string): string {
  return decodeEntities(html.replace(/<[^>]*>/g, "")).replace(/\s+/g, " ").trim();
}

export function extractTitle(html: string): string | undefined {
  const match = html.match(/<title[^>]*>([\s\S]*?)<\/title>/i);
  const title = match ? stripTags(match[1]) : "";
  return title || undefined;
}

// Picks the largest <main> or <article> when the page has one, so menus and
// sidebars outside it are left out.
function pickMainContent(html: string): string {
  let best = "";
  for (const tag of ["main", "article"]) {
    const re = new RegExp(`<${tag}\\b[^>]*>([\\s\\S]*?)<\\/${tag}>`, "gi");
    for (const match of html.matchAll(re)) {
      if (stripTags(match[1]).length > stripTags(best).length) best = match[1];
    }
  }
  return best && stripTags(best).length > 0 ? best : html;
}

export function htmlToText(html: string): string {
  let s = html.replace(/<!--[\s\S]*?-->/g, "");
  s = s.replace(
    /<(script|style|noscript|template|svg|canvas|iframe|object|head)\b[^>]*>[\s\S]*?<\/\1\s*>/gi,
    "",
  );
  const body = s.match(/<body\b[^>]*>([\s\S]*)<\/body\s*>/i);
  if (body) s = body[1];
  s = pickMainContent(s);
  s = s.replace(/<(nav|footer|aside|form|button|select)\b[^>]*>[\s\S]*?<\/\1\s*>/gi, "");

  // Keep preformatted blocks as they are.
  const preBlocks: string[] = [];
  s = s.replace(/<pre\b[^>]*>([\s\S]*?)<\/pre\s*>/gi, (_m, inner: string) => {
    preBlocks.push(decodeEntities(inner.replace(/<[^>]*>/g, "")));
    return `\n\n\u0000PRE${preBlocks.length - 1}\u0000\n\n`;
  });

  s = s.replace(/<h([1-6])\b[^>]*>([\s\S]*?)<\/h\1\s*>/gi, (_m, level: string, inner: string) => {
    return `\n\n${"#".repeat(Number(level))} ${stripTags(inner)}\n\n`;
  });
  s = s.replace(/<li\b[^>]*>/gi, "\n- ");
  s = s.replace(/<br\s*\/?>/gi, "\n");
  s = s.replace(/<\/(td|th)\s*>/gi, " | ");
  s = s.replace(
    /<\/?(p|div|section|article|main|header|ul|ol|dl|dt|dd|table|thead|tbody|tfoot|tr|blockquote|figure|figcaption|hr|details|summary)\b[^>]*>/gi,
    "\n\n",
  );
  s = s.replace(/<[^>]*>/g, "");
  s = decodeEntities(s);

  const lines = s
    .split("\n")
    .map((line) => line.replace(/[ \t\f\v ]+/g, " ").trim())
    .map((line) => (line === "-" || line === "|" ? "" : line.replace(/\s*\|\s*$/, "")));
  let text = lines.join("\n").replace(/\n{3,}/g, "\n\n").trim();
  text = text.replace(/\u0000PRE(\d+)\u0000/g, (_m, i: string) => preBlocks[Number(i)].replace(/^\n+|\s+$/g, ""));
  return text;
}

function charsetOf(contentType: string): string {
  const match = contentType.match(/charset=["']?([^"';\s]+)/i);
  return match ? match[1].toLowerCase() : "utf-8";
}

function isTextType(mime: string): boolean {
  return (
    mime === "" ||
    mime.startsWith("text/") ||
    /^application\/([\w.+-]*\+)?(json|xml|javascript|ecmascript|x-www-form-urlencoded)$/.test(mime) ||
    mime === "application/x-javascript"
  );
}

async function readBody(response: Response): Promise<{ bytes: Uint8Array; capped: boolean }> {
  if (!response.body) return { bytes: new Uint8Array(0), capped: false };
  const reader = response.body.getReader();
  const parts: Uint8Array[] = [];
  let size = 0;
  let capped = false;
  while (true) {
    const { done, value } = await reader.read();
    if (done) break;
    parts.push(value);
    size += value.byteLength;
    if (size >= MAX_BODY_BYTES) {
      capped = true;
      await reader.cancel().catch(() => {});
      break;
    }
  }
  const bytes = new Uint8Array(Math.min(size, MAX_BODY_BYTES));
  let offset = 0;
  for (const part of parts) {
    const room = bytes.byteLength - offset;
    if (room <= 0) break;
    bytes.set(part.subarray(0, room), offset);
    offset += Math.min(part.byteLength, room);
  }
  return { bytes, capped };
}

export function parseHttpUrl(input: string): URL {
  let url: URL;
  try {
    url = new URL(input.trim());
  } catch {
    throw new Error(`Invalid URL: ${input}`);
  }
  if (url.protocol !== "http:" && url.protocol !== "https:") {
    throw new Error(`Only http and https URLs can be fetched, not ${url.protocol}`);
  }
  return url;
}

export async function fetchText(input: string, options: FetchTextOptions = {}): Promise<FetchTextResult> {
  const url = parseHttpUrl(input);
  const maxLength = options.maxLength && options.maxLength > 0 ? Math.floor(options.maxLength) : DEFAULT_MAX_LENGTH;
  const timeout = AbortSignal.timeout(options.timeoutMs ?? DEFAULT_TIMEOUT_MS);
  const signal = options.signal ? AbortSignal.any([options.signal, timeout]) : timeout;

  let response: Response;
  try {
    response = await fetch(url, {
      redirect: "follow",
      signal,
      headers: {
        "User-Agent": "Mozilla/5.0 (compatible; pi-web-fetch)",
        Accept: "text/html,application/xhtml+xml,text/plain;q=0.9,application/json;q=0.8,*/*;q=0.5",
      },
    });
  } catch (err: any) {
    if (timeout.aborted) throw new Error(`Timed out fetching ${url.href}`);
    const cause = err?.cause?.message ?? err?.cause?.code;
    throw new Error(`Could not fetch ${url.href}: ${err?.message ?? err}${cause ? ` (${cause})` : ""}`);
  }

  const contentType = response.headers.get("content-type") ?? "";
  const mime = contentType.split(";")[0].trim().toLowerCase();
  const finalUrl = response.url || url.href;
  const { bytes, capped } = await readBody(response);

  let title: string | undefined;
  let text: string;
  if (!isTextType(mime)) {
    text = `[${mime} content, ${bytes.byteLength}${capped ? "+" : ""} bytes, not shown as text]`;
  } else {
    let decoder: TextDecoder;
    try {
      decoder = new TextDecoder(charsetOf(contentType));
    } catch {
      decoder = new TextDecoder("utf-8");
    }
    const raw = decoder.decode(bytes);
    const looksLikeHtml = mime.includes("html") || (mime === "" && /^\s*<(!doctype html|html)\b/i.test(raw));
    if (looksLikeHtml) {
      title = extractTitle(raw);
      text = htmlToText(raw);
    } else {
      text = raw.trim();
    }
    if (capped) text += `\n\n[body cut at ${MAX_BODY_BYTES} bytes]`;
  }

  const totalLength = text.length;
  const truncated = totalLength > maxLength;
  if (truncated) text = text.slice(0, maxLength);

  return {
    ok: response.ok,
    status: response.status,
    statusText: response.statusText,
    finalUrl,
    contentType: mime,
    title,
    text,
    totalLength,
    truncated,
  };
}

export function formatFetchResult(result: FetchTextResult): string {
  const header = [
    `URL: ${result.finalUrl}`,
    `Status: ${result.status}${result.statusText ? ` ${result.statusText}` : ""}`,
  ];
  if (result.contentType) header.push(`Content-Type: ${result.contentType}`);
  if (result.title) header.push(`Title: ${result.title}`);
  let body = result.text || "[empty page]";
  if (result.truncated) {
    body += `\n\n[truncated: showing the first ${result.text.length} of ${result.totalLength} characters; raise max_length to read more]`;
  }
  return `${header.join("\n")}\n\n${body}`;
}

// Runs one web_fetch call. Returns the tool result for a 2xx page and throws
// a plain error for anything else, which pi shows as a failed tool call.
export async function runWebFetch(
  params: { url: string; max_length?: number },
  signal?: AbortSignal,
): Promise<{ content: { type: "text"; text: string }[]; details: Record<string, unknown> }> {
  const result = await fetchText(params.url, { maxLength: params.max_length, signal });
  const details = {
    url: params.url,
    finalUrl: result.finalUrl,
    status: result.status,
    contentType: result.contentType,
    truncated: result.truncated,
  };
  if (!result.ok) {
    const excerpt = result.text ? `\n\n${result.text.slice(0, 500)}` : "";
    throw new Error(
      `HTTP ${result.status}${result.statusText ? ` ${result.statusText}` : ""} for ${result.finalUrl}${excerpt}`,
    );
  }
  return { content: [{ type: "text", text: formatFetchResult(result) }], details };
}
