import { execFileSync } from "node:child_process";
import { readdirSync, readFileSync } from "node:fs";
const name = process.env.ANALYTICS_TEST_CONTAINER ||
  `lucidread-analytics-test-${process.pid}`;
const owns = !process.env.ANALYTICS_TEST_CONTAINER;
const docker = (args, input) =>
  execFileSync("docker", args, {
    input,
    encoding: "utf8",
    stdio: ["pipe", "pipe", "pipe"],
  });
try {
  if (owns) {
    docker([
      "run",
      "--rm",
      "-d",
      "--name",
      name,
      "-e",
      "POSTGRES_PASSWORD=local-analytics-test-only",
      "postgres:17-alpine",
    ]);
  }
  let ready = false;
  for (let n = 0; n < 60; n++) {
    try {
      docker(["exec", name, "pg_isready", "-U", "postgres"]);
      ready = true;
      break;
    } catch {
      await new Promise((r) => setTimeout(r, 500));
    }
  }
  if (!ready) throw new Error("Disposable PostgreSQL did not start");
  const sql = (text) =>
    docker([
      "exec",
      "-i",
      name,
      "psql",
      "-U",
      "postgres",
      "-v",
      "ON_ERROR_STOP=1",
    ], text);
  sql(
    `DO $$ BEGIN IF NOT EXISTS(SELECT FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon; CREATE ROLE authenticated; CREATE ROLE service_role BYPASSRLS; END IF; END $$;`,
  );
  const filenames = readdirSync(new URL("../migrations/", import.meta.url))
    .filter(
      (x) =>
        x.endsWith("_analytics_foundation.sql") ||
        x.endsWith("_offline_voice_analytics.sql"),
    ).sort();
  if (!filenames.some((x) => x.endsWith("_analytics_foundation.sql"))) {
    throw new Error("Analytics migration missing");
  }
  for (const filename of filenames) {
    sql(
      readFileSync(
        new URL(`../migrations/${filename}`, import.meta.url),
        "utf8",
      ),
    );
  }
  console.log(
    sql(readFileSync(new URL("./analytics.sql", import.meta.url), "utf8")),
  );
  console.log(
    sql(readFileSync(new URL("./voice-analytics.sql", import.meta.url), "utf8")),
  );
  console.log("Analytics SQL integration checks passed");
} catch (error) {
  console.error(error.stderr?.toString() || error.message);
  process.exitCode = 1;
} finally {
  if (owns) docker(["stop", name]);
}
