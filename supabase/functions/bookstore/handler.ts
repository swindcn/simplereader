export interface DownloadReservation {
  reservation_id: string;
  catalog_book_id: string;
  edition_version: string;
  byte_size: number;
  sha256: string;
  consumes_free_slot: boolean;
  expires_at: string;
}
export interface BookstoreBackend {
  authenticate(deviceID: string, secret: string): Promise<boolean>;
  isEntitled(deviceID: string, transactionID?: string): Promise<boolean>;
  quota(deviceID: string): Promise<unknown>;
  reserve(
    deviceID: string,
    bookID: string,
    entitled: boolean,
  ): Promise<DownloadReservation>;
  downloadURL(
    deviceID: string,
    reservationID: string,
  ): Promise<{ url: string; expires_in: number }>;
  complete(deviceID: string, reservationID: string): Promise<void>;
  cancel(deviceID: string, reservationID: string): Promise<void>;
}
const uuid =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "content-type": "application/json; charset=utf-8",
      "cache-control": "no-store",
      "x-content-type-options": "nosniff",
    },
  });
}
function failure(code: string, status: number) {
  return json({ error: { code } }, status);
}
async function readBody(request: Request): Promise<Record<string, unknown>> {
  const reader = request.body?.getReader();
  if (!reader) return {};
  const chunks: Uint8Array[] = [];
  let size = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      size += value.length;
      if (size > 16_384) {
        await reader.cancel();
        throw new Error("payload_too_large");
      }
      chunks.push(value);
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
  let value: unknown;
  try {
    value = size ? JSON.parse(new TextDecoder().decode(bytes)) : {};
  } catch {
    throw new Error("invalid_request");
  }
  if (!value || typeof value !== "object" || Array.isArray(value)) {
    throw new Error("invalid_request");
  }
  return value as Record<string, unknown>;
}

export function createBookstoreHandler(backend: BookstoreBackend) {
  return async (request: Request): Promise<Response> => {
    try {
      const deviceID = request.headers.get("x-transfer-device-id") ?? "";
      const secret = request.headers.get("x-transfer-device-secret") ?? "";
      if (
        !uuid.test(deviceID) || secret.length < 24 || secret.length > 256 ||
        !await backend.authenticate(deviceID.toLowerCase(), secret)
      ) return failure("invalid_device_auth", 401);
      const device = deviceID.toLowerCase();
      const path = new URL(request.url).pathname.replace(/^\/functions\/v1/, "")
        .replace(/\/$/, "");
      if (request.method === "GET" && path === "/bookstore/quota") {
        return json(await backend.quota(device));
      }
      if (request.method === "POST" && path === "/bookstore/downloads") {
        const body = await readBody(request);
        if (
          Object.keys(body).some((key) =>
            !["catalog_book_id", "transaction_id"].includes(key)
          ) ||
          typeof body.catalog_book_id !== "string" ||
          !/^se-[a-zA-Z0-9_-]{1,80}$/.test(body.catalog_book_id) ||
          (body.transaction_id !== undefined &&
            (typeof body.transaction_id !== "string" ||
              !/^[0-9]{1,64}$/.test(body.transaction_id)))
        ) {
          return failure("invalid_request", 400);
        }
        const entitled = await backend.isEntitled(
          device,
          body.transaction_id as string | undefined,
        );
        const reservation = await backend.reserve(
          device,
          body.catalog_book_id,
          entitled,
        );
        const download = await backend.downloadURL(
          device,
          reservation.reservation_id,
        );
        return json({ ...reservation, download });
      }
      const match = /^\/bookstore\/downloads\/([^/]+)(?:\/(complete|url))?$/
        .exec(path);
      if (match && uuid.test(match[1])) {
        if (request.method === "POST" && match[2] === "complete") {
          const body = await readBody(request);
          if (Object.keys(body).length) return failure("invalid_request", 400);
          await backend.complete(device, match[1]);
          return json({ completed: true });
        }
        if (request.method === "POST" && match[2] === "url") {
          return json(await backend.downloadURL(device, match[1]));
        }
        if (request.method === "DELETE" && !match[2]) {
          await backend.cancel(device, match[1]);
          return json({ cancelled: true });
        }
      }
      return failure("not_found", 404);
    } catch (error) {
      const code = error instanceof Error
        ? error.message
        : "server_unavailable";
      const status: Record<string, number> = {
        subscription_required: 402,
        catalog_book_unavailable: 404,
        reservation_not_found: 404,
        reservation_inactive: 409,
        invalid_request: 400,
        invalid_device_auth: 401,
        payload_too_large: 413,
        purchase_verification_unavailable: 503,
        invalid_purchase: 403,
      };
      return failure(
        code in status ? code : "server_unavailable",
        status[code] ?? 503,
      );
    }
  };
}
