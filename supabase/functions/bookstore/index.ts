import { createBookstoreBackend } from "./backend.ts";
import { createBookstoreHandler } from "./handler.ts";
import { createCatalogAdminHandler } from "./admin.ts";

// Enable only after Apple notifications and sandbox end-to-end verification.
if (import.meta.main) {
  Deno.serve(async (request) => {
    try {
      if (new URL(request.url).pathname.includes("/bookstore/admin/")) {
        const root = Deno.env.get("SUPABASE_URL") ?? "";
        const admin = Deno.env.get("ANALYTICS_ADMIN_USER_ID");
        return await createCatalogAdminHandler({
          root,
          serviceKey: Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "",
          adminID: admin && /^[0-9a-f-]{36}$/i.test(admin)
            ? admin.toLowerCase()
            : undefined,
          requireMFA: root.includes("nzksxspznpkquybprqms") ||
            Deno.env.get("ANALYTICS_REQUIRE_MFA") === "true",
          origins: (Deno.env.get("ANALYTICS_ALLOWED_ORIGINS") ??
            "https://www.wildgrassx.com").split(",").map((s) => s.trim())
            .filter(Boolean),
        })(request);
      }
      const backend = createBookstoreBackend({
        root: Deno.env.get("SUPABASE_URL") ?? "",
        serviceKey: Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "",
        appleEntitlementsEnabled:
          Deno.env.get("APPLE_ENTITLEMENTS_ENABLED") === "true",
        appleEnvironments: (Deno.env.get("APPLE_ALLOWED_ENVIRONMENTS") ??
          ((Deno.env.get("SUPABASE_URL") ?? "").includes("txjgilxfwoxwplwrtgvj")
            ? "Sandbox"
            : "Production"))
          .split(",") as ("Sandbox" | "Production")[],
      });
      return await createBookstoreHandler(backend)(request);
    } catch {
      return new Response(
        JSON.stringify({ error: { code: "server_unavailable" } }),
        {
          status: 503,
          headers: {
            "content-type": "application/json",
            "cache-control": "no-store",
          },
        },
      );
    }
  });
}
