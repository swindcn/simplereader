export type AppleEnvironment = "Sandbox" | "Production";
export interface AppleTransaction {
  environment: AppleEnvironment;
  transaction_id: string;
  original_transaction_id: string;
  product_id: string;
  purchase_at: string;
  expires_at: string | null;
  revoked_at: string | null;
  is_upgraded: boolean;
  state_signed_at: string;
  grace_expires_at: string | null;
  force_inactive: boolean;
}
const products: Record<string, string> = {
  "com.simplevoice.reader.pro.monthly": "Auto-Renewable Subscription",
  "com.simplevoice.reader.pro.annual": "Auto-Renewable Subscription",
  "com.simplevoice.reader.pro.lifetime": "Non-Consumable",
};
function timestamp(value: unknown): number {
  if (
    typeof value !== "number" || !Number.isSafeInteger(value) || value <= 0 ||
    value > 8640000000000000
  ) {
    throw new Error("invalid_transaction");
  }
  return value;
}
export function normalizeTransaction(
  value: Record<string, unknown>,
  allowed: AppleEnvironment[],
  notificationSignedAt?: number,
): AppleTransaction {
  const environment = value.environment as AppleEnvironment;
  const product = String(value.productId ?? "");
  if (
    value.bundleId !== "com.simplevoice.reader" ||
    !allowed.includes(environment) ||
    !products[product] || products[product] !== value.type ||
    !/^[0-9]{1,40}$/.test(String(value.transactionId ?? "")) ||
    !/^[0-9]{1,40}$/.test(String(value.originalTransactionId ?? ""))
  ) throw new Error("invalid_transaction");
  const purchase = timestamp(value.purchaseDate);
  const signed = timestamp(value.signedDate);
  const lifetime = products[product] === "Non-Consumable";
  const expires = lifetime ? null : timestamp(value.expiresDate);
  if (expires !== null && expires <= purchase) {
    throw new Error("invalid_transaction");
  }
  return {
    environment,
    product_id: product,
    transaction_id: String(value.transactionId),
    original_transaction_id: String(value.originalTransactionId),
    purchase_at: new Date(purchase).toISOString(),
    expires_at: expires === null ? null : new Date(expires).toISOString(),
    revoked_at: value.revocationDate == null
      ? null
      : new Date(timestamp(value.revocationDate)).toISOString(),
    is_upgraded: value.isUpgraded === true,
    state_signed_at: new Date(
      Math.max(
        signed,
        notificationSignedAt === undefined
          ? signed
          : timestamp(notificationSignedAt),
      ),
    ).toISOString(),
    grace_expires_at: null,
    force_inactive: false,
  };
}
