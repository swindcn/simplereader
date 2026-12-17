// deno-lint-ignore-file no-import-prefix require-await
import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import {
  createPurchaseSyncHandler,
  type PurchaseBackend,
  type PurchaseVerifier,
} from "./handler.ts";
const id = "11111111-1111-4111-8111-111111111111";
let writes = 0;
const backend: PurchaseBackend = {
  authenticate: async (_id, secret) => secret === "a".repeat(64),
  record: async () => {
    writes++;
  },
  entitlement: async () => ({ active: false }),
};
const verifier: PurchaseVerifier = {
  transaction: async () => {
    throw new Error("invalid_signature");
  },
  notification: async () => {
    throw new Error("invalid_signature");
  },
};
function request(path: string, body: unknown, authenticated = true) {
  return new Request("https://example.com/purchase-sync/" + path, {
    method: "POST",
    headers: {
      "content-type": "application/json",
      ...(authenticated
        ? {
          "x-transfer-device-id": id,
          "x-transfer-device-secret": "a".repeat(64),
        }
        : {}),
    },
    body: JSON.stringify(body),
  });
}
Deno.test("purchase handler: authentication precedes transaction verification", async () => {
  const response = await createPurchaseSyncHandler(backend, verifier)(
    request("transactions", { signed_transactions: ["fake"] }, false),
  );
  assertEquals(response.status, 401);
});
Deno.test("purchase handler: unsigned proof and notification never write rights", async () => {
  writes = 0;
  const handle = createPurchaseSyncHandler(backend, verifier);
  assertEquals(
    (await handle(request("transactions", { signed_transactions: ["fake"] })))
      .status,
    400,
  );
  assertEquals(
    (await handle(request("notifications", { signedPayload: "fake" }, false)))
      .status,
    400,
  );
  assertEquals(writes, 0);
});
Deno.test("purchase handler: reject client bools and oversized batches", async () => {
  const handle = createPurchaseSyncHandler(backend, verifier);
  for (
    const body of [{ isEntitled: true }, { signed_transactions: [] }, {
      signed_transactions: ["a", "b", "c", "d"],
    }]
  ) {
    assertEquals((await handle(request("transactions", body))).status, 400);
  }
});
Deno.test("purchase handler: diagnostics distinguish request shape from signature failure without secrets", async () => {
  const events: unknown[] = [];
  const handle = createPurchaseSyncHandler(
    backend,
    verifier,
    (event) => events.push(event),
  );
  await handle(
    request("transactions", { signed_transactions: ["PRIVATE-JWS"] }),
  );
  await handle(request("notifications", { receipt: "PRIVATE-RECEIPT" }, false));
  assertEquals(events, [
    {
      event: "purchase_sync_rejected",
      stage: "transaction_signature",
      code: "invalid_signature",
    },
    {
      event: "purchase_sync_rejected",
      stage: "notification_body",
      code: "invalid_request",
    },
  ]);
});
