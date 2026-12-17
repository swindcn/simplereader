import { RESTBackend } from "../analytics/backend.ts";

export interface StatisticsQuery {
  from: string;
  to: string;
  search: string;
  edition: string | null;
  sort: string;
  page: number;
  pageSize: number;
}
export function parseStatisticsQuery(
  params: URLSearchParams,
  now = new Date(),
): StatisticsQuery {
  const allowed = [
    "from",
    "to",
    "search",
    "edition",
    "sort",
    "page",
    "page_size",
  ];
  if (
    [...params.keys()].some((k) =>
      !allowed.includes(k) || params.getAll(k).length !== 1
    )
  ) throw new Error("invalid_query");
  const from = params.get("from") ?? "", to = params.get("to") ?? "";
  const validDay = (v: string) =>
    /^\d{4}-\d{2}-\d{2}$/.test(v) && Number.isFinite(Date.parse(v)) &&
    new Date(v).toISOString().slice(0, 10) === v;
  const search = params.get("search")?.trim() ?? "",
    edition = params.get("edition") || null;
  const sort = params.get("sort") ?? "completions";
  const integer = (key: string, fallback: number) => {
    const raw = params.get(key);
    if (raw !== null && !/^[1-9]\d*$/.test(raw)) {
      throw new Error("invalid_query");
    }
    return raw === null ? fallback : Number(raw);
  };
  const page = integer("page", 1), pageSize = integer("page_size", 25);
  if (
    !validDay(from) || !validDay(to) || to < from ||
    to > now.toISOString().slice(0, 10) ||
    Date.parse(to) - Date.parse(from) > 365 * 86400000 || search.length > 100 ||
    (edition?.length ?? 0) > 100 ||
    !["completions", "grants", "book"].includes(sort) || page > 10000 ||
    pageSize > 100
  ) throw new Error("invalid_query");
  return { from, to, search, edition, sort, page, pageSize };
}
export function createCatalogAdminHandler(config: {
  root: string;
  serviceKey: string;
  adminID?: string;
  requireMFA: boolean;
  origins: string[];
  fetcher?: typeof fetch;
}) {
  if (
    ![
      "https://txjgilxfwoxwplwrtgvj.supabase.co",
      "https://nzksxspznpkquybprqms.supabase.co",
    ].includes(config.root) || !config.serviceKey
  ) throw new Error("server_not_configured");
  const fetcher = config.fetcher ?? fetch;
  const auth = new RESTBackend(config.root, config.serviceKey, fetcher);
  return async (request: Request): Promise<Response> => {
    const headers = new Headers({
      "content-type": "application/json",
      "cache-control": "no-store",
      "vary": "Origin",
      "x-content-type-options": "nosniff",
    });
    const json = (v: unknown, status = 200) =>
      new Response(JSON.stringify(v), { status, headers });
    try {
      const origin = request.headers.get("origin");
      if (origin && !config.origins.includes(origin)) {
        return json({ error: { code: "origin_denied" } }, 403);
      }
      if (origin) {
        headers.set("access-control-allow-origin", origin);
        headers.set("access-control-allow-methods", "GET, OPTIONS");
        headers.set("access-control-allow-headers", "authorization");
      }
      if (request.method === "OPTIONS") {
        return new Response(null, { status: 204, headers });
      }
      const url = new URL(request.url);
      if (
        request.method !== "GET" ||
        !url.pathname.endsWith("/bookstore/admin/download-statistics")
      ) return json({ error: { code: "not_found" } }, 404);
      const token = request.headers.get("authorization")?.match(
        /^Bearer ([^\s]{1,4096})$/,
      )?.[1];
      const user = token ? await auth.verifyUser(token) : null;
      if (!user) {
        return json({ error: { code: "authentication_required" } }, 401);
      }
      if (!config.adminID || user.id !== config.adminID) {
        return json({ error: { code: "administrator_required" } }, 403);
      }
      if (
        (config.requireMFA || config.root.includes("nzksxspznpkquybprqms")) &&
        user.aal !== "aal2"
      ) return json({ error: { code: "mfa_required" } }, 403);
      if (url.href.length > 2048) throw new Error("invalid_query");
      const query = parseStatisticsQuery(url.searchParams);
      const catalogResponse = await fetcher(
        config.root +
          "/storage/v1/object/public/book-catalog-assets/catalog/current.json",
        { signal: AbortSignal.timeout(10000), redirect: "error" },
      );
      if (!catalogResponse.ok) throw new Error("service_unavailable");
      const reader = catalogResponse.body?.getReader();
      if (!reader) throw new Error("service_unavailable");
      const chunks: Uint8Array[] = [];
      let length = 0;
      try {
        while (true) {
          const { done, value } = await reader.read();
          if (done) break;
          length += value.byteLength;
          if (length > 5 * 1024 * 1024) {
            await reader.cancel();
            throw new Error("service_unavailable");
          }
          chunks.push(value);
        }
      } finally {
        reader.releaseLock();
      }
      const bytes = new Uint8Array(length);
      let offset = 0;
      for (const chunk of chunks) {
        bytes.set(chunk, offset);
        offset += chunk.length;
      }
      const text = new TextDecoder("utf-8", { fatal: true }).decode(bytes);
      const catalog = JSON.parse(text);
      if (!Array.isArray(catalog.books) || catalog.books.length > 5000) {
        throw new Error("service_unavailable");
      }
      const metadata = new Map<string, { title: string; authors: string[] }>();
      for (const b of catalog.books) {
        if (
          typeof b.id !== "string" || typeof b.title !== "string" ||
          !Array.isArray(b.authors) || b.authors.some((a: unknown) =>
            typeof a !== "string"
          )
        ) throw new Error("service_unavailable");
        metadata.set(b.id, { title: b.title, authors: b.authors });
      }
      const term = query.search.toLocaleLowerCase();
      const ids = term
        ? [...metadata].filter(([id, b]) =>
          [id, b.title, ...b.authors].some((s) =>
            s.toLocaleLowerCase().includes(term)
          )
        ).map(([id]) => id)
        : null;
      const response = await fetcher(
        config.root + "/rest/v1/rpc/catalog_download_statistics",
        {
          method: "POST",
          headers: {
            apikey: config.serviceKey,
            authorization: `Bearer ${config.serviceKey}`,
            "content-type": "application/json",
          },
          body: JSON.stringify({
            p_from: query.from,
            p_to: query.to,
            p_book_ids: ids,
            p_edition: query.edition,
            p_sort: query.sort,
            p_page: query.page,
            p_page_size: query.pageSize,
          }),
          signal: AbortSignal.timeout(10000),
          redirect: "error",
        },
      );
      if (!response.ok) throw new Error("service_unavailable");
      const data = await response.json();
      // Explicit projection prevents future database fields from exposing private business rows.
      const counts = (b: Record<string, unknown>) => ({
        first_grants: b.first_grants,
        confirmed_completions: b.confirmed_completions,
      });
      return json({
        from: data.from,
        to: data.to,
        started_at: data.started_at,
        timezone: "UTC",
        historical_completions_complete: false,
        summary: counts(data.summary),
        daily: data.daily.map((d: Record<string, unknown>) => ({
          day: d.day,
          ...counts(d),
        })),
        books: data.books.map((b: Record<string, unknown>) => ({
          catalog_book_id: b.catalog_book_id,
          edition_version: b.edition_version,
          ...counts(b),
          ...(metadata.get(String(b.catalog_book_id)) ??
            { title: String(b.catalog_book_id), authors: [] }),
        })),
        total_rows: data.total_rows,
        page: data.page,
        page_size: data.page_size,
      });
    } catch (error) {
      const invalid = error instanceof Error &&
        error.message === "invalid_query";
      return json({
        error: { code: invalid ? "invalid_query" : "service_unavailable" },
      }, invalid ? 400 : 503);
    }
  };
}
