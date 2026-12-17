// deno-lint-ignore-file no-import-prefix require-await
import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { createPurchaseBackend } from "./backend.ts";
Deno.test("purchase backend: activation gate fails closed and never returns cached paid rights", async () => {
  let calls = 0;
  const backend = createPurchaseBackend({
    root: "https://txjgilxfwoxwplwrtgvj.supabase.co",
    serviceKey: "secret",
    enabled: false,
    environments: ["Sandbox"],
    fetcher: async () => {
      calls++;
      return new Response('{"active":true}');
    },
  });
  assertEquals(await backend.entitlement("device"), {
    active: false,
    verification_ready: false,
  });
  assertEquals(calls, 0);
});
Deno.test("purchase backend: only signature-normalized metadata is stored, never raw proof", async () => {
  let body: unknown;
  const backend = createPurchaseBackend({
    root: "https://txjgilxfwoxwplwrtgvj.supabase.co",
    serviceKey: "secret",
    enabled: true,
    environments: ["Sandbox"],
    fetcher: async (_url, init) => {
      body = JSON.parse(String(init?.body));
      return new Response(null, { status: 204 });
    },
  });
  await backend.record(null, null, {
    id: "11111111-1111-4111-8111-111111111111",
    type: "TEST",
    environment: "Sandbox",
    transaction: null,
  });
  assertEquals(body, {
    p_device_id: null,
    p_transaction: null,
    p_notification_id: "11111111-1111-4111-8111-111111111111",
    p_notification_type: "TEST",
    p_notification_environment: "Sandbox",
  });
});
