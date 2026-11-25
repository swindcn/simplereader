# Analytics Backend and Admin Implementation Plan

> Execute inline using executing-plans. Keep changes on `codex/v1.1.0-analytics-backend`; do not deploy or merge production automatically.

**Goal:** Receive the approved client event contract securely and provide a single-administrator analytics workspace.

**Architecture:** A standalone Edge Function validates bounded requests and calls service-role-only Postgres RPCs. Raw data stays in an unexposed schema with RLS and explicit revocations. The static admin uses Supabase Auth with memory-only tokens, server-verified identity, and aggregate-only queries.

**Tech Stack:** Deno / TypeScript, Postgres 17, native browser modules, Supabase Auth REST, Docker for an isolated disposable test database.

## Tasks

- [x] Add failing Deno tests for strict schemas, dates, identities, partial rejection, CORS, administrator authorization and maintenance credentials.
- [x] Implement `supabase/functions/analytics/{schema,handler,backend,index}.ts`; no new third-party runtime dependencies. Bind random identities on first batch, store only credential hashes, and throttle transactionally.
- [x] Add SQL integration assertions and observe failure against the empty CLI-created migration.
- [x] Implement private tables, service-only invoker RPCs, idempotent ingestion, late-event dirty dates, range aggregation, version distribution by last active record, cohort retention, audit and retention maintenance.
- [x] Test migrations on disposable `postgres:17-alpine`, including grants, duplicate IDs, wrong credentials, limits, timezone boundaries, distinct devices, history, cleanup and a second database property whitelist. Production Supabase untouched.
- [x] Add failing admin tests. Implement password / optional TOTP, memory-only refresh with generation guards, filters and all planned views with accessible tables.
- [x] Configure `/admin`, noindex headers and robots exclusion without public links. Public configuration rejects service secrets.
- [x] Run Deno tests, SQL tests, existing site tests and build; verify desktop/mobile fixture states, keyboard tabs, overflow and logout in a browser.
- [x] Document deployment, administrator setup, cron verification, first-writer credentials, environment separation, privacy gate and rollback. App endpoint remains unset.
- [x] Complete security code review; fix logout races, rolling-window coverage and prior-cohort dirty dates. Local PostgreSQL security advisors report no issues.
- [x] Commit only scoped files. Keep branch separate; preserve the pre-existing `.gitignore` change outside this commit.

## Deployment Gates (Not Completed)

- Real Supabase Auth password/TOTP and whitelist integration, pg_cron execution, Vercel clean route/CSP and real iOS queue-to-server flow require a configured staging project.
- Minimal identity/credential/first-seen metadata is retained up to 2 years independently of 60-day raw events; privacy disclosure must be synchronized before production collection.
- No production deployment, remote branch push or App endpoint activation was performed.

## Concrete Contract

- `POST /analytics/events`: existing `X-Analytics-ID`, `X-Analytics-Token`, `{events:[...]}` and per-ID results. Limit 50 events / 128 KiB; accept at most 7 days late and 5 minutes in the future. Exact property allowlists, numeric iOS versions and duration/date checks are mandatory.
- `GET /analytics/admin/summary`: bearer token must resolve to the server-configured sole administrator. Date range / app version / iOS version are validated; maximum query range 60 days for exact distinct metrics. Daily historical snapshots are available separately up to 2 years; never sum daily unique counts into range DAU/WAU/MAU.
- `GET /analytics/admin/history`: daily aggregates only for older data, with explicit coverage limitations.
- `POST /analytics/internal/maintenance`: separate configured secret, constant-time comparison; cron can also call the service-only SQL function directly.
- No production key or endpoint is written into source. No metrics are invented when data or configuration is absent.
