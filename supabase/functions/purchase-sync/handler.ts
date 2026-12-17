import type { AppleTransaction } from "./policy.ts";
import type {
  PurchaseVerifier,
  VerifiedNotification,
} from "../../../personal-site/server/apple-verification/contracts.ts";
export type {
  PurchaseVerifier,
  VerifiedNotification,
} from "../../../personal-site/server/apple-verification/contracts.ts";
export interface PurchaseBackend {
  authenticate(deviceID: string, secret: string): Promise<boolean>;
  record(
    deviceID: string | null,
    transaction: AppleTransaction | null,
    notification?: VerifiedNotification,
  ): Promise<void>;
  entitlement(deviceID: string): Promise<unknown>;
}
const uuid =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
function response(status: number, body: unknown) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "content-type": "application/json",
      "cache-control": "no-store",
    },
  });
}
async function body(request: Request): Promise<Record<string, unknown>> {
  if (!request.headers.get("content-type")?.startsWith("application/json")) {
    throw new Error("invalid_request");
  }
  const reader = request.body?.getReader();
  if (!reader) throw new Error("invalid_request");
  const chunks: Uint8Array[] = [];
  let count = 0;
  try {
    while (true) {
      const part = await reader.read();
      if (part.done) break;
      count += part.value.length;
      if (count > 262144) {
        await reader.cancel();
        throw new Error("payload_too_large");
      }
      chunks.push(part.value);
    }
  } finally {
    reader.releaseLock();
  }
  const bytes = new Uint8Array(count);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.length;
  }
  try {
    const parsed = JSON.parse(new TextDecoder().decode(bytes));
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
      throw new Error();
    }
    return parsed;
  } catch {
    throw new Error("invalid_request");
  }
}
export function createPurchaseSyncHandler(
  backend: PurchaseBackend,
  verifier: PurchaseVerifier,
  diagnostic: (
    event: { event: "purchase_sync_rejected"; stage: string; code: string },
  ) => void = () => {},
) {
  return async (request: Request): Promise<Response> => {
    let stage = "route";
    try {
      const path = new URL(request.url).pathname.split("/purchase-sync")[1];
      if (request.method === "POST" && path === "/notifications") {
        stage = "notification_body";
        const value = await body(request);
        if (
          typeof value.signedPayload !== "string" ||
          value.signedPayload.length > 240000
        ) throw new Error("invalid_request");
        stage = "notification_signature";
        const notification = await verifier.notification(value.signedPayload);
        stage = "notification_record";
        await backend.record(null, notification.transaction, notification);
        return response(200, { received: true });
      }
      if (
        !((request.method === "POST" && path === "/transactions") ||
          (request.method === "GET" && path === "/entitlement"))
      ) return response(404, { error: { code: "not_found" } });
      const device = request.headers.get("x-transfer-device-id") ?? "";
      const secret = request.headers.get("x-transfer-device-secret") ?? "";
      if (
        !uuid.test(device) || secret.length < 32 || secret.length > 256 ||
        !await backend.authenticate(device, secret)
      ) return response(401, { error: { code: "invalid_device_auth" } });
      if (request.method === "POST") {
        stage = "transaction_body";
        const value = await body(request);
        const proofs = value.signed_transactions;
        if (
          Object.keys(value).length !== 1 || !Array.isArray(proofs) ||
          proofs.length < 1 || proofs.length > 3 || proofs.some((v) =>
            typeof v !== "string" || v.length > 80000
          )
        ) throw new Error("invalid_request");
        // Verify the whole bounded batch before any state is written.
        const verified: AppleTransaction[] = [];
        stage = "transaction_signature";
        for (const proof of proofs) {
          verified.push(await verifier.transaction(proof));
        }
        stage = "transaction_record";
        for (const transaction of verified) {
          await backend.record(device, transaction);
        }
      }
      stage = "entitlement_read";
      return response(200, await backend.entitlement(device));
    } catch (error) {
      const code = error instanceof Error
        ? error.message
        : "server_unavailable";
      const client = [
        "invalid_request",
        "invalid_signature",
        "invalid_transaction",
      ];
      diagnostic({
        event: "purchase_sync_rejected",
        stage,
        code: client.includes(code) || code === "payload_too_large"
          ? code
          : "server_unavailable",
      });
      return response(
        code === "payload_too_large" ? 413 : client.includes(code) ? 400 : 503,
        {
          error: {
            code: client.includes(code) || code === "payload_too_large"
              ? code
              : "server_unavailable",
          },
        },
      );
    }
  };
}
