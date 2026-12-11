import { Buffer } from "node:buffer";
import {
  Environment,
  SignedDataVerifier,
  VerificationException,
  VerificationStatus,
} from "@apple/app-store-server-library";
import roots from "./apple-roots.json" with { type: "json" };
import { type AppleEnvironment, normalizeTransaction } from "./policy.ts";
import type { PurchaseVerifier, VerifiedNotification } from "./contracts.ts";

export function safeAppleVerificationFailure(stage: string, error: unknown) {
  const cause = error instanceof VerificationException ? error.cause : error;
  const code = cause && typeof cause === "object" && "code" in cause
    ? cause.code
    : null;
  return {
    event: "apple_verification_rejected" as const,
    stage,
    sdk_status: error instanceof VerificationException &&
        Number.isInteger(error.status) && error.status >= 0 && error.status <= 7
      ? error.status
      : null,
    cause_kind: cause instanceof Error &&
        [
          "Error",
          "TypeError",
          "RangeError",
          "NotSupportedError",
          "NotImplemented",
        ].includes(cause.name)
      ? cause.name
      : "unknown",
    cause_code: typeof code === "string" &&
        ["ERR_NOT_IMPLEMENTED", "ENOTFOUND", "ECONNRESET", "ETIMEDOUT"]
          .includes(code)
      ? code
      : "other",
  };
}

export function isRetryableAppleVerification(error: unknown): boolean {
  if (!(error instanceof VerificationException)) return false;
  const cause = error.cause;
  return error.status === VerificationStatus.RETRYABLE_VERIFICATION_FAILURE ||
    (cause != null && typeof cause === "object" && "code" in cause &&
      cause.code === "ERR_NOT_IMPLEMENTED");
}

export function createAppleVerifier(
  allowed: AppleEnvironment[],
  diagnostic: (event: ReturnType<typeof safeAppleVerificationFailure>) => void =
    () => {},
): PurchaseVerifier {
  if (
    !allowed.length ||
    allowed.some((v) => v !== "Sandbox" && v !== "Production")
  ) throw new Error("server_not_configured");
  const verifiers = allowed.map((environment) => ({
    environment,
    verifier: new SignedDataVerifier(
      roots.map((root) => Buffer.from(root.der, "base64")),
      true,
      environment === "Production"
        ? Environment.PRODUCTION
        : Environment.SANDBOX,
      "com.simplevoice.reader",
      6793768789,
    ),
  }));
  return {
    async transaction(jws) {
      let retryable = false;
      let stage = "transaction_signature";
      for (const { verifier } of verifiers) {
        try {
          const decoded = await verifier.verifyAndDecodeTransaction(jws);
          stage = "transaction_policy";
          return normalizeTransaction(
            decoded as unknown as Record<string, unknown>,
            allowed,
          );
        } catch (error) {
          diagnostic(safeAppleVerificationFailure(stage, error));
          retryable ||= isRetryableAppleVerification(error);
          /* No unverified claims or verifier diagnostics leave this boundary. */
        }
      }
      throw new Error(retryable ? "server_unavailable" : "invalid_signature");
    },
    async notification(jws): Promise<VerifiedNotification> {
      let retryable = false;
      let stage = "notification_signature";
      for (const { verifier, environment } of verifiers) {
        try {
          const decoded = await verifier.verifyAndDecodeNotification(jws);
          stage = "notification_policy";
          if (
            !decoded.notificationUUID ||
            !/^[0-9a-f-]{36}$/i.test(decoded.notificationUUID) ||
            !decoded.notificationType || !decoded.signedDate
          ) throw new Error();
          const type = String(decoded.notificationType);
          const signed = decoded.data?.signedTransactionInfo;
          if (!signed) {
            if (type !== "TEST") throw new Error();
            return {
              id: decoded.notificationUUID,
              type,
              environment,
              transaction: null,
            };
          }
          stage = "notification_transaction_signature";
          const inner = await verifier.verifyAndDecodeTransaction(signed);
          stage = "notification_transaction_policy";
          const transaction = normalizeTransaction(
            inner as unknown as Record<string, unknown>,
            allowed,
            decoded.signedDate,
          );
          if (transaction.environment !== environment) throw new Error();
          if (decoded.data?.signedRenewalInfo) {
            stage = "notification_renewal_signature";
            const renewal = await verifier.verifyAndDecodeRenewalInfo(
              decoded.data.signedRenewalInfo,
            );
            if (
              renewal.originalTransactionId !==
                transaction.original_transaction_id ||
              renewal.environment !== environment
            ) throw new Error();
            if (
              typeof renewal.gracePeriodExpiresDate === "number" &&
              Number.isSafeInteger(renewal.gracePeriodExpiresDate)
            ) {
              transaction.grace_expires_at = new Date(
                renewal.gracePeriodExpiresDate,
              ).toISOString();
            }
          }
          if (["REFUND", "REVOKE"].includes(type)) {
            transaction.revoked_at ??= new Date(decoded.signedDate)
              .toISOString();
          }
          if (["EXPIRED", "GRACE_PERIOD_EXPIRED"].includes(type)) {
            transaction.force_inactive = true;
          }
          return {
            id: decoded.notificationUUID,
            type,
            environment,
            transaction,
          };
        } catch (error) {
          diagnostic(safeAppleVerificationFailure(stage, error));
          retryable ||= isRetryableAppleVerification(error);
          /* Reject outer/nested signatures as one unit. */
        }
      }
      throw new Error(retryable ? "server_unavailable" : "invalid_signature");
    },
  };
}
