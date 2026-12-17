export class APIError extends Error {
  constructor(public status: number, public code: string) {
    super(code);
  }
}
export const UUID =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const VERSION = /^\d{1,3}\.\d{1,3}\.\d{1,3}$/;
const screens = [
  "library",
  "reader",
  "listening",
  "import",
  "settings",
  "web_transfer",
  "paywall",
  "help",
  "voices",
];
const voices = [
  "system",
  "af",
  "af_bella",
  "af_nicole",
  "af_sarah",
  "af_sky",
  "am_adam",
  "am_michael",
  "bf_emma",
  "bf_isabella",
  "bm_george",
  "bm_lewis",
];
type ObjectValue = Record<string, unknown>;
export interface Event {
  event_id: string;
  analytics_id: string;
  occurred_at: string;
  app_version: string;
  os_version: { major: number; minor: number; patch: number } | null;
  schema_version: number;
  payload: ObjectValue & { name: string };
}
export interface Receipt {
  event_id: string;
  status: "accepted" | "duplicate" | "rejected" | "retry";
}
export interface Query {
  from: string;
  to: string;
  appVersion: string;
  osVersion: string;
}
function object(value: unknown): value is ObjectValue {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}
function keys(value: ObjectValue, required: string[], optional: string[] = []) {
  return required.every((key) => Object.hasOwn(value, key)) &&
    Object.keys(value).every((key) =>
      required.includes(key) || optional.includes(key)
    );
}
function enumeration(value: unknown, options: string[]) {
  return typeof value === "string" && options.includes(value);
}
function validDay(value: string) {
  return /^\d{4}-\d{2}-\d{2}$/.test(value) &&
    Number.isFinite(Date.parse(value)) &&
    new Date(value).toISOString().slice(0, 10) === value;
}
export function shanghaiDay(date: Date) {
  return new Date(date.getTime() + 8 * 3_600_000).toISOString().slice(0, 10);
}
export function parseIdentity(headers: Headers) {
  const id = headers.get("x-analytics-id") ?? "";
  const token = headers.get("x-analytics-token") ?? "";
  if (!UUID.test(id) || !/^[0-9a-f]{64}$/.test(token)) {
    throw new APIError(401, "invalid_credentials");
  }
  return { id: id.toLowerCase(), token };
}
function validPayload(value: unknown): value is ObjectValue & { name: string } {
  if (!object(value) || typeof value.name !== "string") return false;
  const seconds = typeof value.duration_seconds === "number" &&
    Number.isFinite(value.duration_seconds) && value.duration_seconds > 0 &&
    value.duration_seconds <= 86_400;
  switch (value.name) {
    case "voice_selected":
    case "voice_deleted":
    case "voice_playback_started":
      return keys(value, ["name", "voice_id"]) &&
        enumeration(value.voice_id, voices);
    case "voice_preview_result":
    case "voice_download_started":
    case "voice_download_result": {
      const download = value.name !== "voice_preview_result";
      const result = value.name !== "voice_download_started";
      return keys(value, [
        "name",
        "voice_id",
        ...(download ? ["operation_id"] : []),
        ...(result ? ["result"] : []),
      ], result ? ["error_code"] : []) &&
        enumeration(value.voice_id, voices) &&
        (!download ||
          (typeof value.operation_id === "string" &&
            UUID.test(value.operation_id))) &&
        (!result ||
          (enumeration(value.result, ["success", "failure", "cancelled"]) &&
            validErrorCode(value.error_code)));
    }
    case "voice_usage_duration":
      return keys(value, [
        "name",
        "voice_id",
        "duration_seconds",
        "app_state",
      ]) && enumeration(value.voice_id, voices) && seconds &&
        enumeration(value.app_state, ["foreground", "background"]);
    case "app_open":
      return keys(value, ["name"]);
    case "screen_view":
      return keys(value, ["name", "screen"]) &&
        enumeration(value.screen, screens);
    case "app_foreground_duration":
      return keys(value, ["name", "duration_seconds"]) && seconds;
    case "screen_duration":
      return keys(value, ["name", "duration_seconds", "screen"]) && seconds &&
        enumeration(value.screen, screens);
    case "reading_duration":
      return keys(value, ["name", "duration_seconds", "reading_mode"]) &&
        seconds &&
        enumeration(value.reading_mode, [
          "vertical_scroll",
          "horizontal_pagination",
        ]);
    case "listening_duration":
      return keys(value, ["name", "duration_seconds", "app_state"]) &&
        seconds && enumeration(value.app_state, ["foreground", "background"]);
    case "import_started":
    case "import_result": {
      const fields = [
        "name",
        "format",
        "source",
        "operation_id",
        ...(value.name === "import_result" ? ["result"] : []),
      ];
      return keys(
        value,
        fields,
        value.name === "import_result" ? ["error_code"] : [],
      ) &&
        enumeration(value.format, ["txt", "epub"]) &&
        enumeration(value.source, [
          "device",
          "external",
          "web_transfer",
          "bundled",
        ]) && typeof value.operation_id === "string" &&
        UUID.test(value.operation_id) &&
        (value.name === "import_started" ||
          enumeration(value.result, ["success", "failure", "cancelled"])) &&
        validErrorCode(value.error_code);
    }
    case "transfer_receive_result":
      return keys(value, ["name", "result"], ["error_code"]) &&
        enumeration(value.result, [
          "success",
          "failure",
          "cancelled",
          "no_files",
        ]) && validErrorCode(value.error_code);
    case "paywall_view":
      return keys(value, ["name", "entry"]) &&
        enumeration(value.entry, ["launch", "reader", "listening", "settings"]);
    case "purchase_result":
      return keys(value, ["name", "product_type", "result"], ["error_code"]) &&
        enumeration(value.product_type, ["monthly", "annual", "lifetime"]) &&
        enumeration(value.result, [
          "success",
          "failure",
          "cancelled",
          "pending",
        ]) && validErrorCode(value.error_code);
    case "restore_purchase_result":
      return keys(value, ["name", "result"], ["error_code"]) &&
        enumeration(value.result, [
          "success",
          "failure",
          "cancelled",
          "no_purchases",
        ]) && validErrorCode(value.error_code);
    default:
      return false;
  }
}
function validErrorCode(value: unknown) {
  return value === undefined ||
    enumeration(value, [
      "none",
      "network",
      "unsupported_format",
      "file_too_large",
      "file_access",
      "conversion",
      "publication",
      "storage",
      "purchase_unavailable",
      "verification",
      "unknown",
      "voice_resources",
      "checksum",
      "synthesis",
      "download_unavailable",
    ]);
}
function normalizeEvent(
  value: ObjectValue,
  identity: string,
  now: Date,
): Event | null {
  if (
    !keys(value, [
      "event_id",
      "analytics_id",
      "occurred_at",
      "app_version",
      "schema_version",
      "payload",
    ], ["os_version"]) ||
    typeof value.analytics_id !== "string" ||
    value.analytics_id.toLowerCase() !== identity ||
    typeof value.app_version !== "string" || !VERSION.test(value.app_version) ||
    ![0, 1].includes(value.schema_version as number) ||
    !validPayload(value.payload)
  ) return null;
  const stamp = value.occurred_at;
  if (
    typeof stamp !== "string" ||
    !/^\d{4}-\d{2}-\d{2}T(?:[01]\d|2[0-3]):[0-5]\d:[0-5]\d(?:\.\d{1,6})?(?:Z|[+-](?:[01]\d|2[0-3]):[0-5]\d)$/
      .test(stamp) ||
    !validDay(stamp.slice(0, 10))
  ) return null;
  const date = new Date(stamp);
  if (
    !Number.isFinite(date.getTime()) ||
    date.getTime() < now.getTime() - 7 * 86_400_000 ||
    date.getTime() > now.getTime() + 300_000
  ) return null;
  const os = value.os_version;
  if (
    os !== undefined &&
    (!object(os) || !keys(os, ["major", "minor", "patch"]) ||
      !Object.values(os).every((part) =>
        Number.isInteger(part) && Number(part) >= 0 && Number(part) <= 999
      ))
  ) return null;
  if (value.schema_version === 1 && !object(os)) return null;
  const duration = value.payload.duration_seconds;
  if (typeof duration === "number") {
    const end = date.getTime() + duration * 1000;
    const midnight = Date.parse(`${shanghaiDay(date)}T00:00:00+08:00`) +
      86_400_000;
    if (end > midnight + 1 || end > now.getTime() + 300_000) return null;
  }
  return {
    event_id: String(value.event_id).toLowerCase(),
    analytics_id: identity,
    occurred_at: date.toISOString(),
    app_version: value.app_version,
    schema_version: Number(value.schema_version),
    os_version: os as Event["os_version"] ?? null,
    payload: value.payload,
  };
}
export function parseBatch(value: unknown, identity: string, now: Date) {
  if (
    !object(value) || !keys(value, ["events"]) ||
    !Array.isArray(value.events) || value.events.length < 1 ||
    value.events.length > 50
  ) throw new APIError(400, "invalid_batch");
  const events: Event[] = [], rejected: Receipt[] = [];
  const seen = new Set<string>();
  for (const item of value.events) {
    if (
      !object(item) || typeof item.event_id !== "string" ||
      !UUID.test(item.event_id) || seen.has(item.event_id.toLowerCase())
    ) throw new APIError(400, "invalid_event_ids");
    seen.add(item.event_id.toLowerCase());
    const event = normalizeEvent(item, identity, now);
    if (event) events.push(event);
    else {rejected.push({
        event_id: item.event_id.toLowerCase(),
        status: "rejected",
      });}
  }
  return { events, rejected };
}
export function parseQuery(
  params: URLSearchParams,
  now: Date,
  history = false,
): Query {
  const allowed = history
    ? ["from", "to"]
    : ["from", "to", "app_version", "os_version"];
  if (
    [...params.keys()].some((key) =>
      !allowed.includes(key) || params.getAll(key).length !== 1
    )
  ) throw new APIError(400, "invalid_query");
  const today = shanghaiDay(now);
  const to = params.get("to") ?? today;
  const from = params.get("from") ??
    new Date(Date.parse(today) - 29 * 86_400_000).toISOString().slice(0, 10);
  const appVersion = params.get("app_version") ?? "";
  const osVersion = params.get("os_version") ?? "";
  if (
    !validDay(from) || !validDay(to) || from > to || to > today ||
    Date.parse(from) < Date.parse(today) - (history ? 729 : 59) * 86_400_000 ||
    (appVersion !== "" && !VERSION.test(appVersion)) ||
    (osVersion !== "" &&
      !/^(?:unknown|\d{1,3}(?:\.\d{1,3}\.\d{1,3})?)$/.test(osVersion))
  ) throw new APIError(400, "invalid_query");
  return { from, to, appVersion, osVersion };
}
