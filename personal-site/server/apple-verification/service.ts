import { createHash, timingSafeEqual } from "node:crypto";
import type { PurchaseVerifier } from "./contracts.ts";

const limit = 262144;
function reply(status: number, value: unknown) {
  return new Response(JSON.stringify(value), {
    status,
    headers: {
      "content-type": "application/json",
      "cache-control": "no-store",
      "x-robots-tag": "noindex, nofollow, noarchive",
    },
  });
}
function authorized(header: string | null, secret: string) {
  if (!header || header.length !== 71 || !header.startsWith("Bearer ")) {
    return false;
  }
  const digest = (value: string) => createHash("sha256").update(value).digest();
  return timingSafeEqual(digest(header.slice(7)), digest(secret));
}
async function readBody(request: Request) {
  if (!request.headers.get("content-type")?.startsWith("application/json")) {
    throw new Error("invalid_request");
  }
  const reader = request.body?.getReader();
  if (!reader) throw new Error("invalid_request");
  const chunks: Uint8Array[] = [];
  let size = 0;
  try {
    while (true) {
      const part = await reader.read();
      if (part.done) break;
      size += part.value.length;
      if (size > limit) {
        await reader.cancel();
        throw new Error("payload_too_large");
      }
      chunks.push(part.value);
    }
  } finally {
    reader.releaseLock();
  }
  const data = new Uint8Array(size);
  let offset = 0;
  for (const chunk of chunks) {
    data.set(chunk, offset);
    offset += chunk.length;
  }
  try {
    const parsed = JSON.parse(new TextDecoder().decode(data));
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
      throw new Error();
    }
    return parsed as Record<string, unknown>;
  } catch {
    throw new Error("invalid_request");
  }
}
export function createAppleVerificationService(
  config: {
    secret: string;
    verifier: PurchaseVerifier;
    health?: () => unknown;
  },
) {
  return async (request: Request): Promise<Response> => {
    if (!/^[a-f0-9]{64}$/.test(config.secret)) {
      return reply(503, { error: { code: "server_unavailable" } });
    }
    if (!authorized(request.headers.get("authorization"), config.secret)) {
      return reply(401, { error: { code: "unauthorized" } });
    }
    if (request.method === "GET") {
      return reply(
        200,
        config.health?.() ?? { ready: true, environment: "Sandbox" },
      );
    }
    if (request.method !== "POST") {
      return reply(405, { error: { code: "method_not_allowed" } });
    }
    try {
      const body = await readBody(request);
      if (
        Object.keys(body).length !== 2 ||
        !["transaction", "notification"].includes(String(body.kind)) ||
        typeof body.signed_payload !== "string" || !body.signed_payload.length
      ) throw new Error("invalid_request");
      if (
        body.signed_payload.length >
          (body.kind === "transaction" ? 80000 : 240000)
      ) throw new Error("payload_too_large");
      const verified = body.kind === "transaction"
        ? await config.verifier.transaction(body.signed_payload)
        : await config.verifier.notification(body.signed_payload);
      return reply(200, { verified });
    } catch (error) {
      const code = error instanceof Error
        ? error.message
        : "server_unavailable";
      const safe = [
          "invalid_request",
          "invalid_signature",
          "invalid_transaction",
          "payload_too_large",
        ].includes(code)
        ? code
        : "server_unavailable";
      return reply(
        safe === "payload_too_large"
          ? 413
          : safe === "server_unavailable"
          ? 503
          : 400,
        { error: { code: safe } },
      );
    }
  };
}
