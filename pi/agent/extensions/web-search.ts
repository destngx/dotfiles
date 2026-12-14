import { Type } from "@sinclair/typebox";
import * as fs from "fs";
import * as path from "path";
import * as os from "os";
import { readResponseStream } from "./lib/sse.ts";

function getProviderBaseUrl(): string {
  try {
    const globalModels = path.join(os.homedir(), "projects/dotfiles/pi/agent/models.json");
    if (fs.existsSync(globalModels)) {
      const json = JSON.parse(fs.readFileSync(globalModels, "utf8"));
      const base = json.providers?.["anthropic"]?.baseUrl || json.providers?.["openai"]?.baseUrl;
      if (base) return base.replace(/\/v1\/?$/, "");
    }
  } catch {}
  return process.env.ANTHROPIC_BASE_URL || process.env.OPENAI_BASE_URL || process.env.AI_GATEWAY_URL || "http://localhost:8080";
}

export default function (pi: any) {
  // Registers web_search in Pi's tool schema.
  // When sent to the AI Gateway, the gateway automatically intercepts this tool name
  // and routes it to OpenAI/Codex native server-side search in a single streaming turn.
  pi.registerTool({
    name: "web_search",
    label: "Web Search",
    description: "Search the web for up-to-date information, documentation, news, or live data via AI Gateway.",
    parameters: Type.Object({
      query: Type.String({ description: "The search query or question to research" }),
    }),
    async execute(_toolCallId: string, params: { query: string }) {
      try {
        const baseUrl = getProviderBaseUrl();
        const response = await fetch(`${baseUrl}/v1/responses`, {
          method: "POST",
          headers: {
            "Content-Type": "application/json",
            "X-AI-Provider": "openai",
          },
          body: JSON.stringify({
            model: "gpt-6-luna",
            stream: true,
            tools: [{ type: "web_search" }],
            input: [
              {
                role: "user",
                content: [
                  {
                    type: "input_text",
                    text: `Search the web and provide concise facts, summary, and source URLs for: ${params.query}`,
                  },
                ],
              },
            ],
          }),
        });

        if (!response.ok) {
          const errText = await response.text();
          return {
            content: [{ type: "text", text: `AI Gateway search error (${response.status}): ${errText}` }],
            isError: true,
          };
        }

        if (!response.body) {
          return {
            content: [{ type: "text", text: "Error: No response stream received from gateway." }],
            isError: true,
          };
        }

        // Event lines can span network chunks, so the parser keeps a partial
        // line until the rest arrives and reports events it cannot read.
        const { text, errors } = await readResponseStream(response.body);
        if (!text && errors.length > 0) {
          return {
            content: [{ type: "text", text: `Web search stream failed:\n${errors.join("\n")}` }],
            isError: true,
          };
        }

        let resultText = text || "No search results returned.";
        if (errors.length > 0) {
          resultText += `\n\n[web_search warning: ${errors.length} stream event(s) could not be read, so the text above may be incomplete]\n${errors.join("\n")}`;
        }

        return {
          content: [{ type: "text", text: resultText }],
        };
      } catch (err: any) {
        return {
          content: [{ type: "text", text: `Web search execution failed: ${err.message}` }],
          isError: true,
        };
      }
    },
  });
}
