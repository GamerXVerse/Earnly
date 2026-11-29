import { verifyAssertion, verifyAttestation } from "node-app-attest";
import { generateWithGroq } from "./groq.ts";
import type { PracticeDependencies } from "./handlers.ts";
import { RedisStorage } from "./storage.ts";

function required(name: string): string {
  const value = process.env[name]?.trim();
  if (!value) throw new Error("Missing configuration");
  return value;
}

export function production(): PracticeDependencies {
  const teamIdentifier = required("EARNLY_APPLE_TEAM_ID");
  const bundleIdentifier = required("EARNLY_BUNDLE_ID");
  const apiKey = required("GROQ_API_KEY");
  const model = process.env.GROQ_MODEL?.trim() || "openai/gpt-oss-120b";
  const redisURL = new URL(required("UPSTASH_REDIS_REST_URL"));
  const salt = required("EARNLY_RATE_LIMIT_SALT");
  if (!/^[A-Z0-9]{10}$/.test(teamIdentifier) || redisURL.protocol !== "https:" || salt.length < 32) {
    throw new Error("Invalid configuration");
  }
  const allowDevelopmentEnvironment = process.env.VERCEL_ENV !== "production"
    && process.env.EARNLY_APP_ATTEST_DEVELOPMENT === "1";

  return {
    storage: new RedisStorage(redisURL.toString(), required("UPSTASH_REDIS_REST_TOKEN"), salt),
    verifyEnrollment: (keyId, challenge, attestation) => verifyAttestation({
      keyId, challenge, attestation, bundleIdentifier, teamIdentifier, allowDevelopmentEnvironment,
    }).publicKey,
    verifyRequest: (payload, assertion, enrollment) => verifyAssertion({
      payload, assertion, bundleIdentifier, teamIdentifier, ...enrollment,
    }).signCount,
    generate: targets => generateWithGroq(targets, { apiKey, model }),
  };
}
