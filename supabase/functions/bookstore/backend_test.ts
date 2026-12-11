// deno-lint-ignore-file no-import-prefix require-await
import {
  assertEquals,
  assertRejects,
} from "https://deno.land/std@0.224.0/assert/mod.ts";
import { createBookstoreBackend } from "./backend.ts";
const root = "https://txjgilxfwoxwplwrtgvj.supabase.co";
const id = "11111111-1111-4111-8111-111111111111";
const reservationID = "22222222-2222-4222-8222-222222222222";
function setup(responses: unknown[]) {
  const urls: string[] = [];
  const bodies: unknown[] = [];
  const backend = createBookstoreBackend({
    root,
    serviceKey: "test-secret",
    fetcher: async (url, init) => {
      urls.push(String(url));
      bodies.push(init?.body ? JSON.parse(String(init.body)) : null);
      return new Response(JSON.stringify(responses.shift()), { status: 200 });
    },
  });
  return { backend, urls, bodies };
}
Deno.test("bookstore backend: device secret is hashed and disabled devices excluded", async () => {
  const { backend, urls } = setup([[{ id }]]);
  assertEquals(await backend.authenticate(id, "secret-value-not-in-url"), true);
  assertEquals(urls[0].includes("secret-value-not-in-url"), false);
  assertEquals(urls[0].includes("disabled_at=is.null"), true);
});
Deno.test("bookstore backend: welfare remains independent of Apple readiness", async () => {
  const { backend } = setup([[{ entitlement: "lifetime-free" }], []]);
  assertEquals(await backend.isEntitled(id), true);
  assertEquals(await backend.isEntitled(id), false);
});
Deno.test("bookstore backend: Apple access uses private verified ledger, not client transaction id", async () => {
  const bodies: unknown[] = [];
  const backend = createBookstoreBackend({
    root,
    serviceKey: "test-secret",
    appleEntitlementsEnabled: true,
    appleEnvironments: ["Sandbox"],
    fetcher: async (url, init) => {
      bodies.push(init?.body ? JSON.parse(String(init.body)) : null);
      return new Response(
        JSON.stringify(
          String(url).includes("apple_device_entitlement")
            ? { active: true }
            : [],
        ),
      );
    },
  });
  assertEquals(await backend.isEntitled(id), true);
  assertEquals(bodies[1], { p_device_id: id, p_environments: ["Sandbox"] });
});
Deno.test("bookstore backend: reserve forwards trusted entitlement and strips internal path", async () => {
  const { backend, bodies } = setup([{
    reservation_id: reservationID,
    catalog_book_id: "se-1",
    edition_version: "f1",
    storage_path: "books/se-1/f1/book.epub",
    byte_size: 100,
    sha256: "a".repeat(64),
    consumes_free_slot: false,
    expires_at: "2026-12-10T00:00:00Z",
  }]);
  const result = await backend.reserve(id, "se-1", true);
  assertEquals(bodies[0], {
    p_device_id: id,
    p_catalog_book_id: "se-1",
    p_is_entitled: true,
  });
  assertEquals("storage_path" in result, false);
});
Deno.test("bookstore backend: expired ticket never gets a signed resource URL", async () => {
  const { backend, urls } = setup([[{
    storage_path: "books/se-1/f1/book.epub",
    state: "active",
    expires_at: "2000-01-01T00:00:00Z",
    catalog_book_id: "se-1",
  }]]);
  await assertRejects(
    () => backend.downloadURL(id, reservationID),
    Error,
    "reservation_inactive",
  );
  assertEquals(urls.length, 1);
});
Deno.test("bookstore backend: active device-bound ticket signs only private catalog asset", async () => {
  const { backend, urls } = setup([
    [{
      storage_path: "books/se-1/f1/book.epub",
      state: "active",
      expires_at: "2099-01-01T00:00:00Z",
      catalog_book_id: "se-1",
    }],
    [{ is_available: true }],
    {
      signedURL: "/object/sign/book-catalog/books/se-1/f1/book.epub?token=fake",
    },
  ]);
  const result = await backend.downloadURL(id, reservationID);
  assertEquals(result.expires_in, 300);
  assertEquals(
    result.url,
    root +
      "/storage/v1/object/sign/book-catalog/books/se-1/f1/book.epub?token=fake",
  );
  assertEquals(urls[0].includes(`device_id=eq.${id}`), true);
});
Deno.test("bookstore backend: unknown project and missing server credentials fail closed", () => {
  for (
    const config of [{ root: "https://evil.example", serviceKey: "secret" }, {
      root,
      serviceKey: "",
    }]
  ) {
    let rejected = false;
    try {
      createBookstoreBackend(config);
    } catch {
      rejected = true;
    }
    assertEquals(rejected, true);
  }
});
