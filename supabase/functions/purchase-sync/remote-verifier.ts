import type { AppleEnvironment, AppleTransaction } from "./policy.ts";
import type { PurchaseVerifier, VerifiedNotification } from "./handler.ts";

const endpoints = {
  Sandbox: "https://www.wildgrassx.com/api/apple-verification-test",
  Production: "https://www.wildgrassx.com/api/apple-verification-production",
};
const products = [
  "com.simplevoice.reader.pro.monthly",
  "com.simplevoice.reader.pro.annual",
  "com.simplevoice.reader.pro.lifetime",
];
function date(value: unknown) {
  return typeof value === "string" && value.length <= 40 &&
    Number.isFinite(Date.parse(value));
}
function transaction(value: unknown, environment: AppleEnvironment): AppleTransaction {
  if (!value || typeof value !== "object" || Array.isArray(value)) {
    throw new Error("server_unavailable");
  }
  const v = value as Record<string, unknown>;
  const fields = [
    "environment",
    "transaction_id",
    "original_transaction_id",
    "product_id",
    "purchase_at",
    "expires_at",
    "revoked_at",
    "is_upgraded",
    "state_signed_at",
    "grace_expires_at",
    "force_inactive",
  ];
  if (
    Object.keys(v).length !== fields.length ||
    Object.keys(v).some((k) => !fields.includes(k)) ||
    v.environment !== environment ||
    typeof v.transaction_id !== "string" ||
    !/^\d{1,40}$/.test(v.transaction_id) ||
    typeof v.original_transaction_id !== "string" ||
    !/^\d{1,40}$/.test(v.original_transaction_id) ||
    typeof v.product_id !== "string" || !products.includes(v.product_id) ||
    !date(v.purchase_at) || !date(v.state_signed_at) ||
    typeof v.is_upgraded !== "boolean" ||
    typeof v.force_inactive !== "boolean" ||
    !(v.revoked_at === null || date(v.revoked_at)) ||
    !(v.grace_expires_at === null || date(v.grace_expires_at)) ||
    (v.product_id === products[2] ? v.expires_at !== null : !date(v.expires_at))
  ) throw new Error("server_unavailable");
  return v as unknown as AppleTransaction;
}
function notification(value: unknown, environment: AppleEnvironment): VerifiedNotification {
  if (!value || typeof value !== "object" || Array.isArray(value)) {
    throw new Error("server_unavailable");
  }
  const v = value as Record<string, unknown>;
  if (
    Object.keys(v).length !== 4 || typeof v.id !== "string" ||
    !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i
      .test(v.id) ||
    typeof v.type !== "string" || !/^[A-Z_]{1,64}$/.test(v.type) ||
    v.environment !== environment || (v.transaction === null && v.type !== "TEST")
  ) throw new Error("server_unavailable");
  return {
    id: v.id,
    type: v.type,
    environment,
    transaction: v.transaction === null ? null : transaction(v.transaction, environment),
  };
}
async function boundedJSON(response: Response): Promise<unknown> {
  const reader = response.body?.getReader();
  if (!reader) throw new Error("server_unavailable");
  const chunks: Uint8Array[] = [];
  let size = 0;
  try {
    while (true) {
      const part = await reader.read();
      if (part.done) break;
      size += part.value.length;
      if (size > 65536) {
        await reader.cancel();
        throw new Error("server_unavailable");
      }
      chunks.push(part.value);
    }
  } finally {
    reader.releaseLock();
  }
  const bytes = new Uint8Array(size);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.length;
  }
  try {
    return JSON.parse(new TextDecoder().decode(bytes));
  } catch {
    throw new Error("server_unavailable");
  }
}
export function createRemoteAppleVerifier(
  config: { url: string; secret: string; environment?: AppleEnvironment; fetcher?: typeof fetch },
): PurchaseVerifier {
  const environment = config.environment ?? "Sandbox";
  const endpoint = endpoints[environment];
  if (config.url !== endpoint || !/^[a-f0-9]{64}$/.test(config.secret)) {
    throw new Error("server_not_configured");
  }
  const fetcher = config.fetcher ?? fetch;
  async function verify(kind: "transaction" | "notification", proof: string) {
    let response: Response;
    try {
      response = await fetcher(endpoint, {
        method: "POST",
        headers: {
          "content-type": "application/json",
          authorization: `Bearer ${config.secret}`,
        },
        body: JSON.stringify({ kind, signed_payload: proof }),
        redirect: "error",
        signal: AbortSignal.timeout(65000),
      });
    } catch {
      throw new Error("server_unavailable");
    }
    const value = await boundedJSON(response) as {
      verified?: unknown;
      error?: { code?: unknown };
    };
    if (!response.ok) {
      const code = value?.error?.code;
      throw new Error(
        response.status === 400 &&
          ["invalid_signature", "invalid_transaction"].includes(String(code))
          ? String(code)
          : "server_unavailable",
      );
    }
    if (
      !value || typeof value !== "object" || Object.keys(value).length !== 1 ||
      !("verified" in value)
    ) throw new Error("server_unavailable");
    return value.verified;
  }
  return {
    async transaction(jws) {
      return transaction(await verify("transaction", jws), environment);
    },
    async notification(jws) {
      return notification(await verify("notification", jws), environment);
    },
  };
}
