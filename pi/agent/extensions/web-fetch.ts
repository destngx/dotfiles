import { Type } from "@sinclair/typebox";
import { DEFAULT_MAX_LENGTH, runWebFetch } from "./lib/fetch-text.ts";

export default function (pi: any) {
  // Registers web_fetch in Pi's tool schema.
  // The ai-gateway has no fetch route, so the page is fetched from the pi
  // process itself and its HTML is reduced to readable text here.
  pi.registerTool({
    name: "web_fetch",
    label: "Web Fetch",
    description:
      "Fetch a web page or other http(s) URL and return its readable text, with the final URL after redirects and the HTTP status. " +
      `Output is cut at max_length characters (default ${DEFAULT_MAX_LENGTH}). Use web_search to find pages, web_fetch to read one.`,
    parameters: Type.Object({
      url: Type.String({ description: "The http or https URL to fetch" }),
      max_length: Type.Optional(
        Type.Integer({
          description: `Most characters of page text to return (default ${DEFAULT_MAX_LENGTH})`,
          minimum: 1,
        }),
      ),
    }),
    async execute(_toolCallId: string, params: { url: string; max_length?: number }, signal?: AbortSignal) {
      return runWebFetch(params, signal);
    },
  });
}
