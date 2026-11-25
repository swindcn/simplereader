import {
  APIError,
  type Event,
  parseBatch,
  parseIdentity,
  parseQuery,
  type Query,
  type Receipt,
} from "./schema.ts";
export interface Backend {
  ingest(
    id: string,
    hash: string,
    rateKey: string,
    events: Event[],
    rejected: number,
  ): Promise<{ results?: Receipt[]; error?: string }>;
  verifyUser(token: string): Promise<{ id: string; aal: string } | null>;
  summary(query: Query): Promise<unknown>;
  history(query: Query): Promise<unknown>;
  audit(id: string, action: string): Promise<void>;
  maintenance(): Promise<unknown>;
}
interface Config {
  backend: Backend;
  adminID?: string;
  rateSalt: string;
  maintenanceSecret?: string;
  origins: string[];
  requireMFA?: boolean;
  now?: () => Date;
}
async function hash(value: string) {
  const bytes = await crypto.subtle.digest(
    "SHA-256",
    new TextEncoder().encode(value),
  );
  return [...new Uint8Array(bytes)].map((x) => x.toString(16).padStart(2, "0"))
    .join("");
}
async function equalSecret(a: string, b: string) {
  const left = await hash(a), right = await hash(b);
  let diff = 0;
  for (let n = 0; n < left.length; n++) {
    diff |= left.charCodeAt(n) ^ right.charCodeAt(n);
  }
  return diff === 0;
}
async function bodyJSON(request: Request) {
  if (
    !(request.headers.get("content-type") ?? "").toLowerCase().startsWith(
      "application/json",
    )
  ) throw new APIError(415, "json_required");
  const reader = request.body?.getReader();
  if (!reader) throw new APIError(400, "invalid_json");
  let length = 0;
  const chunks: Uint8Array[] = [];
  while (true) {
    const { done, value } = await reader.read();
    if (done) break;
    length += value.byteLength;
    if (length > 128 * 1024) {
      await reader.cancel();
      throw new APIError(413, "request_too_large");
    }
    chunks.push(value);
  }
  const data = new Uint8Array(length);
  let offset = 0;
  for (const chunk of chunks) {
    data.set(chunk, offset);
    offset += chunk.byteLength;
  }
  try {
    return JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(data));
  } catch {
    throw new APIError(400, "invalid_json");
  }
}
export function createHandler(config: Config) {
  return async (request: Request): Promise<Response> => {
    const origin = request.headers.get("origin");
    const headers = new Headers({
      "content-type": "application/json; charset=utf-8",
      "cache-control": "no-store",
      "x-content-type-options": "nosniff",
      "vary": "Origin",
    });
    if (origin && config.origins.includes(origin)) {
      headers.set("access-control-allow-origin", origin);
      headers.set("access-control-allow-methods", "GET, POST, OPTIONS");
      headers.set(
        "access-control-allow-headers",
        "authorization, content-type, apikey, x-analytics-id, x-analytics-token",
      );
    }
    const json = (data: unknown, status = 200) =>
      new Response(JSON.stringify(data), { status, headers });
    try {
      if (origin && !config.origins.includes(origin)) {
        throw new APIError(403, "origin_denied");
      }
      if (request.method === "OPTIONS") {
        return new Response(null, { status: 204, headers });
      }
      const url = new URL(request.url);
      if (url.href.length > 2048) throw new APIError(400, "invalid_query");
      const path = url.pathname.replace(
        /^\/(?:functions\/v1\/)?analytics(?=\/|$)/,
        "",
      );
      if (path === "/events" && request.method === "POST") {
        const identity = parseIdentity(request.headers);
        const batch = parseBatch(
          await bodyJSON(request),
          identity.id,
          config.now?.() ?? new Date(),
        );
        // The final forwarded hop is used only as a best-effort abuse bucket, not an identity.
        const peer =
          request.headers.get("x-forwarded-for")?.split(",").at(-1)?.trim() ||
          "unknown";
        const rateKey = await hash(`${config.rateSalt}\0${peer}`);
        const result = await config.backend.ingest(
          identity.id,
          await hash(identity.token),
          rateKey,
          batch.events,
          batch.rejected.length,
        );
        if (result.error) {
          if (result.error === "rate_limited") {
            headers.set("retry-after", "60");
            throw new APIError(429, "rate_limited");
          }
          throw new APIError(
            result.error === "invalid_credentials" ? 401 : 400,
            result.error === "invalid_credentials"
              ? "invalid_credentials"
              : "invalid_batch",
          );
        }
        return json({
          results: [...(result.results ?? []), ...batch.rejected],
        });
      }
      if (
        (path === "/admin/summary" || path === "/admin/history") &&
        request.method === "GET"
      ) {
        const token = request.headers.get("authorization")?.match(
          /^Bearer ([^\s]{1,4096})$/,
        )?.[1];
        if (!token) throw new APIError(401, "authentication_required");
        const user = await config.backend.verifyUser(token);
        if (!user) throw new APIError(401, "authentication_required");
        if (!config.adminID || user.id !== config.adminID) {
          throw new APIError(403, "administrator_required");
        }
        if (config.requireMFA && user.aal !== "aal2") {
          throw new APIError(403, "mfa_required");
        }
        const history = path.endsWith("history");
        const query = parseQuery(
          url.searchParams,
          config.now?.() ?? new Date(),
          history,
        );
        await config.backend.audit(user.id, history ? "history" : "summary");
        return json(
          history
            ? {
              daily: await config.backend.history(query),
              coverage: "daily_only",
              timezone: "Asia/Shanghai",
            }
            : await config.backend.summary(query),
        );
      }
      if (path === "/internal/maintenance" && request.method === "POST") {
        if (!config.maintenanceSecret || config.maintenanceSecret.length < 32) {
          throw new APIError(503, "maintenance_not_configured");
        }
        if (
          !await equalSecret(
            request.headers.get("x-maintenance-secret") ?? "",
            config.maintenanceSecret,
          )
        ) throw new APIError(401, "invalid_credentials");
        return json(await config.backend.maintenance());
      }
      throw new APIError(404, "not_found");
    } catch (error) {
      if (error instanceof APIError) {
        return json({ error: { code: error.code } }, error.status);
      }
      return json({ error: { code: "service_unavailable" } }, 503);
    }
  };
}
