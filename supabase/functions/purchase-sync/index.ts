import { createPurchaseBackend } from "./backend.ts";
import { createPurchaseSyncHandler } from "./handler.ts";
import { createRemoteAppleVerifier } from "./remote-verifier.ts";
import type { AppleEnvironment } from "./policy.ts";

if (import.meta.main) {
  const root = Deno.env.get("SUPABASE_URL") ?? "";
  const defaults = root.includes("txjgilxfwoxwplwrtgvj")
    ? "Sandbox"
    : "Production";
  const configured = (Deno.env.get("APPLE_ALLOWED_ENVIRONMENTS") ?? defaults)
    .split(",");
  if (configured.some((v) => v !== "Sandbox" && v !== "Production")) {
    throw new Error("server_not_configured");
  }
  const environments = configured as AppleEnvironment[];
  if (
    environments.length !== 1 ||
    !(
      (root === "https://txjgilxfwoxwplwrtgvj.supabase.co" && environments[0] === "Sandbox") ||
      (root === "https://nzksxspznpkquybprqms.supabase.co" && environments[0] === "Production")
    )
  ) throw new Error("server_not_configured");
  const handler = createPurchaseSyncHandler(
    createPurchaseBackend({
      root,
      serviceKey: Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "",
      environments,
      enabled: Deno.env.get("APPLE_ENTITLEMENTS_ENABLED") === "true",
    }),
    createRemoteAppleVerifier({
      url: Deno.env.get("APPLE_VERIFIER_URL") ?? "",
      secret: Deno.env.get("APPLE_VERIFIER_RELAY_SECRET") ?? "",
      environment: environments[0],
    }),
    (event) => console.warn(JSON.stringify(event)),
  );
  Deno.serve(handler);
}
