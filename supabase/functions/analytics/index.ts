import { RESTBackend } from "./backend.ts";
import { createHandler } from "./handler.ts";
import { UUID } from "./schema.ts";

export function productionHandler(
  env: (key: string) => string | undefined = Deno.env.get,
) {
  const url = env("SUPABASE_URL"),
    key = env("SUPABASE_SERVICE_ROLE_KEY"),
    salt = env("ANALYTICS_RATE_SALT");
  if (!url || !key || !salt || salt.length < 32) {
    return (_request: Request) =>
      new Response(
        JSON.stringify({ error: { code: "server_not_configured" } }),
        {
          status: 503,
          headers: {
            "content-type": "application/json",
            "cache-control": "no-store",
          },
        },
      );
  }
  const admin = env("ANALYTICS_ADMIN_USER_ID");
  return createHandler({
    backend: new RESTBackend(url.replace(/\/$/, ""), key),
    rateSalt: salt,
    adminID: admin && UUID.test(admin) ? admin.toLowerCase() : undefined,
    maintenanceSecret: env("ANALYTICS_MAINTENANCE_SECRET"),
    requireMFA: env("ANALYTICS_REQUIRE_MFA") === "true",
    origins: (env("ANALYTICS_ALLOWED_ORIGINS") ?? "https://www.wildgrassx.com")
      .split(",").map((x) => x.trim()).filter(Boolean),
  });
}
if (import.meta.main) Deno.serve(productionHandler());
