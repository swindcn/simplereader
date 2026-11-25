import { RESTBackend } from "./backend.ts";
import { productionHandler } from "./index.ts";

function assert(value: unknown) {
  if (!value) throw new Error("assertion failed");
}
Deno.test("missing server configuration fails closed", async () => {
  const response = await productionHandler(() => undefined)(
    new Request("https://local/analytics/events"),
  );
  assert(response.status === 503);
  assert((await response.json()).error.code === "server_not_configured");
});
Deno.test("Auth verifies the exact user bearer rather than using service identity", async () => {
  let authorization = "";
  const backend = new RESTBackend(
    "https://example.supabase.co",
    "server-only-key",
    (_input, init) => {
      authorization = new Headers(init?.headers).get("authorization") ?? "";
      return Promise.resolve(
        new Response(
          JSON.stringify({
            id: "11111111-1111-4111-8111-111111111111",
            user_metadata: { admin: true },
          }),
        ),
      );
    },
  );
  const user = await backend.verifyUser("untrusted-jwt");
  assert(authorization === "Bearer untrusted-jwt" && user?.aal === "aal1");
});
Deno.test("unverified bearer cannot use a forged MFA claim", async () => {
  const backend = new RESTBackend(
    "https://example.supabase.co",
    "server-only-key",
    () => Promise.resolve(new Response("{}", { status: 401 })),
  );
  assert(
    await backend.verifyUser(`header.${btoa('{"aal":"aal2"}')}.signature`) ===
      null,
  );
});
Deno.test("database RPC uses server credentials and structured query parameters", async () => {
  const backend = new RESTBackend(
    "https://example.supabase.co",
    "server-only-key",
    (input, init) => {
      assert(String(input).endsWith("/rest/v1/rpc/analytics_summary"));
      assert(new Headers(init?.headers).get("apikey") === "server-only-key");
      assert(JSON.parse(String(init?.body)).p_os_version === "26");
      return Promise.resolve(new Response('{"overview":{}}'));
    },
  );
  await backend.summary({
    from: "2026-11-01",
    to: "2026-11-25",
    appVersion: "1.1.0",
    osVersion: "26",
  });
});
