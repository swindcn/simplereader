// deno-lint-ignore-file no-import-prefix
import {
  assertEquals,
  assertThrows,
} from "https://deno.land/std@0.224.0/assert/mod.ts";
import { normalizeTransaction } from "./policy.ts";

const base = {
  bundleId: "com.simplevoice.reader",
  environment: "Sandbox",
  productId: "com.simplevoice.reader.pro.annual",
  type: "Auto-Renewable Subscription",
  transactionId: "123456",
  originalTransactionId: "123450",
  purchaseDate: 1796810000000,
  signedDate: 1796810001000,
  expiresDate: 1828346000000,
};
Deno.test("purchase policy: accepts only verified supported product metadata", () => {
  const value = normalizeTransaction(base, ["Sandbox"]);
  assertEquals(value.product_id, base.productId);
  assertEquals(value.transaction_id, "123456");
  assertEquals(value.revoked_at, null);
});
Deno.test("purchase policy: rejects wrong bundle, environment, product, type and invalid dates", () => {
  for (
    const patch of [
      { bundleId: "other.app" },
      { environment: "Production" },
      { productId: "unknown" },
      { type: "Consumable" },
      { signedDate: NaN },
      { transactionId: "1&x=1" },
      { expiresDate: undefined },
      { expiresDate: 1000 },
    ]
  ) {
    assertThrows(() =>
      normalizeTransaction({ ...base, ...patch }, ["Sandbox"])
    );
  }
});
Deno.test("purchase policy: lifetime requires non-consumable and no fabricated expiry", () => {
  const value = normalizeTransaction({
    ...base,
    productId: "com.simplevoice.reader.pro.lifetime",
    type: "Non-Consumable",
    expiresDate: undefined,
  }, ["Sandbox"]);
  assertEquals(value.expires_at, null);
});
Deno.test("purchase policy: preserves revocation and outer notification ordering", () => {
  const value = normalizeTransaction(
    { ...base, revocationDate: 1796810002000 },
    ["Sandbox"],
    1796810003000,
  );
  assertEquals(value.revoked_at, "2026-12-09T09:53:22.000Z");
  assertEquals(value.state_signed_at, "2026-12-09T09:53:23.000Z");
});
