export class HTTPError extends Error {
  readonly status: number;
  readonly code: string;
  readonly retryAfter?: number;

  constructor(status: number, code: string, retryAfter?: number) {
    super(code);
    this.status = status;
    this.code = code;
    this.retryAfter = retryAfter;
  }
}

export function json(value: unknown, status = 200, retryAfter?: number): Response {
  const headers = new Headers({ "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff" });
  if (retryAfter !== undefined) headers.set("Retry-After", String(retryAfter));
  if (status === 405) headers.set("Allow", "POST");
  return Response.json(value, { status, headers });
}

export function parseJSON(bytes: Uint8Array): unknown {
  try {
    return JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(bytes));
  } catch {
    throw new HTTPError(400, "invalid_json");
  }
}

export async function readJSON(request: Request, maxBytes: number): Promise<unknown> {
  if (request.headers.get("Content-Type")?.split(";")[0].trim().toLowerCase() !== "application/json") {
    throw new HTTPError(415, "unsupported_media_type");
  }
  if (Number(request.headers.get("Content-Length")) > maxBytes) throw new HTTPError(413, "body_too_large");
  const reader = request.body?.getReader();
  if (!reader) throw new HTTPError(400, "missing_body");
  const chunks: Uint8Array[] = [];
  let size = 0;
  while (true) {
    const { done, value } = await reader.read();
    if (done) break;
    size += value.byteLength;
    if (size > maxBytes) {
      await reader.cancel();
      throw new HTTPError(413, "body_too_large");
    }
    chunks.push(value);
  }
  return parseJSON(Buffer.concat(chunks, size));
}

export function base64(value: unknown, maxBytes: number): Buffer | null {
  if (typeof value !== "string" || value.length > 4 * Math.ceil(maxBytes / 3) || !value.length) return null;
  const bytes = Buffer.from(value, "base64");
  return bytes.length <= maxBytes && bytes.toString("base64") === value ? bytes : null;
}
