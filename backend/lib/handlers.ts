import { base64, HTTPError, json, parseJSON, readJSON } from "./http.js";
import { ProviderError } from "./groq.js";
import { exact, recipeList, type Candidate, type Recipe } from "./questions.js";
import type { AttestationStorage, Enrollment } from "./storage.js";

export interface PracticeDependencies {
  storage: AttestationStorage;
  verifyEnrollment: (keyID: string, nonce: string, proof: Buffer) => Promise<string> | string;
  verifyRequest: (payload: Buffer, proof: Buffer, enrollment: Enrollment) => number;
  generate: (targets: Recipe[]) => Promise<Candidate[]>;
}

type Route = "challenge" | "enroll" | "generate";

function keyID(value: unknown): value is string { return base64(value, 32)?.length === 32; }
function nonce(value: unknown): value is string { return typeof value === "string" && /^[a-f\d]{64}$/.test(value); }

export function practiceHandler(route: Route, load: () => PracticeDependencies) {
  return async (request: Request): Promise<Response> => {
    try {
      if (request.method !== "POST") throw new HTTPError(405, "method_not_allowed");
      const body = await readJSON(request, route === "enroll" ? 16_384 : 4096);
      const deps = load();
      await deps.storage.limitIngress(request);

      if (route === "challenge") {
        if (!exact(body, ["keyID", "purpose"]) || !keyID(body.keyID)
            || (body.purpose !== "enroll" && body.purpose !== "generate")) {
          throw new HTTPError(400, "invalid_challenge_request");
        }
        if (body.purpose === "generate" && !await deps.storage.key(body.keyID)) {
          throw new HTTPError(404, "enrollment_required");
        }
        return json({ nonce: await deps.storage.issue(body.keyID, body.purpose) });
      }

      if (route === "enroll") {
        if (!exact(body, ["keyID", "nonce", "attestation"]) || !keyID(body.keyID) || !nonce(body.nonce)) {
          throw new HTTPError(400, "invalid_enrollment_request");
        }
        const proof = base64(body.attestation, 11_000);
        if (!proof) throw new HTTPError(400, "invalid_attestation_encoding");
        let publicKey: string;
        try {
          publicKey = await deps.verifyEnrollment(body.keyID, body.nonce, proof);
        } catch {
          throw new HTTPError(401, "invalid_attestation");
        }
        if (!await deps.storage.saveEnrollment(body.keyID, body.nonce, publicKey)) {
          throw new HTTPError(401, "invalid_or_replayed_challenge");
        }
        return json({ enrolled: true });
      }

      if (!exact(body, ["keyID", "payload", "assertion"]) || !keyID(body.keyID)) {
        throw new HTTPError(400, "invalid_generation_request");
      }
      const payload = base64(body.payload, 512);
      const proof = base64(body.assertion, 1024);
      if (!payload || !proof) throw new HTTPError(400, "invalid_assertion_encoding");
      const intent = parseJSON(payload);
      if (!exact(intent, ["nonce", "recipes"]) || !nonce(intent.nonce) || !recipeList(intent.recipes)) {
        throw new HTTPError(400, "invalid_generation_intent");
      }
      const stored = await deps.storage.key(body.keyID);
      if (!stored) throw new HTTPError(404, "enrollment_required");
      let counter: number;
      try {
        counter = deps.verifyRequest(payload, proof, stored.enrollment);
      } catch {
        throw new HTTPError(401, "invalid_or_replayed_assertion");
      }
      if (!Number.isSafeInteger(counter) || counter <= stored.enrollment.signCount) {
        throw new HTTPError(401, "invalid_or_replayed_assertion");
      }
      await deps.storage.consume(body.keyID, intent.nonce, stored, counter);
      return json({ candidates: await deps.generate(intent.recipes) });
    } catch (error) {
      if (error instanceof HTTPError) return json({ error: error.code }, error.status, error.retryAfter);
      if (error instanceof ProviderError) {
        if (error.kind === "rate_limited") return json({ error: "provider_rate_limited" }, 429, error.retryAfter);
        return json({ error: `provider_${error.kind}` }, error.kind === "invalid" ? 502 : 503);
      }
      return json({ error: "service_unavailable" }, 503);
    }
  };
}
