import { isIP } from "node:net";
import { createHmac, randomBytes } from "node:crypto";
import { HTTPError } from "./http.js";

export type Purpose = "enroll" | "generate";
export type Enrollment = { publicKey: string; signCount: number };
export type StoredKey = { raw: string; enrollment: Enrollment };

export interface AttestationStorage {
  limitIngress(request: Request): Promise<void>;
  issue(keyID: string, purpose: Purpose): Promise<string>;
  saveEnrollment(keyID: string, nonce: string, publicKey: string): Promise<boolean>;
  key(keyID: string): Promise<StoredKey | null>;
  consume(keyID: string, nonce: string, stored: StoredKey, signCount: number): Promise<void>;
}

const keyTTL = 90 * 86400;
const prefix = "earnly:sat:v1:";
const key = (id: string) => `${prefix}key:${id}`;
const challenge = (nonce: string) => `${prefix}nonce:${nonce}`;

const ingressScript = `
if tonumber(redis.call("GET", KEYS[1]) or "0") >= 24
or tonumber(redis.call("GET", KEYS[2]) or "0") >= 120
or tonumber(redis.call("GET", KEYS[3]) or "0") >= 3000 then return 0 end
for i, k in ipairs(KEYS) do
  if redis.call("INCR", k) == 1 then redis.call("EXPIRE", k, tonumber(ARGV[i])) end
end
return 1
`;

const enrollScript = `
if redis.call("GET", KEYS[1]) ~= ARGV[1] then return 0 end
redis.call("DEL", KEYS[1])
return redis.call("SET", KEYS[2], ARGV[2], "NX", "EX", ARGV[3]) and 1 or 0
`;

const consumeScript = `
if redis.call("GET", KEYS[1]) ~= ARGV[1] or redis.call("GET", KEYS[2]) ~= ARGV[2] then return -1 end
redis.call("DEL", KEYS[1])
redis.call("SET", KEYS[2], ARGV[3], "EX", ARGV[4])
if redis.call("EXISTS", KEYS[3]) == 1 then return redis.call("TTL", KEYS[3]) + 1 end
if tonumber(redis.call("GET", KEYS[4]) or "0") >= 4
or tonumber(redis.call("GET", KEYS[5]) or "0") >= 500 then return tonumber(ARGV[5]) end
redis.call("SET", KEYS[3], "1", "EX", 90)
for i = 4, 5 do
  if redis.call("INCR", KEYS[i]) == 1 then redis.call("EXPIRE", KEYS[i], tonumber(ARGV[5])) end
end
return 0
`;

export class RedisStorage implements AttestationStorage {
  private readonly url: string;
  private readonly token: string;
  private readonly salt: string;

  constructor(url: string, token: string, salt: string) {
    this.url = url;
    this.token = token;
    this.salt = salt;
  }

  private async command<T>(...command: (string | number)[]): Promise<T> {
    const response = await fetch(this.url, {
      method: "POST", redirect: "error", signal: AbortSignal.timeout(1_500),
      headers: { Authorization: `Bearer ${this.token}`, "Content-Type": "application/json" },
      body: JSON.stringify(command),
    });
    if (!response.ok) throw new Error("Redis unavailable");
    const body = await response.json();
    if (!Object.hasOwn(body, "result") || body.error) throw new Error("Redis command failed");
    return body.result as T;
  }

  async limitIngress(request: Request) {
    const ip = request.headers.get("x-vercel-forwarded-for");
    if (!ip || !isIP(ip)) throw new HTTPError(403, "untrusted_request_origin");
    const hash = createHmac("sha256", this.salt).update(ip).digest("hex");
    const minute = Math.floor(Date.now() / 60_000);
    const day = Math.floor(minute / 1440);
    const result = await this.command<number>("EVAL", ingressScript, 3,
      `${prefix}ip:${minute}:${hash}`, `${prefix}ingress:${minute}`, `${prefix}ingress-day:${day}`,
      61, 61, 86400);
    if (result !== 1) throw new HTTPError(429, "ingress_rate_limited", 60);
  }

  async issue(keyID: string, purpose: Purpose) {
    const nonce = randomBytes(32).toString("hex");
    if (await this.command("SET", challenge(nonce), `${purpose}:${keyID}`, "EX", 120, "NX") !== "OK") {
      throw new Error("Failed to store challenge");
    }
    return nonce;
  }

  async saveEnrollment(keyID: string, nonce: string, publicKey: string) {
    return await this.command<number>("EVAL", enrollScript, 2, challenge(nonce), key(keyID),
      `enroll:${keyID}`, JSON.stringify({ publicKey, signCount: 0 }), keyTTL) === 1;
  }

  async key(keyID: string) {
    const raw = await this.command<string | null>("GET", key(keyID));
    return raw === null ? null : { raw, enrollment: JSON.parse(raw) as Enrollment };
  }

  async consume(keyID: string, nonce: string, stored: StoredKey, signCount: number) {
    const now = Math.floor(Date.now() / 1000);
    const day = Math.floor(now / 86400);
    const secondsLeft = 86400 - now % 86400;
    const result = await this.command<number>("EVAL", consumeScript, 5,
      challenge(nonce), key(keyID), `${prefix}cooldown:${keyID}`, `${prefix}key-day:${day}:${keyID}`,
      `${prefix}provider-day:${day}`, `generate:${keyID}`, stored.raw,
      JSON.stringify({ ...stored.enrollment, signCount }), keyTTL, secondsLeft);
    if (result === -1) throw new HTTPError(401, "invalid_or_replayed_assertion");
    if (result > 0) throw new HTTPError(429, "generation_quota", result);
    if (result !== 0) throw new Error("Failed to reserve quota");
  }
}
