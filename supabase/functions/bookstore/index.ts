import { createBookstoreBackend } from "./backend.ts";
import { createBookstoreHandler } from "./handler.ts";

// Apple subscription verification is deliberately not faked when unconfigured.
// Free allowance and server-owned lifetime-free grants use the same private ledger.
if (import.meta.main) {
  Deno.serve(async (request) => {
    try {
      const backend = createBookstoreBackend({
        root: Deno.env.get("SUPABASE_URL") ?? "",
        serviceKey: Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "",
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
