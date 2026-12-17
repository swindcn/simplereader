import type { IncomingMessage, ServerResponse } from "node:http";
import { createAppleVerificationService } from "../server/apple-verification/service.ts";
import { createAppleVerifier } from "../server/apple-verification/verifier.ts";
import { checkAppleCertificateRuntime } from "../server/apple-verification/runtime.ts";

let service: ReturnType<typeof createAppleVerificationService> | undefined;
function getService() {
  if (!service) {
    checkAppleCertificateRuntime();
    service = createAppleVerificationService({
      secret: process.env.LUCIDREAD_APPLE_PRODUCTION_RELAY_SECRET ?? "",
      verifier: createAppleVerifier(
        ["Production"],
        (event) => console.warn(JSON.stringify(event)),
      ),
      health: () => ({ ...checkAppleCertificateRuntime(), environment: "Production" }),
    });
  }
  return service;
}
export default async function handler(
  req: IncomingMessage & { body?: unknown },
  res: ServerResponse,
) {
  try {
    let body: Uint8Array | undefined;
    if (req.method !== "GET" && req.method !== "HEAD") {
      if (req.body !== undefined) {
        body = Buffer.isBuffer(req.body) ? req.body : new TextEncoder().encode(
          typeof req.body === "string" ? req.body : JSON.stringify(req.body),
        );
      } else {
        const chunks: Buffer[] = [];
        let count = 0;
        for await (const chunk of req) {
          const bytes = Buffer.from(chunk);
          count += bytes.length;
          if (count > 262144) break;
          chunks.push(bytes);
        }
        if (count > 262144) {
          res.statusCode = 413;
          res.setHeader("Cache-Control", "no-store");
          res.end('{"error":{"code":"payload_too_large"}}');
          return;
        }
        body = Buffer.concat(chunks);
      }
      if (body.byteLength > 262144) {
        res.statusCode = 413;
        res.setHeader("Cache-Control", "no-store");
        res.end('{"error":{"code":"payload_too_large"}}');
        return;
      }
    }
    const headers = new Headers();
    for (const name of ["authorization", "content-type"]) {
      const value = req.headers[name];
      if (typeof value === "string") headers.set(name, value);
    }
    const response = await getService()(
      new Request("https://www.wildgrassx.com/api/apple-verification-production", {
        method: req.method ?? "GET",
        headers,
        ...(body ? { body: body as BodyInit } : {}),
      }),
    );
    res.statusCode = response.status;
    response.headers.forEach((value, name) => res.setHeader(name, value));
    res.end(await response.text());
  } catch {
    res.statusCode = 503;
    res.setHeader("Cache-Control", "no-store");
    res.setHeader("Content-Type", "application/json");
    res.end('{"error":{"code":"server_unavailable"}}');
  }
}
