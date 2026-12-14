// Server-sent events parsing shared by the web tools.
// pi loads only top-level files and folders with an index.ts as extensions,
// so modules in this folder are helpers, not extensions.

export interface SseParser {
  // Feed decoded text as it arrives. Returns the data payloads of events
  // completed by this chunk. A line cut at the end of the chunk is kept
  // and finished by the next push or by end().
  push(text: string): string[];
  // Call once the stream is done. Parses any leftover line and returns the
  // payload of an event the stream ended without a blank line after.
  end(): string[];
}

export function createSseParser(): SseParser {
  let buffer = "";
  let dataLines: string[] = [];
  let ready: string[] = [];

  function dispatch() {
    if (dataLines.length > 0) {
      ready.push(dataLines.join("\n"));
      dataLines = [];
    }
  }

  function processLine(rawLine: string) {
    const line = rawLine.endsWith("\r") ? rawLine.slice(0, -1) : rawLine;
    if (line === "") {
      dispatch();
      return;
    }
    if (line.startsWith(":")) return;
    const colon = line.indexOf(":");
    const field = colon === -1 ? line : line.slice(0, colon);
    let value = colon === -1 ? "" : line.slice(colon + 1);
    if (value.startsWith(" ")) value = value.slice(1);
    if (field === "data") dataLines.push(value);
  }

  function take(): string[] {
    const out = ready;
    ready = [];
    return out;
  }

  return {
    push(text: string) {
      buffer += text;
      let newline: number;
      while ((newline = buffer.indexOf("\n")) !== -1) {
        processLine(buffer.slice(0, newline));
        buffer = buffer.slice(newline + 1);
      }
      return take();
    },
    end() {
      if (buffer !== "") {
        processLine(buffer);
        buffer = "";
      }
      dispatch();
      return take();
    },
  };
}

export interface ResponseStreamResult {
  text: string;
  // One entry per event that could not be used: a payload that is not JSON,
  // or an error event from the API.
  errors: string[];
}

function preview(raw: string): string {
  return raw.length > 200 ? `${raw.slice(0, 200)}...` : raw;
}

// Reads an OpenAI Responses API stream and joins its output text deltas.
export async function readResponseStream(
  stream: ReadableStream<Uint8Array>,
): Promise<ResponseStreamResult> {
  const reader = stream.getReader();
  const decoder = new TextDecoder();
  const parser = createSseParser();
  let text = "";
  const errors: string[] = [];

  function handle(payload: string) {
    const raw = payload.trim();
    if (!raw || raw === "[DONE]") return;
    let parsed: any;
    try {
      parsed = JSON.parse(raw);
    } catch (err: any) {
      errors.push(`unparseable event (${err.message}): ${preview(raw)}`);
      return;
    }
    if (parsed?.type === "response.output_text.delta" && typeof parsed.delta === "string") {
      text += parsed.delta;
    } else if (parsed?.type === "error" || parsed?.type === "response.failed") {
      const message = parsed.message ?? parsed.error?.message ?? parsed.response?.error?.message;
      errors.push(`${parsed.type} event: ${message ?? preview(raw)}`);
    }
  }

  while (true) {
    const { done, value } = await reader.read();
    if (done) break;
    for (const payload of parser.push(decoder.decode(value, { stream: true }))) handle(payload);
  }
  const tail = decoder.decode();
  if (tail) for (const payload of parser.push(tail)) handle(payload);
  for (const payload of parser.end()) handle(payload);

  return { text, errors };
}
