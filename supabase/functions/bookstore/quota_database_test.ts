// deno-lint-ignore-file no-import-prefix
import {
  assertEquals,
  assertRejects,
} from "https://deno.land/std@0.224.0/assert/mod.ts";

// Opt-in isolated container only. This suite never accepts a remote database URL.
const enabled = Deno.permissions.querySync({
      name: "env",
      variable: "LUCIDREAD_QUOTA_DATABASE_TEST",
    }).state === "granted" &&
  Deno.env.get("LUCIDREAD_QUOTA_DATABASE_TEST") === "1";
const container = "lucidread-bookstore-quota-test";
const device = "11111111-1111-4111-8111-111111111111";
async function sql(query: string): Promise<string> {
  const child = new Deno.Command("docker", {
    args: [
      "exec",
      "-i",
      container,
      "psql",
      "-U",
      "postgres",
      "-At",
      "-v",
      "ON_ERROR_STOP=1",
    ],
    stdin: "piped",
    stdout: "piped",
    stderr: "piped",
  }).spawn();
  const writer = child.stdin.getWriter();
  await writer.write(new TextEncoder().encode(query));
  await writer.close();
  const output = await child.output();
  if (!output.success) throw new Error(new TextDecoder().decode(output.stderr));
  return new TextDecoder().decode(output.stdout).trim();
}
async function reset() {
  await sql(
    "truncate public.catalog_download_reservations, public.catalog_download_grants, public.catalog_items, public.catalog_download_daily;",
  );
  await sql(
    "insert into public.catalog_items (id, edition_version, storage_path, byte_size, sha256) select 'se-'||n, 'f1', 'books/se-'||n||'/f1/book.epub', 100, repeat('a',64) from generate_series(1,10) n;",
  );
}

async function reserve(book: number, entitled = false) {
  const output = await sql(
    `select public.reserve_catalog_download('${device}', 'se-${book}', ${entitled});`,
  );
  return JSON.parse(output);
}
function databaseTest(name: string, fn: () => Promise<void>) {
  Deno.test({ name, ignore: !enabled, fn });
}

databaseTest("database: bootstrap and apply new quota migration", async () => {
  await sql(
    "drop schema public cascade; create schema public; grant usage on schema public to public; create schema if not exists storage; create table if not exists storage.buckets(id text primary key,name text,public boolean,file_size_limit bigint,allowed_mime_types text[]);",
  );
  await sql(
    "do $$ begin create role anon; exception when duplicate_object then null; end $$; do $$ begin create role authenticated; exception when duplicate_object then null; end $$; do $$ begin create role service_role; exception when duplicate_object then null; end $$; create table if not exists public.transfer_devices(id uuid primary key); insert into public.transfer_devices values ('" +
      device + "') on conflict do nothing;",
  );
  await sql(
    await Deno.readTextFile(
      "supabase/migrations/20261211003000_bookstore_catalog_download_quota.sql",
    ),
  );
  await sql(
    await Deno.readTextFile(
      "supabase/migrations/20261211003100_bookstore_limits_maintenance.sql",
    ),
  );
  await sql(
    await Deno.readTextFile(
      "supabase/migrations/20261212004000_catalog_download_statistics.sql",
    ),
  );
  const exists = await sql(
    "select count(*) from information_schema.tables where table_name='catalog_download_grants';",
  );
  assertEquals(exists, "1");
  assertEquals(
    await sql("select public from storage.buckets where id='book-catalog';"),
    "f",
  );
});

databaseTest(
  "database: five successful distinct books, sixth denied, same book allowed",
  async () => {
    await reset();
    for (let i = 1; i <= 5; i++) {
      const reservation = await reserve(i);
      await sql(
        `select public.complete_catalog_download('${device}', '${reservation.reservation_id}');`,
      );
    }
    await assertRejects(() => reserve(6), Error, "subscription_required");
    const repeat = await reserve(1);
    assertEquals(repeat.consumes_free_slot, false);
    await sql(
      `select public.complete_catalog_download('${device}', '${repeat.reservation_id}');`,
    );
    assertEquals(
      await sql("select count(*) from public.catalog_download_grants;"),
      "5",
    );
  },
);

databaseTest(
  "database: concurrent reservations cannot overbook five slots",
  async () => {
    await reset();
    const results = await Promise.allSettled(
      Array.from({ length: 8 }, (_, i) => reserve(i + 1)),
    );
    assertEquals(results.filter((r) => r.status === "fulfilled").length, 5);
    assertEquals(results.filter((r) => r.status === "rejected").length, 3);
  },
);

databaseTest(
  "database: cancel preserves granted book and late completion cannot revive ticket",
  async () => {
    await reset();
    const first = await reserve(1);
    await sql(
      `select public.cancel_catalog_download('${device}', '${first.reservation_id}');`,
    );
    await assertRejects(
      () =>
        sql(
          `select public.complete_catalog_download('${device}', '${first.reservation_id}');`,
        ),
      Error,
      "reservation_inactive",
    );
    const next = await reserve(1);
    assertEquals(next.reservation_id === first.reservation_id, false);
    assertEquals(
      await sql("select count(*) from public.catalog_download_grants;"),
      "1",
    );
    assertEquals(next.consumes_free_slot, false);
  },
);

databaseTest(
  "database: five cancelled authorizations cannot unlock a sixth title",
  async () => {
    await reset();
    for (let i = 1; i <= 5; i++) {
      const ticket = await reserve(i);
      await sql(
        `select public.cancel_catalog_download('${device}', '${ticket.reservation_id}');`,
      );
    }
    await assertRejects(() => reserve(6), Error, "subscription_required");
    assertEquals((await reserve(1)).consumes_free_slot, false);
  },
);

databaseTest(
  "database: entitlement permits sixth but expiry does not reset successful history",
  async () => {
    await reset();
    for (let i = 1; i <= 6; i++) {
      const item = await reserve(i, true);
      await sql(
        `select public.complete_catalog_download('${device}', '${item.reservation_id}');`,
      );
    }
    await assertRejects(() => reserve(7), Error, "subscription_required");
    assertEquals((await reserve(6)).consumes_free_slot, false);
  },
);

databaseTest(
  "database: hidden resource and direct anonymous RPC rejected",
  async () => {
    await reset();
    await sql(
      "update public.catalog_items set is_available=false where id='se-1';",
    );
    await assertRejects(() => reserve(1), Error, "catalog_book_unavailable");
    await assertRejects(
      () =>
        sql(
          `set role anon; select public.reserve_catalog_download('${device}', 'se-2', true);`,
        ),
      Error,
      "permission denied",
    );
  },
);

databaseTest(
  "database: authenticated rate limit is atomic and expires",
  async () => {
    await sql(
      `delete from public.catalog_request_limits; do $$ begin for i in 1..120 loop perform public.check_catalog_rate_limit('${device}'); end loop; end $$;`,
    );
    await assertRejects(
      () => sql(`select public.check_catalog_rate_limit('${device}');`),
      Error,
      "rate_limited",
    );
    assertEquals(
      await sql("select request_count from public.catalog_request_limits;"),
      "120",
    );
    await sql(
      `update public.catalog_request_limits set window_start=now()-interval '6 minutes'; select public.check_catalog_rate_limit('${device}');`,
    );
    assertEquals(
      await sql("select request_count from public.catalog_request_limits;"),
      "1",
    );
  },
);

databaseTest(
  "database: ticket retention never deletes permanent same-book retry rights",
  async () => {
    await reset();
    const ticket = await reserve(1);
    await sql(
      `update public.catalog_download_reservations set created_at=now()-interval '31 days', expires_at=now()-interval '30 days' where id='${ticket.reservation_id}'; select public.maintain_catalog_downloads();`,
    );
    assertEquals(
      await sql("select count(*) from public.catalog_download_reservations;"),
      "0",
    );
    assertEquals(
      await sql("select count(*) from public.catalog_download_grants;"),
      "1",
    );
    const retry = await reserve(1);
    assertEquals(retry.consumes_free_slot, false);
    await assertRejects(
      () =>
        sql(
          `set role anon; select public.check_catalog_rate_limit('${device}');`,
        ),
      Error,
      "permission denied",
    );
  },
);

databaseTest(
  "statistics: concurrent duplicate receipt counts once and redownload counts a new ticket",
  async () => {
    await reset();
    const first = await reserve(1);
    await Promise.all(
      Array.from({ length: 6 }, () =>
        sql(
          `select public.complete_catalog_download('${device}','${first.reservation_id}');`,
        )),
    );
    assertEquals(
      await sql(
        "select first_grants||','||confirmed_completions from public.catalog_download_daily;",
      ),
      "1,1",
    );
    const second = await reserve(1);
    await sql(
      `select public.complete_catalog_download('${device}','${second.reservation_id}');`,
    );
    assertEquals(
      await sql(
        "select first_grants||','||confirmed_completions from public.catalog_download_daily;",
      ),
      "1,2",
    );
    assertEquals(
      await sql(
        "select count(completed_at) from public.catalog_download_reservations;",
      ),
      "2",
    );
  },
);

databaseTest(
  "statistics: expired receipt accepted only for original device and within retention",
  async () => {
    await reset();
    const ticket = await reserve(1);
    await sql(
      `update public.catalog_download_reservations set state='expired',expires_at=now()-interval '1 day' where id='${ticket.reservation_id}';`,
    );
    await assertRejects(
      () =>
        sql(
          `select public.complete_catalog_download('22222222-2222-4222-8222-222222222222','${ticket.reservation_id}');`,
        ),
      Error,
      "invalid_device_auth",
    );
    await sql(
      `select public.complete_catalog_download('${device}','${ticket.reservation_id}');`,
    );
    assertEquals(
      await sql(
        "select confirmed_completions from public.catalog_download_daily;",
      ),
      "1",
    );
    const old = await reserve(2);
    await sql(
      `update public.catalog_download_reservations set created_at=now()-interval '31 days' where id='${old.reservation_id}';`,
    );
    await assertRejects(
      () =>
        sql(
          `select public.complete_catalog_download('${device}','${old.reservation_id}');`,
        ),
      Error,
      "reservation_inactive",
    );
  },
);

databaseTest(
  "statistics: maintenance preserves aggregates without retaining tickets and private access denied",
  async () => {
    await reset();
    const ticket = await reserve(1);
    await sql(
      `select public.complete_catalog_download('${device}','${ticket.reservation_id}'); update public.catalog_download_reservations set created_at=now()-interval '31 days'; select public.maintain_catalog_downloads();`,
    );
    assertEquals(
      await sql("select count(*) from public.catalog_download_reservations;"),
      "0",
    );
    assertEquals(
      await sql(
        "select confirmed_completions from public.catalog_download_daily;",
      ),
      "1",
    );
    for (const role of ["anon", "authenticated"]) {
      await assertRejects(
        () =>
          sql(`set role ${role}; select * from public.catalog_download_daily;`),
        Error,
        "permission denied",
      );
      await assertRejects(
        () =>
          sql(
            `set role ${role}; select public.catalog_download_statistics(current_date,current_date);`,
          ),
        Error,
        "permission denied",
      );
    }
    const data = JSON.parse(
      await sql(
        "select public.catalog_download_statistics(current_date,current_date);",
      ),
    );
    assertEquals(data.summary, { first_grants: 1, confirmed_completions: 1 });
    assertEquals(JSON.stringify(data).includes(device), false);
  },
);

databaseTest(
  "statistics: expired cancellation is terminal and retains authorization",
  async () => {
    await reset();
    const ticket = await reserve(1);
    await sql(
      `update public.catalog_download_reservations set state='expired' where id='${ticket.reservation_id}'; select public.cancel_catalog_download('${device}','${ticket.reservation_id}');`,
    );
    await assertRejects(
      () =>
        sql(
          `select public.complete_catalog_download('${device}','${ticket.reservation_id}');`,
        ),
      Error,
      "reservation_inactive",
    );
    assertEquals(
      await sql("select state from public.catalog_download_reservations;"),
      "cancelled",
    );
    assertEquals(
      await sql("select count(*) from public.catalog_download_grants;"),
      "1",
    );
    assertEquals(
      await sql(
        "select confirmed_completions from public.catalog_download_daily;",
      ),
      "0",
    );
  },
);

databaseTest(
  "statistics: date book edition filters stable ranking and pagination agree with summary",
  async () => {
    await reset();
    await sql(
      `insert into public.catalog_download_daily(day,catalog_book_id,edition_version,first_grants,confirmed_completions) values
    (current_date-1,'se-1','f1',3,5),(current_date,'se-1','f1',2,7),
    (current_date,'se-1','f2',1,4),(current_date,'se-2','f1',8,9);`,
    );
    const query = async (args: string) =>
      JSON.parse(
        await sql(`select public.catalog_download_statistics(${args});`),
      );
    const all = await query(
      "current_date-1,current_date,null,null,'completions',1,1",
    );
    assertEquals(all.summary, { first_grants: 14, confirmed_completions: 25 });
    assertEquals(all.daily.length, 2);
    assertEquals(all.total_rows, 3);
    assertEquals(all.books[0].catalog_book_id, "se-1");
    assertEquals(all.books[0].confirmed_completions, 12);
    const page = await query(
      "current_date-1,current_date,null,null,'completions',2,1",
    );
    assertEquals(page.books[0].catalog_book_id, "se-2");
    const filtered = await query(
      "current_date,current_date,array['se-1'],'f1','grants',1,25",
    );
    assertEquals(filtered.summary, {
      first_grants: 2,
      confirmed_completions: 7,
    });
    assertEquals(filtered.total_rows, 1);
    const grants = await query(
      "current_date-1,current_date,null,null,'grants',1,1",
    );
    assertEquals(grants.books[0].catalog_book_id, "se-2");
    const empty = await query(
      "current_date,current_date,array[]::text[],null,'book',1,25",
    );
    assertEquals(empty.books, []);
    assertEquals(empty.summary, { first_grants: 0, confirmed_completions: 0 });
  },
);
