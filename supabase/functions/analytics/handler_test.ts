import { type Backend, createHandler } from "./handler.ts";
const id = "11111111-1111-4111-8111-111111111111";
let calls: string[];
function setup(admin = id) {
  calls = [];
  const backend: Backend = {
    ingest: () => {
      calls.push("ingest");
      return Promise.resolve({ results: [] });
    },
    verifyUser: (token) =>
      Promise.resolve(token === "valid" ? { id: admin, aal: "aal2" } : null),
    summary: () => {
      calls.push("summary");
      return Promise.resolve({ overview: { active_devices: 0 } });
    },
    history: () => Promise.resolve([]),
    audit: () => {
      calls.push("audit");
      return Promise.resolve();
    },
    maintenance: () => Promise.resolve({ processed_days: 0 }),
  };
  return createHandler({
    backend,
    adminID: id,
    rateSalt: "s".repeat(32),
    maintenanceSecret: "m".repeat(32),
    origins: ["https://www.wildgrassx.com"],
    now: () => new Date("2026-11-25T12:00:00Z"),
  });
}
function assert(value: unknown) {
  if (!value) throw new Error("assertion failed");
}
Deno.test("anonymous and wrong admin denied before database reads", async () => {
  const handler = setup();
  assert(
    (await handler(new Request("https://local/analytics/admin/summary")))
      .status === 401,
  );
  const other = setup("22222222-2222-4222-8222-222222222222");
  assert(
    (await other(
      new Request("https://local/analytics/admin/summary", {
        headers: { authorization: "Bearer valid" },
      }),
    )).status === 403,
  );
  assert(calls.length === 0);
});
Deno.test("administrator query audited and only aggregate backend called", async () => {
  const result = await setup()(
    new Request(
      "https://local/analytics/admin/summary?from=2026-11-01&to=2026-11-25",
      {
        headers: {
          authorization: "Bearer valid",
          origin: "https://www.wildgrassx.com",
        },
      },
    ),
  );
  assert(
    result.status === 200 &&
      result.headers.get("access-control-allow-origin") ===
        "https://www.wildgrassx.com",
  );
  assert(calls.join(",") === "audit,summary");
});
Deno.test("production MFA gate rejects password-only administrator before data access", async () => {
  let reads = 0;
  const handler = createHandler({
    adminID: id,
    rateSalt: "s".repeat(32),
    requireMFA: true,
    origins: ["https://www.wildgrassx.com"],
    backend: {
      verifyUser: () => Promise.resolve({id, aal: "aal1"}),
      ingest: () => Promise.resolve({results: []}),
      summary: () => { reads++; return Promise.resolve({}); },
      history: () => { reads++; return Promise.resolve([]); },
      audit: () => { reads++; return Promise.resolve(); },
      maintenance: () => Promise.resolve({}),
    },
  });
  for (const path of ["summary", "history"]) {
    const response = await handler(new Request(`https://local/analytics/admin/${path}`, {
      headers: {authorization: "Bearer password-only"},
    }));
    assert(response.status === 403);
    assert((await response.json()).error.code === "mfa_required");
  }
  assert(reads === 0);
});
Deno.test("foreign origins rejected and responses do not enable wildcard CORS", async () => {
  const result = await setup()(
    new Request("https://local/analytics/admin/summary", {
      headers: { origin: "https://evil.test" },
    }),
  );
  assert(
    result.status === 403 &&
      result.headers.get("access-control-allow-origin") !== "*",
  );
});
Deno.test("large or invalid payloads rejected without ingest", async () => {
  for (const body of ["a".repeat(131073), "not JSON"]) {
    const result = await setup()(
      new Request("https://local/analytics/events", {
        method: "POST",
        headers: {
          "content-type": "application/json",
          "x-analytics-id": id,
          "x-analytics-token": "a".repeat(64),
        },
        body,
      }),
    );
    assert([400, 413].includes(result.status) && calls.length === 0);
  }
});
Deno.test("maintenance requires separate secret; admin access is not sufficient", async () => {
  const handler = setup();
  assert(
    (await handler(
      new Request("https://local/analytics/internal/maintenance", {
        method: "POST",
        headers: { authorization: "Bearer valid" },
      }),
    )).status === 401,
  );
  assert(
    (await handler(
      new Request("https://local/analytics/internal/maintenance", {
        method: "POST",
        headers: { "x-maintenance-secret": "m".repeat(32) },
      }),
    )).status === 200,
  );
});
Deno.test("client ingest supports partial per-event rejection", async () => {
  const result = await setup()(
    new Request("https://local/functions/v1/analytics/events", {
      method: "POST",
      headers: {
        "content-type": "application/json",
        "x-analytics-id": id,
        "x-analytics-token": "a".repeat(64),
      },
      body: JSON.stringify({
        events: [{
          event_id: id,
          analytics_id: id,
          occurred_at: "2026-11-25T12:00:00Z",
          schema_version: 1,
          app_version: "1.1.0",
          os_version: { major: 26, minor: 4, patch: 0 },
          payload: { name: "app_open", book: "never store" },
        }],
      }),
    }),
  );
  assert(
    result.status === 200 &&
      (await result.json()).results[0].status === "rejected",
  );
});
