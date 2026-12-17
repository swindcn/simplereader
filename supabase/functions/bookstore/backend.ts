import type { BookstoreBackend, DownloadReservation } from "./handler.ts";

interface Configuration {
  root: string;
  serviceKey: string;
  fetcher?: typeof fetch;
  appleEntitlementsEnabled?: boolean;
  appleEnvironments?: ("Sandbox" | "Production")[];
  now?: () => number;
}
const roots = [
  "https://txjgilxfwoxwplwrtgvj.supabase.co",
  "https://nzksxspznpkquybprqms.supabase.co",
];
const errors = [
  "subscription_required",
  "catalog_book_unavailable",
  "reservation_not_found",
  "reservation_inactive",
  "invalid_device_auth",
  "rate_limited",
];
export function createBookstoreBackend(
  config: Configuration,
): BookstoreBackend {
  if (!roots.includes(config.root) || !config.serviceKey) {
    throw new Error("server_not_configured");
  }
  const fetcher = config.fetcher ?? fetch;
  const now = config.now ?? Date.now;
  async function request(path: string, body?: unknown): Promise<unknown> {
    const response = await fetcher(config.root + path, {
      method: body === undefined ? "GET" : "POST",
      headers: {
        apikey: config.serviceKey,
        authorization: `Bearer ${config.serviceKey}`,
        "content-type": "application/json",
      },
      ...(body === undefined ? {} : { body: JSON.stringify(body) }),
      signal: AbortSignal.timeout(15_000),
      redirect: "error",
    });
    if (!response.ok) {
      const value = await response.json().catch(() => ({}));
      const message = typeof value?.message === "string" ? value.message : "";
      throw new Error(
        errors.find((code) => message === code) ?? "server_unavailable",
      );
    }
    const text = await response.text();
    return text ? JSON.parse(text) : null;
  }
  async function rows(path: string): Promise<Record<string, unknown>[]> {
    const value = await request("/rest/v1/" + path);
    if (
      !Array.isArray(value) ||
      value.some((row) => !row || typeof row !== "object")
    ) throw new Error("server_unavailable");
    return value;
  }
  function rpc(name: string, body: unknown) {
    return request(`/rest/v1/rpc/${name}`, body);
  }
  return {
    async checkRateLimit(deviceID) {
      await rpc("check_catalog_rate_limit", { p_device_id: deviceID });
    },
    async authenticate(deviceID, secret) {
      const hash = await crypto.subtle.digest(
        "SHA-256",
        new TextEncoder().encode(secret),
      );
      const hex = Array.from(
        new Uint8Array(hash),
        (byte) => byte.toString(16).padStart(2, "0"),
      ).join("");
      return (await rows(
        `transfer_devices?select=id&id=eq.${
          encodeURIComponent(deviceID)
        }&secret_hash=eq.${hex}&disabled_at=is.null&limit=1`,
      )).length === 1;
    },
    async isEntitled(deviceID) {
      const grants = await rows(
        `server_grant_entitlements?select=entitlement&device_id=eq.${
          encodeURIComponent(deviceID)
        }&entitlement=eq.lifetime-free&revoked_at=is.null&limit=1`,
      );
      if (grants.some((grant) => grant.entitlement === "lifetime-free")) {
        return true;
      }
      if (!config.appleEntitlementsEnabled) return false;
      const environments = config.appleEnvironments ?? [];
      if (
        !environments.length ||
        environments.some((v) => v !== "Sandbox" && v !== "Production")
      ) throw new Error("server_not_configured");
      const verified = await rpc("apple_device_entitlement", {
        p_device_id: deviceID,
        p_environments: environments,
      }) as { active?: unknown } | null;
      return verified?.active === true;
    },
    async quota(deviceID) {
      return await rpc("catalog_download_quota", { p_device_id: deviceID });
    },
    async reserve(deviceID, bookID, entitled) {
      const value = await rpc("reserve_catalog_download", {
        p_device_id: deviceID,
        p_catalog_book_id: bookID,
        p_is_entitled: entitled,
      }) as Partial<DownloadReservation> | null;
      if (
        !value || typeof value.reservation_id !== "string" ||
        value.catalog_book_id !== bookID ||
        typeof value.edition_version !== "string" ||
        typeof value.byte_size !== "number" ||
        !Number.isSafeInteger(value.byte_size) || value.byte_size <= 0 ||
        typeof value.sha256 !== "string" ||
        !/^[0-9a-f]{64}$/.test(value.sha256) ||
        typeof value.consumes_free_slot !== "boolean" ||
        typeof value.expires_at !== "string"
      ) {
        throw new Error("server_unavailable");
      }
      return {
        reservation_id: value.reservation_id,
        catalog_book_id: bookID,
        edition_version: value.edition_version,
        byte_size: value.byte_size,
        sha256: value.sha256,
        consumes_free_slot: value.consumes_free_slot,
        expires_at: value.expires_at,
      };
    },
    async downloadURL(deviceID, reservationID) {
      const tickets = await rows(
        `catalog_download_reservations?select=storage_path,state,expires_at,catalog_book_id&id=eq.${
          encodeURIComponent(reservationID)
        }&device_id=eq.${encodeURIComponent(deviceID)}&limit=1`,
      );
      if (!tickets.length) throw new Error("reservation_not_found");
      const ticket = tickets[0];
      const remaining = Math.floor(
        (Date.parse(String(ticket.expires_at)) - now()) / 1000,
      );
      if (
        ticket.state !== "active" || !Number.isFinite(remaining) ||
        remaining < 1
      ) throw new Error("reservation_inactive");
      const path = String(ticket.storage_path);
      if (
        !/^books\/[a-zA-Z0-9_-]+\/[a-zA-Z0-9._-]+\/book\.epub$/.test(path) ||
        path.includes("..")
      ) throw new Error("server_unavailable");
      const available = await rows(
        `catalog_items?select=is_available&id=eq.${
          encodeURIComponent(String(ticket.catalog_book_id))
        }&is_available=eq.true&limit=1`,
      );
      if (!available.length || available[0].is_available !== true) {
        throw new Error("catalog_book_unavailable");
      }
      const expires = Math.min(300, remaining);
      const signed = await request(
        `/storage/v1/object/sign/book-catalog/${path}`,
        { expiresIn: expires },
      ) as { signedURL?: unknown } | null;
      if (
        !signed || typeof signed.signedURL !== "string" ||
        !signed.signedURL.startsWith(`/object/sign/book-catalog/${path}?`)
      ) throw new Error("server_unavailable");
      return {
        url: config.root + "/storage/v1" + signed.signedURL,
        expires_in: expires,
      };
    },
    async complete(deviceID, reservationID) {
      await rpc("complete_catalog_download", {
        p_device_id: deviceID,
        p_reservation_id: reservationID,
      });
    },
    async cancel(deviceID, reservationID) {
      await rpc("cancel_catalog_download", {
        p_device_id: deviceID,
        p_reservation_id: reservationID,
      });
    },
  };
}
