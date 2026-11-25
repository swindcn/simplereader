import { APIError, parseBatch, parseIdentity, parseQuery } from "./schema.ts";

const id = "11111111-1111-4111-8111-111111111111";
const eventID = "22222222-2222-4222-8222-222222222222";
const now = new Date("2026-11-25T12:00:00Z");
function event(extra = {}) {
  return {
    event_id: eventID,
    analytics_id: id,
    occurred_at: now.toISOString(),
    app_version: "1.1.0",
    os_version: { major: 26, minor: 4, patch: 0 },
    schema_version: 1,
    payload: { name: "app_open" },
    ...extra,
  };
}
function assert(value: unknown, message = "assertion failed"): asserts value {
  if (!value) throw new Error(message);
}
function rejects(fn: () => unknown, status: number) {
  try {
    fn();
  } catch (e) {
    assert(e instanceof APIError && e.status === status);
    return;
  }
  throw new Error("expected rejection");
}
Deno.test("client envelope accepted without extra business fields", () => {
  const result = parseBatch({ events: [event()] }, id, now);
  assert(result.events.length === 1 && result.rejected.length === 0);
});
Deno.test("business text, unsupported names and extra version fields are permanently rejected", () => {
  for (
    const item of [
      event({ book_title: "private" }),
      event({ payload: { name: "app_open", title: "private" } }),
      event({
        os_version: { major: 26, minor: 4, patch: 0, build: "private" },
      }),
      event({ payload: { name: "arbitrary" } }),
    ]
  ) {
    assert(
      parseBatch({ events: [item] }, id, now).rejected[0].status === "rejected",
    );
  }
});
Deno.test("wrong identity, invalid versions and out of range times rejected per event", () => {
  for (
    const extra of [
      { analytics_id: eventID },
      { app_version: "anything" },
      { os_version: { major: 26, minor: -1, patch: 0 } },
      { occurred_at: "2026-11-17T12:00:00Z" },
      { occurred_at: "2026-11-25T12:06:00Z" },
    ]
  ) {
    assert(parseBatch({ events: [event(extra)] }, id, now).events.length === 0);
  }
});
Deno.test("duration events enforce exact attributes and midnight boundary", () => {
  assert(
    parseBatch(
      {
        events: [
          event({
            payload: {
              name: "reading_duration",
              duration_seconds: 30,
              reading_mode: "vertical_scroll",
            },
          }),
        ],
      },
      id,
      now,
    ).events.length === 1,
  );
  for (
    const payload of [
      {
        name: "reading_duration",
        duration_seconds: -1,
        reading_mode: "vertical_scroll",
      },
      { name: "listening_duration", duration_seconds: 1 },
      { name: "app_open", duration_seconds: 1 },
    ]
  ) {
    assert(
      parseBatch({ events: [event({ payload })] }, id, now).events.length === 0,
    );
  }
  assert(
    parseBatch(
      {
        events: [
          event({
            occurred_at: "2026-11-24T15:59:50Z",
            payload: { name: "app_foreground_duration", duration_seconds: 20 },
          }),
        ],
      },
      id,
      now,
    ).events.length === 0,
  );
});
Deno.test("partial batch rejected IDs remain actionable and duplicates in batch are bounded", () => {
  const result = parseBatch(
    { events: [event(), event({ event_id: id, payload: { name: "bad" } })] },
    id,
    now,
  );
  assert(result.events.length === 1 && result.rejected.length === 1);
  rejects(() => parseBatch({ events: Array(51).fill(event()) }, id, now), 400);
  rejects(() => parseBatch({ events: [event(), event()] }, id, now), 400);
  rejects(
    () => parseBatch({ events: [event({ event_id: "invalid" })] }, id, now),
    400,
  );
});
Deno.test("auth accepts only distinct UUID and 256-bit random token format", () => {
  const auth = parseIdentity(
    new Headers({
      "X-Analytics-ID": id.toUpperCase(),
      "X-Analytics-Token": "a".repeat(64),
    }),
  );
  assert(auth.id === id);
  rejects(
    () =>
      parseIdentity(
        new Headers({ "x-analytics-id": id, "x-analytics-token": "short" }),
      ),
    401,
  );
});
Deno.test("queries validate calendar dates, query keys, ordering, filters and range", () => {
  const query = parseQuery(
    new URLSearchParams(
      "from=2026-11-01&to=2026-11-25&app_version=1.1.0&os_version=26",
    ),
    now,
  );
  assert(query.from === "2026-11-01" && query.osVersion === "26");
  for (
    const input of [
      "from=2026-02-30&to=2026-11-25",
      "from=2026-11-26&to=2026-11-25",
      "from=2026-01-01&to=2026-11-25",
      "from=2026-11-01&to=2026-11-25&raw=true",
    ]
  ) {
    rejects(() => parseQuery(new URLSearchParams(input), now), 400);
  }
});
