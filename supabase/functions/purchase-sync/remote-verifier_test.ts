// deno-lint-ignore-file no-import-prefix require-await
import {
  assertEquals,
  assertRejects,
  assertThrows,
} from "https://deno.land/std@0.224.0/assert/mod.ts";
import { createRemoteAppleVerifier } from "./remote-verifier.ts";
import type { AppleTransaction } from "./policy.ts";
const url = "https://www.wildgrassx.com/api/apple-verification-test";
const secret = "a".repeat(64);
const productionURL = "https://www.wildgrassx.com/api/apple-verification-production";
Deno.test("production relay pins endpoint and rejects sandbox replies", async () => {
  assertThrows(() => createRemoteAppleVerifier({ url, secret, environment: "Production" }));
  assertThrows(() => createRemoteAppleVerifier({ url: productionURL, secret }));
  const verifier = createRemoteAppleVerifier({
    url: productionURL, secret, environment: "Production",
    fetcher: async () => new Response(JSON.stringify({ verified: transaction })),
  });
  await assertRejects(() => verifier.transaction("proof"));
});
Deno.test("production relay accepts normalized production transactions and TEST notifications", async () => {
  const verifier = createRemoteAppleVerifier({
    url: productionURL, secret, environment: "Production",
    fetcher: async (_url, init) => {
      const kind = JSON.parse(String(init?.body)).kind;
      return new Response(JSON.stringify({ verified: kind === "transaction"
        ? { ...transaction, environment: "Production" }
        : { id: "11111111-1111-4111-8111-111111111111", type: "TEST", environment: "Production", transaction: null } }));
    },
  });
  assertEquals((await verifier.transaction("proof")).environment, "Production");
  assertEquals((await verifier.notification("proof")).environment, "Production");
});
const transaction: AppleTransaction = {
  environment: "Sandbox",
  transaction_id: "123",
  original_transaction_id: "123",
  product_id: "com.simplevoice.reader.pro.lifetime",
  purchase_at: "2026-01-01T00:00:00.000Z",
  expires_at: null,
  revoked_at: null,
  is_upgraded: false,
  state_signed_at: "2026-01-01T00:00:01.000Z",
  grace_expires_at: null,
  force_inactive: false,
};
Deno.test("remote verifier: only fixed HTTPS test endpoint and configured secret allowed", () => {
  for (
    const target of [
      "http://www.wildgrassx.com/api/apple-verification-test",
      "https://evil.example/verify",
      url + "?redirect=1",
    ]
  ) assertThrows(() => createRemoteAppleVerifier({ url: target, secret }));
  assertThrows(() => createRemoteAppleVerifier({ url, secret: "" }));
});
Deno.test("remote verifier: forwards proof with server credential and rejects production results", async () => {
  let body: unknown;
  let auth: string | null = null;
  const verifier = createRemoteAppleVerifier({
    url,
    secret,
    fetcher: async (_url, init) => {
      body = JSON.parse(String(init?.body));
      auth = new Headers(init?.headers).get("authorization");
      return new Response(JSON.stringify({ verified: transaction }));
    },
  });
  assertEquals(await verifier.transaction("private-proof"), transaction);
  assertEquals(body, { kind: "transaction", signed_payload: "private-proof" });
  assertEquals(auth, `Bearer ${secret}`);
  const invalid = createRemoteAppleVerifier({
    url,
    secret,
    fetcher: async () =>
      new Response(
        JSON.stringify({
          verified: { ...transaction, environment: "Production" },
        }),
      ),
  });
  await assertRejects(
    () => invalid.transaction("proof"),
    Error,
    "server_unavailable",
  );
});
Deno.test("remote verifier: remote failures and malformed replies never grant rights", async () => {
  for (
    const response of [
      new Response('{"error":{"code":"invalid_signature"}}', { status: 400 }),
      new Response("private error", { status: 503 }),
      new Response('{"verified":{"active":true}}'),
    ]
  ) {
    const verifier = createRemoteAppleVerifier({
      url,
      secret,
      fetcher: async () => response,
    });
    await assertRejects(() => verifier.transaction("proof"));
  }
});

Deno.test("remote verifier: validates notification and its nested transaction", async () => {
  const notice = {
    id: "11111111-1111-4111-8111-111111111111",
    type: "REFUND",
    environment: "Sandbox" as const,
    transaction: { ...transaction, revoked_at: "2026-01-02T00:00:00Z" },
  };
  const verifier = createRemoteAppleVerifier({
    url,
    secret,
    fetcher: async () => new Response(JSON.stringify({ verified: notice })),
  });
  assertEquals(await verifier.notification("proof"), notice);
  for (
    const invalid of [
      { ...notice, transaction: null },
      { ...notice, transaction: { ...transaction, environment: "Production" } },
      { ...notice, type: "REFUND", active: true },
    ]
  ) {
    const bad = createRemoteAppleVerifier({
      url,
      secret,
      fetcher: async () => new Response(JSON.stringify({ verified: invalid })),
    });
    await assertRejects(
      () => bad.notification("proof"),
      Error,
      "server_unavailable",
    );
  }
});
