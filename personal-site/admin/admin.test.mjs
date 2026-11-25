import assert from "node:assert/strict";
import fs from "node:fs";
import { AdminSession, validateConfig } from "./api.js";
import { featureRows, formatDuration } from "./model.js";

assert.equal(validateConfig({}).ready, false);
assert.throws(() =>
  validateConfig({
    supabaseUrl: "https://x.supabase.co",
    publishableKey: "sb_secret_never",
    analyticsUrl: "https://x.supabase.co/functions/v1/analytics",
  })
);
const config = {
  supabaseUrl: "https://x.supabase.co",
  publishableKey: "sb_publishable_test",
  analyticsUrl: "https://x.supabase.co/functions/v1/analytics",
};
const calls = [];
const nativeFetch = globalThis.fetch;
try {
  globalThis.fetch = function () {
    assert.equal(
      this,
      globalThis,
      "browser fetch requires its native global receiver",
    );
    return Promise.resolve(
      new Response(
        JSON.stringify({
          access_token: "a",
          refresh_token: "r",
          expires_in: 3600,
          user: { email: "browser@example.test" },
        }),
      ),
    );
  };
  const nativeSession = new AdminSession(config);
  await nativeSession.signIn("browser@example.test", "test");
} finally {
  globalThis.fetch = nativeFetch;
}
const session = new AdminSession(config, async (url, options) => {
  calls.push({ url, options });
  if (url.includes("/token")) {
    return new Response(
      JSON.stringify({
        access_token: "test-access",
        refresh_token: "test-refresh",
        expires_in: 3600,
        user: { email: "admin@example.test", factors: [] },
      }),
    );
  }
  return new Response(JSON.stringify({ overview: { active_devices: 0 } }));
});
await assert.rejects(() =>
  session.summary({ from: "2026-11-01", to: "2026-11-25" })
);
await session.signIn("admin@example.test", "not-a-real-password");
await session.summary({
  from: "2026-11-01",
  to: "2026-11-25",
  appVersion: "1.1.0",
  osVersion: "26",
});
assert.match(calls[1].url, /app_version=1.1.0/);
assert.equal(calls[1].options.headers.authorization, "Bearer test-access");
await session.signOut();
assert.equal(session.user, null);
let releaseRefresh;
const racing = new AdminSession(config, async (url) => {
  if (url.includes("grant_type=password")) {
    return new Response(
      JSON.stringify({
        access_token: "old",
        refresh_token: "r",
        expires_in: 0,
        user: { email: "admin@example.test" },
      }),
    );
  }
  if (url.includes("grant_type=refresh_token")) {
    return await new Promise((resolve) => {
      releaseRefresh = () =>
        resolve(
          new Response(
            JSON.stringify({
              access_token: "new",
              refresh_token: "r2",
              expires_in: 3600,
              user: { email: "admin@example.test" },
            }),
          ),
        );
    });
  }
  return new Response("{}");
});
await racing.signIn("admin@example.test", "test");
const pending = racing.summary({ from: "2026-11-01", to: "2026-11-25" });
await new Promise((resolve) => setTimeout(resolve, 0));
await racing.signOut();
releaseRefresh();
await assert.rejects(() => pending);
assert.equal(
  racing.user,
  null,
  "refresh must not restore a logged-out session",
);
let releaseErrorBody;
const delayedError = new AdminSession(config, async (url) => {
  if (url.includes("/token")) {
    return new Response(
      JSON.stringify({
        access_token: "a",
        refresh_token: "r",
        expires_in: 3600,
        user: { email: "new-admin@example.test" },
      }),
    );
  }
  if (url.includes("/summary")) {
    return {
      ok: false,
      status: 401,
      json: () =>
        new Promise((resolve) => {
          releaseErrorBody = () =>
            resolve({ error: { code: "authentication_required" } });
        }),
    };
  }
  return new Response("{}");
});
await delayedError.signIn("admin@example.test", "test");
const oldError = delayedError.summary({ from: "2026-11-01", to: "2026-11-25" });
await new Promise((resolve) => setTimeout(resolve, 0));
await delayedError.signOut();
await delayedError.signIn("new-admin@example.test", "test");
releaseErrorBody();
await assert.rejects(() => oldError);
assert.equal(
  delayedError.user.email,
  "new-admin@example.test",
  "old error body cannot clear a new login",
);
let releaseSummary;
const stale = new AdminSession(
  config,
  async (url) =>
    url.includes("/token")
      ? new Response(
        JSON.stringify({
          access_token: "a",
          refresh_token: "r",
          expires_in: 3600,
          user: { email: "admin@example.test" },
        }),
      )
      : url.includes("/summary")
      ? await new Promise((resolve) => {
        releaseSummary = () =>
          resolve(new Response('{"overview":{"active_devices":999}}'));
      })
      : new Response("{}"),
);
await stale.signIn("admin@example.test", "test");
const staleQuery = stale.summary({ from: "2026-11-01", to: "2026-11-25" });
await new Promise((resolve) => setTimeout(resolve, 0));
await stale.signOut();
releaseSummary();
await assert.rejects(() => staleQuery);
assert.equal(formatDuration(3661), "1h 1m");
assert.equal(formatDuration(null), "—");
const rows = featureRows([{
  event_name: "import_result",
  result: "success",
  category: "epub",
  events: 3,
}, {
  event_name: "import_result",
  result: "failure",
  category: "epub",
  events: 1,
}, {
  event_name: "import_result",
  result: "cancelled",
  category: "epub",
  events: 10,
}]);
assert.equal(rows[0].rate, "75.0%");
const html = fs.readFileSync(new URL("./index.html", import.meta.url), "utf8");
assert.match(html, /noindex/);
assert.match(html, /<label[^>]*for="email"/);
assert.match(html, /aria-live="polite"/);
assert.match(html, /<main/);
for (const filename of ["api.js", "app.js"]) {
  assert.doesNotMatch(
    fs.readFileSync(new URL(filename, import.meta.url), "utf8"),
    /localStorage|sessionStorage|innerHTML/,
  );
}
const home = fs.readFileSync(new URL("../index.html", import.meta.url), "utf8");
assert.doesNotMatch(home, /href=["'][^"']*\/admin/);
const vercel = JSON.parse(
  fs.readFileSync(new URL("../vercel.json", import.meta.url), "utf8"),
);
assert.ok(
  vercel.rewrites.some((x) =>
    x.source === "/admin" && x.destination === "/admin/index.html"
  ),
);
console.log("Admin auth, metrics and route tests passed");
