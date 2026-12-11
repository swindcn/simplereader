import { createBookstoreBackend } from "./backend.ts";
import { createBookstoreHandler } from "./handler.ts";

// Enable only after Apple notifications and sandbox end-to-end verification.
if (import.meta.main) {
  Deno.serve(async (request) => {
    try {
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
