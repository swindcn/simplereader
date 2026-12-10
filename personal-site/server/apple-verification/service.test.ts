import { test } from "node:test";
import assert from "node:assert/strict";
import { createAppleVerificationService } from "./service.ts";
import type { AppleTransaction } from "./policy.ts";
import { checkAppleCertificateRuntime } from "./runtime.ts";
import { createAppleVerifier } from "./verifier.ts";
const secret = "a".repeat(64);
const transaction: AppleTransaction = {
  environment: "Sandbox",
  transaction_id: "123",
  original_transaction_id: "123",
  product_id: "com.simplevoice.reader.pro.lifetime",
  purchase_at: "2026-01-01T00:00:00Z",
  expires_at: null,
  revoked_at: null,
  is_upgraded: false,
  state_signed_at: "2026-01-01T00:00:01Z",
  grace_expires_at: null,
  force_inactive: false,
};
let calls = 0;
const verifier = {
  async transaction(_jws: string) {
    calls++;
    return transaction;
  },
  async notification(_jws: string) {
    calls++;
    return {
      id: "11111111-1111-4111-8111-111111111111",
      type: "TEST",
      environment: "Sandbox",
      transaction: null,
    };
  },
};
function request(body: unknown, authorized = true) {
  return new Request("https://example.com/api/apple-verification-test", {
    method: "POST",
    headers: {
      "content-type": "application/json",
      ...(authorized ? { authorization: `Bearer ${secret}` } : {}),
    },
    body: JSON.stringify(body),
  });
}
test("Node relay authenticates before verifying and never accepts client entitlement flags", async () => {
  calls = 0;
  const handle = createAppleVerificationService({ secret, verifier });
  assert.equal(
    (await handle(
      request({ kind: "transaction", signed_payload: "private-proof" }, false),
    )).status,
    401,
  );
  assert.equal(
    (await handle(
      request({
        kind: "transaction",
        signed_payload: "private-proof",
        isEntitled: true,
      }),
    )).status,
    400,
  );
  assert.equal(calls, 0);
});
test("Node relay returns only verified normalized data", async () => {
  const handle = createAppleVerificationService({ secret, verifier });
  const response = await handle(
    request({ kind: "transaction", signed_payload: "private-proof" }),
  );
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { verified: transaction });
  assert.equal(response.headers.get("cache-control"), "no-store");
});
test("Node relay requires configuration, bounds input and sanitizes errors", async () => {
  assert.equal(
    (await createAppleVerificationService({ secret: "", verifier })(
      request({ kind: "transaction", signed_payload: "proof" }),
    )).status,
    503,
  );
  assert.equal(
    (await createAppleVerificationService({ secret, verifier })(
      request({ kind: "transaction", signed_payload: "x".repeat(80001) }),
    )).status,
    413,
  );
  const broken = {
    ...verifier,
    async transaction() {
      throw new Error("private-proof-and-secret");
    },
  };
  const result = await createAppleVerificationService({
    secret,
    verifier: broken,
  })(request({ kind: "transaction", signed_payload: "private-proof" }));
  assert.equal(result.status, 503);
  assert.equal((await result.text()).includes("private"), false);
});

test("Node supports required Apple certificate operations and rejects forged JWS", async () => {
  assert.equal(checkAppleCertificateRuntime().certificate_runtime, true);
  const apple = createAppleVerifier(["Sandbox"]);
  await assert.rejects(
    () => apple.transaction("forged.proof.value"),
    /invalid_signature/,
  );
  await assert.rejects(
    () => apple.notification("forged.proof.value"),
    /invalid_signature/,
  );
});
