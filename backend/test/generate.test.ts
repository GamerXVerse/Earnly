import assert from "node:assert/strict";
import { test } from "node:test";
import { generateWithGroq } from "../lib/groq.js";
import { practiceHandler, type PracticeDependencies } from "../lib/handlers.js";
import { HTTPError } from "../lib/http.js";

const identifier = Buffer.alloc(32, 1).toString("base64");
const nonce = "a".repeat(64);
const proof = Buffer.from("fixture").toString("base64");
const testCandidate = { recipe: "quadratic", a: 13, b: 17 } as const;

function generation(signed: unknown = { nonce, recipes: ["quadratic"] }, assertion = proof) {
  const payload = Buffer.from(JSON.stringify(signed)).toString("base64");
  return new Request("https://practice.example/api/questions/generate", {
    method: "POST", headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ keyID: identifier, payload, assertion }),
  });
}

function fixture(fetcher: typeof fetch) {
  const enrollment = { publicKey: "fixture", signCount: 0 };
  let available = true;
  const deps: PracticeDependencies = {
    storage: {
      async limitIngress() {},
      async issue() { return nonce; },
      async saveEnrollment() { return true; },
      async key() { return { raw: "fixture", enrollment }; },
      async consume(_key, proposedNonce) {
        if (proposedNonce !== nonce || !available) throw new HTTPError(401, "invalid_or_replayed_assertion");
        available = false;
      },
    },
    verifyEnrollment: () => enrollment.publicKey,
    verifyRequest: (_payload, received) => {
      if (received.toString() !== "fixture") throw new Error("bad signature");
      return 1;
    },
    generate: recipes => generateWithGroq(recipes, { apiKey: "test-provider-secret", model: "openai/gpt-oss-120b" }, fetcher),
  };
  return { handler: practiceHandler("generate", () => deps), deps };
}

function completion(value: unknown, finish = "stop") {
  return Response.json({ choices: [{ finish_reason: finish, message: { content: JSON.stringify(value) } }] });
}

test("strict Groq schema with scoped inputs and bounded output; nonce replay is denied", async () => {
  let calls = 0;
  const { handler } = fixture(async (url, init) => {
    calls++;
    assert.equal(url, "https://api.groq.com/openai/v1/chat/completions");
    assert.equal(new Headers(init?.headers).get("Authorization"), "Bearer test-provider-secret");
    assert.ok(init?.signal instanceof AbortSignal);
    const request = JSON.parse(String(init?.body));
    assert.equal(request.max_completion_tokens, 768);
    assert.equal(request.model, "openai/gpt-oss-120b");
    assert.equal(request.response_format.json_schema.strict, true);
    const context = JSON.parse(request.messages[1].content);
    assert.deepEqual(Object.keys(context), ["recipes", "variation"]);
    assert.deepEqual(context.recipes, ["quadratic"]);
    return completion({ candidates: [testCandidate] });
  });
  const response = await handler(generation());
  assert.equal(response.status, 200);
  assert.equal(response.headers.get("Cache-Control"), "no-store");
  assert.deepEqual(await response.json(), { candidates: [testCandidate] });
  assert.equal((await handler(generation())).status, 401);
  assert.equal(calls, 1);
});

test("rejects bad methods, oversized bodies, arbitrary profile data, repeated or unknown skills, and bad signatures", async () => {
  const { handler } = fixture(async () => assert.fail("provider must receive no request"));
  assert.equal((await handler(new Request("https://practice.example"))).status, 405);
  const oversized = new Request("https://practice.example", {
    method: "POST", headers: { "Content-Type": "application/json" }, body: " ".repeat(4100),
  });
  assert.equal((await handler(oversized)).status, 413);
  assert.equal((await handler(generation({ nonce, recipes: ["quadratic"], name: "Example" }))).status, 400);
  assert.equal((await handler(generation({ nonce, recipes: ["novel"] }))).status, 400);
  assert.equal((await handler(generation({ nonce, recipes: ["quadratic", "quadratic"] }))).status, 400);
  assert.equal((await handler(generation(undefined, Buffer.from("forged").toString("base64")))).status, 401);
});

test("server quota and provider rate limit return Retry-After without retrying Groq", async () => {
  let calls = 0;
  const limited = fixture(async () => {
    calls++;
    return new Response(null, { status: 429, headers: { "Retry-After": "120" } });
  });
  const response = await limited.handler(generation());
  assert.equal(response.status, 429);
  assert.equal(response.headers.get("Retry-After"), "120");
  assert.equal(calls, 1);

  const local = fixture(async () => assert.fail("rate limit must precede inference"));
  local.deps.storage.consume = async () => { throw new HTTPError(429, "generation_quota", 90); };
  const result = await local.handler(generation());
  assert.equal(result.status, 429);
  assert.equal(result.headers.get("Retry-After"), "90");
});

test("transient provider errors get at most one retry, and network failures become JSON fallback errors", async () => {
  let calls = 0;
  const failed = fixture(async () => {
    calls++;
    return new Response(null, { status: 503 });
  });
  const response = await failed.handler(generation());
  assert.equal(response.status, 503);
  assert.deepEqual(await response.json(), { error: "provider_unavailable" });
  assert.equal(calls, 2);

  const offline = fixture(async () => { throw new TypeError("network unavailable"); });
  assert.equal((await offline.handler(generation())).status, 503);
});

test("rejects malformed, repeated, out-of-range, off-topic, or truncated AI responses", async () => {
  const invalid = [
    { candidates: [{ ...testCandidate, a: 41 }] },
    { candidates: [{ ...testCandidate, b: 12.5 }] },
    { candidates: [{ ...testCandidate, recipe: "area" }] },
    { candidates: [{ ...testCandidate, text: "unchecked wording" }] },
    { candidates: [testCandidate, testCandidate] },
    { candidates: [], profile: "unexpected" },
  ];
  for (const candidate of invalid) {
    const { handler } = fixture(async () => completion(candidate));
    assert.equal((await handler(generation())).status, 502);
  }
  const partial = fixture(async () => completion({ candidates: [testCandidate] }, "length"));
  assert.equal((await partial.handler(generation())).status, 502);
  const malformed = fixture(async () => new Response("not json"));
  assert.equal((await malformed.handler(generation())).status, 502);
});

test("enrollment requires App Attest verification before a key can be persisted", async () => {
  const { deps } = fixture(async () => assert.fail("no inference"));
  const handler = practiceHandler("enroll", () => deps);
  const request = () => new Request("https://practice.example/api/attest/enroll", {
    method: "POST", headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ keyID: identifier, nonce, attestation: proof }),
  });
  assert.equal((await handler(request())).status, 200);
  deps.verifyEnrollment = () => { throw new Error("certificate chain refused"); };
  deps.storage.saveEnrollment = async () => assert.fail("unauthenticated enrollment must never be persisted");
  assert.equal((await handler(request())).status, 401);
});

test("all compiled API entry points load without production credentials", async () => {
  const endpoints = await Promise.all([
    import("../api/attest/challenge.js"),
    import("../api/attest/enroll.js"),
    import("../api/questions/generate.js"),
  ]);
  for (const endpoint of endpoints) {
    const response = await endpoint.default.fetch(new Request("https://practice.example"));
    assert.equal(response.status, 405);
    assert.deepEqual(await response.json(), { error: "method_not_allowed" });
  }
});
