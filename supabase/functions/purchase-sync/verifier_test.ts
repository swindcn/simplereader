// deno-lint-ignore-file no-import-prefix
import {
  assertEquals,
  assertRejects,
  assertThrows,
} from "https://deno.land/std@0.224.0/assert/mod.ts";
import {
  VerificationException,
  VerificationStatus,
} from "@apple/app-store-server-library";
import {
  createAppleVerifier,
  isRetryableAppleVerification,
  safeAppleVerificationFailure,
} from "./verifier.ts";
Deno.test("Apple SDK: unsigned or fabricated JWS is rejected", async () => {
  const verifier = createAppleVerifier(["Sandbox"]);
  await assertRejects(
    () =>
      verifier.transaction(
        "eyJhbGciOiJub25lIn0.eyJwcm9kdWN0SWQiOiJjb20uc2ltcGxldm9pY2UucmVhZGVyLnByby5saWZldGltZSJ9.",
      ),
    Error,
    "invalid_signature",
  );
  await assertRejects(
    () => verifier.notification("not-an-apple-jws"),
    Error,
    "invalid_signature",
  );
  assertThrows(() => createAppleVerifier([]));
});
Deno.test("Apple diagnostics never include original error, cause message or signed payload", () => {
  const error = new VerificationException(
    VerificationStatus.VERIFICATION_FAILURE,
    new TypeError("PRIVATE-JWS PRIVATE-DEVICE-SECRET"),
  );
  assertEquals(safeAppleVerificationFailure("transaction_signature", error), {
    event: "apple_verification_rejected",
    stage: "transaction_signature",
    sdk_status: 1,
    cause_kind: "TypeError",
    cause_code: "other",
  });
});
Deno.test("Apple SDK: temporary certificate-status outage remains retryable", () => {
  assertEquals(
    isRetryableAppleVerification(
      new VerificationException(
        VerificationStatus.RETRYABLE_VERIFICATION_FAILURE,
      ),
    ),
    true,
  );
  assertEquals(
    isRetryableAppleVerification(
      new VerificationException(VerificationStatus.INVALID_CERTIFICATE),
    ),
    false,
  );
  assertEquals(isRetryableAppleVerification(new Error("unknown")), false);
});
Deno.test("Apple SDK: unsupported server crypto is a service failure, not a customer signature error", () => {
  const cause = Object.assign(
    new Error("private details must never be returned"),
    { code: "ERR_NOT_IMPLEMENTED" },
  );
  assertEquals(
    isRetryableAppleVerification(
      new VerificationException(VerificationStatus.VERIFICATION_FAILURE, cause),
    ),
    true,
  );
});
