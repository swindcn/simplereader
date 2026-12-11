// deno-lint-ignore-file no-import-prefix require-await
import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { type BookstoreBackend, createBookstoreHandler } from "./handler.ts";
const device = "11111111-1111-4111-8111-111111111111";
const reservation = "22222222-2222-4222-8222-222222222222";
function setup(
  options: { entitled?: boolean; quotaError?: string; limitError?: boolean } =
    {},
) {
  const calls: string[] = [];
  const backend: BookstoreBackend & {
    checkRateLimit(deviceID: string): Promise<void>;
  } = {
    checkRateLimit: async () => {
      if (options.limitError) throw new Error("rate_limited");
    },
    authenticate: async (_id, secret) => secret === "s".repeat(32),
    isEntitled: async () => options.entitled ?? false,
    quota: async () => ({
      free_limit: 5,
      granted_count: 5,
    }),
    reserve: async (_id, book, entitled) => {
      calls.push(`reserve:${book}:${entitled}`);
      if (options.quotaError) throw new Error(options.quotaError);
      return {
        reservation_id: reservation,
        catalog_book_id: book,
        edition_version: "f1",
        byte_size: 100,
        sha256: "a".repeat(64),
        expires_at: "2026-12-10T00:00:00Z",
        consumes_free_slot: !entitled,
      };
    },
    downloadURL: async () => {
      calls.push("sign");
      return { url: "https://storage.example/signed", expires_in: 300 };
    },
    complete: async () => {
      calls.push("complete");
    },
    cancel: async () => {
      calls.push("cancel");
    },
  };
  return { handler: createBookstoreHandler(backend), calls };
}
Deno.test("bookstore: excessive authenticated requests are rejected before signing or granting", async () => {
  const { handler, calls } = setup({ limitError: true });
  const response = await handler(
    request("downloads", { catalog_book_id: "se-1" }),
  );
  assertEquals(response.status, 429);
  assertEquals(calls, []);
});
function request(
  path: string,
  body?: unknown,
  authenticated = true,
  method = "POST",
) {
  return new Request(`https://local/bookstore/${path}`, {
    method,
    headers: {
      ...(authenticated
        ? {
          "x-transfer-device-id": device,
          "x-transfer-device-secret": "s".repeat(32),
        }
        : {}),
      "content-type": "application/json",
    },
    ...(body === undefined ? {} : { body: JSON.stringify(body) }),
  });
}
Deno.test("bookstore: unauthenticated device cannot reserve or read quota", async () => {
  const { handler, calls } = setup();
  assertEquals(
    (await handler(request("downloads", { catalog_book_id: "se-1" }, false)))
      .status,
    401,
  );
  assertEquals(
    (await handler(request("quota", undefined, false, "GET"))).status,
    401,
  );
  assertEquals(calls, []);
});
Deno.test("bookstore: client subscription flags rejected before reserving", async () => {
  const { handler, calls } = setup();
  assertEquals(
    (await handler(
      request("downloads", { catalog_book_id: "se-1", is_entitled: true }),
    )).status,
    400,
  );
  assertEquals(calls, []);
});
Deno.test("bookstore: verified entitlement only is passed to atomic reservation", async () => {
  const { handler, calls } = setup({ entitled: true });
  const response = await handler(
    request("downloads", { catalog_book_id: "se-1" }),
  );
  assertEquals(response.status, 200);
  assertEquals(calls, ["reserve:se-1:true", "sign"]);
});
Deno.test("bookstore: sixth download returns payment required without signed URL", async () => {
  const { handler, calls } = setup({ quotaError: "subscription_required" });
  const response = await handler(
    request("downloads", { catalog_book_id: "se-6" }),
  );
  assertEquals(response.status, 402);
  assertEquals((await response.json()).error.code, "subscription_required");
  assertEquals(calls.includes("sign"), false);
});
Deno.test("bookstore: cancel and complete are device-bound and do not require paid verification", async () => {
  const { handler, calls } = setup();
  assertEquals(
    (await handler(request(`downloads/${reservation}/complete`, {}))).status,
    200,
  );
  assertEquals(
    (await handler(
      request(`downloads/${reservation}`, undefined, true, "DELETE"),
    )).status,
    200,
  );
  assertEquals(calls, ["complete", "cancel"]);
});
Deno.test("bookstore: invalid IDs and malformed or oversized bodies are rejected", async () => {
  const { handler, calls } = setup();
  assertEquals(
    (await handler(request("downloads", { catalog_book_id: "../private" })))
      .status,
    400,
  );
  assertEquals(
    (await handler(
      request("downloads", {
        catalog_book_id: "se-1",
        transaction_id: "not-a-transaction",
      }),
    )).status,
    400,
  );
  assertEquals(
    (await handler(
      request("downloads", { catalog_book_id: "a".repeat(20000) }),
    )).status,
    413,
  );
  assertEquals(calls, []);
});
Deno.test("bookstore: responses never expose credentials or shared-cache private quotas", async () => {
  const response = await setup().handler(
    request("quota", undefined, true, "GET"),
  );
  assertEquals(response.status, 200);
  assertEquals(response.headers.get("cache-control"), "no-store");
  assertEquals(response.headers.get("access-control-allow-origin"), null);
  assertEquals(await response.json(), {
    free_limit: 5,
    granted_count: 5,
  });
});
