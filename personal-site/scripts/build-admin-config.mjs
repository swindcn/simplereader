import { writeFileSync } from "node:fs";
import { validateConfig } from "../admin/api.js";
const config = {
  supabaseUrl: process.env.LUCIDREAD_ADMIN_SUPABASE_URL ?? "",
  publishableKey: process.env.LUCIDREAD_ADMIN_PUBLISHABLE_KEY ?? "",
  analyticsUrl: process.env.LUCIDREAD_ADMIN_ANALYTICS_URL ?? "",
};
if (Object.values(config).some(Boolean) && !validateConfig(config).ready) {
  throw new Error("Provide all three public admin settings or none");
}
writeFileSync(
  new URL("../admin/runtime-config.js", import.meta.url),
  `// Generated from public deployment settings. Never put service keys here.\nexport const config = Object.freeze(${
    JSON.stringify(config)
  });\n`,
);
console.log(
  `Admin configuration: ${config.supabaseUrl ? "configured" : "disabled"}`,
);
