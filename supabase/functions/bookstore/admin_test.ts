// deno-lint-ignore-file no-import-prefix
import {
  assertEquals,
  assertThrows,
} from "https://deno.land/std@0.224.0/assert/mod.ts";
import { createCatalogAdminHandler, parseStatisticsQuery } from "./admin.ts";
const root = "https://txjgilxfwoxwplwrtgvj.supabase.co";
const admin = "11111111-1111-4111-8111-111111111111";
const from = new Date().toISOString().slice(0, 10);
const url =
  `${root}/functions/v1/bookstore/admin/download-statistics?from=${from}&to=${from}`;
const request = (
  suffix = "",
  token = "token",
  origin = "https://www.wildgrassx.com",
) =>
  new Request(url + suffix, {
    headers: { authorization: `Bearer ${token}`, origin },
  });
function setup(
  options: {
    user?: string;
    aal?: string;
    production?: boolean;
    failCatalog?: boolean;
  } = {},
) {
  const calls: { url: string; body: unknown }[] = [];
  // deno-lint-ignore require-await
  const fetcher: typeof fetch = async (input, init) => {
    const url = String(input);
    calls.push({
      url,
      body: init?.body ? JSON.parse(String(init.body)) : null,
    });
    if (url.endsWith("/auth/v1/user")) {
      return Response.json({ id: options.user ?? admin });
    }
    if (url.includes("/storage/")) {
      return options.failCatalog
        ? new Response("", { status: 503 })
        : Response.json({
          books: [{ id: "se-one", title: "A Book", authors: ["An Author"] }],
        });
    }
    return Response.json({
      from,
      to: from,
      started_at: from,
      summary: {
        first_grants: 1,
        confirmed_completions: 2,
        device_id: "private",
      },
      daily: [{ day: from, first_grants: 1, confirmed_completions: 2 }],
      books: [{
        catalog_book_id: "se-one",
        edition_version: "f1",
        first_grants: 1,
        confirmed_completions: 2,
        device_id: "private",
        reservation_id: "private",
      }],
      total_rows: 1,
      page: 1,
      page_size: 25,
      secret: "private",
    });
  };
  const handler = createCatalogAdminHandler({
    root: options.production
      ? "https://nzksxspznpkquybprqms.supabase.co"
      : root,
    serviceKey: "server-only",
    adminID: admin,
    requireMFA: false,
    origins: ["https://www.wildgrassx.com"],
    fetcher,
  });
  const token = `x.${btoa(JSON.stringify({ aal: options.aal ?? "aal1" }))}.x`;
  return { handler, calls, token };
}
Deno.test("catalog admin: bounds reject unknown duplicate invalid dates and paging", () => {
  for (
    const extra of [
      "&from=2026-01-01",
      "&sort=sql",
      "&page=0",
      "&page_size=101",
      "&device_id=x",
    ]
  ) {
    assertThrows(() =>
      parseStatisticsQuery(
        new URLSearchParams(`from=${from}&to=${from}${extra}`),
      )
    );
  }
  assertThrows(() =>
    parseStatisticsQuery(new URLSearchParams("from=2026-02-30&to=2026-03-03"))
  );
  assertEquals(
    parseStatisticsQuery(new URLSearchParams(`from=${from}&to=${from}`))
      .pageSize,
    25,
  );
});
Deno.test("catalog admin: whitelist and production MFA enforced before querying business data", async () => {
  let env = setup({ user: "other" });
  assertEquals((await env.handler(request())).status, 403);
  assertEquals(env.calls.length, 1);
  env = setup({ production: true });
  assertEquals((await env.handler(request("", env.token))).status, 403);
  assertEquals(env.calls.length, 1);
});
Deno.test("catalog admin: public titles search RPC bounds and identity-free projection", async () => {
  const env = setup();
  const response = await env.handler(
    request("&search=author&sort=grants&page=2&page_size=10", env.token),
  );
  assertEquals(response.status, 200);
  const data = await response.json();
  assertEquals(data.books[0].title, "A Book");
  assertEquals(JSON.stringify(data).includes("private"), false);
  assertEquals(env.calls[2].body, {
    p_from: from,
    p_to: from,
    p_book_ids: ["se-one"],
    p_edition: null,
    p_sort: "grants",
    p_page: 2,
    p_page_size: 10,
  });
  assertEquals(response.headers.get("cache-control"), "no-store");
});
Deno.test("catalog admin: origin preflight and metadata outage fail closed", async () => {
  const env = setup({ failCatalog: true });
  assertEquals(
    (await env.handler(request("", env.token, "https://evil.example"))).status,
    403,
  );
  assertEquals(env.calls.length, 0);
  assertEquals((await env.handler(request("", env.token))).status, 503);
  assertEquals(env.calls.length, 2);
  const response = await env.handler(
    new Request(url, {
      method: "OPTIONS",
      headers: { origin: "https://www.wildgrassx.com" },
    }),
  );
  assertEquals(response.status, 204);
  assertEquals(
    response.headers.get("access-control-allow-origin"),
    "https://www.wildgrassx.com",
  );
});
