import type { AppleEnvironment } from "./policy.ts";
import type { PurchaseBackend } from "./handler.ts";
export function createPurchaseBackend(config: {
  root: string;
  serviceKey: string;
  environments: AppleEnvironment[];
  enabled: boolean;
  fetcher?: typeof fetch;
}): PurchaseBackend {
  if (
    ![
      "https://txjgilxfwoxwplwrtgvj.supabase.co",
      "https://nzksxspznpkquybprqms.supabase.co",
    ].includes(config.root) || !config.serviceKey
  ) throw new Error("server_not_configured");
  const fetcher = config.fetcher ?? fetch;
  async function call(path: string, value?: unknown) {
    const response = await fetcher(config.root + "/rest/v1/" + path, {
      method: value === undefined ? "GET" : "POST",
      headers: {
        apikey: config.serviceKey,
        authorization: `Bearer ${config.serviceKey}`,
        "content-type": "application/json",
      },
      ...(value === undefined ? {} : { body: JSON.stringify(value) }),
      signal: AbortSignal.timeout(15000),
      redirect: "error",
    });
    if (!response.ok) throw new Error("server_unavailable");
    const text = await response.text();
    return text ? JSON.parse(text) : null;
  }
  return {
    async authenticate(device, secret) {
      const digest = await crypto.subtle.digest(
        "SHA-256",
        new TextEncoder().encode(secret),
      );
      const hash = Array.from(
        new Uint8Array(digest),
        (v) => v.toString(16).padStart(2, "0"),
      ).join("");
      const rows = await call(
        `transfer_devices?select=id&id=eq.${
          encodeURIComponent(device)
        }&secret_hash=eq.${hash}&disabled_at=is.null&limit=1`,
      );
      return Array.isArray(rows) && rows.length === 1;
    },
    async record(device, transaction, notification) {
      await call("rpc/record_apple_transaction", {
        p_device_id: device,
        p_transaction: transaction,
        p_notification_id: notification?.id ?? null,
        p_notification_type: notification?.type ?? null,
        p_notification_environment: notification?.environment ?? null,
      });
    },
    async entitlement(device) {
      if (!config.enabled) return { active: false, verification_ready: false };
      return await call("rpc/apple_device_entitlement", {
        p_device_id: device,
        p_environments: config.environments,
      });
    },
  };
}
