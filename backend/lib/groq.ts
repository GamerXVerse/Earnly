import { randomInt } from "node:crypto";
import { candidates, structuredOutput, type Candidate, type Recipe } from "./questions.ts";

export class ProviderError extends Error {
  readonly kind: "unavailable" | "invalid" | "rate_limited";
  readonly retryAfter: number;

  constructor(kind: ProviderError["kind"], retryAfter = 90) {
    super(kind);
    this.kind = kind;
    this.retryAfter = retryAfter;
  }
}

export function retrySeconds(value: string | null): number {
  if (value === null) return 90;
  const numeric = Number(value);
  const seconds = Number.isFinite(numeric) ? numeric : (Date.parse(value) - Date.now()) / 1000;
  return Number.isFinite(seconds) ? Math.max(1, Math.min(86400, Math.ceil(seconds))) : 90;
}

export async function generateWithGroq(
  targets: Recipe[], settings: { apiKey: string; model: string },
  fetcher: typeof fetch = fetch,
): Promise<Candidate[]> {
  const signal = AbortSignal.timeout(7_000);
  const request = JSON.stringify({
    model: settings.model,
    ...(settings.model.startsWith("openai/gpt-oss-") ? { reasoning_effort: "low" } : {}),
    max_completion_tokens: 768,
    temperature: 0.7,
    response_format: structuredOutput,
    messages: [
      { role: "system", content: "Propose SAT math template parameters. For each requested recipe return exactly one candidate using two integers between 12 and 40 inclusive. Use the variation seed to vary operand pairs across requests. Return only the schema fields." },
      { role: "user", content: JSON.stringify({ recipes: targets, variation: randomInt(1_000_000) }) },
    ],
  });

  for (let attempt = 0; attempt < 2; attempt++) {
    let response: Response;
    try {
      response = await fetcher("https://api.groq.com/openai/v1/chat/completions", {
        method: "POST",
        headers: { Authorization: `Bearer ${settings.apiKey}`, "Content-Type": "application/json" },
        body: request, signal, redirect: "error",
      });
    } catch {
      // A transport timeout can leave completion status unknown. Preserve the usage budget.
      throw new ProviderError("unavailable");
    }
    if (response.status === 429) {
      throw new ProviderError("rate_limited", retrySeconds(response.headers.get("Retry-After")));
    }
    if (attempt === 0 && [502, 503, 504].includes(response.status) && !signal.aborted) {
      await response.body?.cancel();
      continue;
    }
    if (!response.ok) throw new ProviderError("unavailable");
    try {
      const completion = await response.json();
      const choice = completion?.choices?.[0];
      if (choice?.finish_reason !== "stop" || typeof choice.message?.content !== "string") {
        throw new ProviderError("invalid");
      }
      const result = candidates(JSON.parse(choice.message.content), targets);
      if (!result) throw new ProviderError("invalid");
      return result;
    } catch {
      throw new ProviderError(signal.aborted ? "unavailable" : "invalid");
    }
  }
  throw new ProviderError("unavailable");
}
