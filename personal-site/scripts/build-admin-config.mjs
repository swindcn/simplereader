import { writeFileSync } from "node:fs";
import { validateConfig } from "../admin/api.js";
import { config as testConfig } from "../admin/test-deployment-config.js";
const supplied = {
  supabaseUrl: process.env.LUCIDREAD_ADMIN_SUPABASE_URL ?? "",
  publishableKey: process.env.LUCIDREAD_ADMIN_PUBLISHABLE_KEY ?? "",
  analyticsUrl: process.env.LUCIDREAD_ADMIN_ANALYTICS_URL ?? "",
};
const config = Object.values(supplied).some(Boolean) ? supplied : testConfig;
if (!validateConfig(config).ready) {
  throw new Error("Provide all three public admin settings or none");
}
if (config.supabaseUrl !== testConfig.supabaseUrl || config.analyticsUrl !== testConfig.analyticsUrl) {
  throw new Error("This admin deployment is restricted to the test project");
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
