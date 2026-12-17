export function formatDuration(seconds) {
  if (
    seconds === null || seconds === undefined ||
    !Number.isFinite(Number(seconds))
  ) return "—";
  const minutes = Math.floor(Number(seconds) / 60);
  return minutes >= 60
    ? `${Math.floor(minutes / 60)}h ${minutes % 60}m`
    : `${minutes}m`;
}
export function featureRows(features) {
  const groups = new Map();
  for (const item of features ?? []) {
    if (
      ![
        "import_result",
        "transfer_receive_result",
        "purchase_result",
        "restore_purchase_result",
      ].includes(item.event_name)
    ) continue;
    const key = `${item.event_name}:${item.category}`;
    if (!groups.has(key)) {
      groups.set(key, {
        name: item.event_name,
        category: item.category,
        success: 0,
        failure: 0,
        cancelled: 0,
        other: 0,
      });
    }
    const row = groups.get(key);
    row[
      ["success", "failure", "cancelled"].includes(item.result)
        ? item.result
        : "other"
    ] += Number(item.events) || 0;
  }
  return [...groups.values()].map((row) => ({
    ...row,
    rate: row.success + row.failure
      ? `${(row.success * 100 / (row.success + row.failure)).toFixed(1)}%`
      : "—",
  }));
}
const voiceIDs = new Set([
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
]);
const voiceMetrics = [
  "selections",
  "previews",
  "preview_successes",
  "downloads_started",
  "download_successes",
  "download_failures",
  "deletions",
  "playback_starts",
  "listening_seconds",
  "devices",
];
export function voiceRows(voices) {
  return (voices ?? []).filter((row) => voiceIDs.has(row.voice_id)).map((
    row,
  ) => ({
    voice_id: row.voice_id,
    ...Object.fromEntries(
      voiceMetrics.map((
        key,
      ) => [
        key,
        Number.isFinite(Number(row[key])) && Number(row[key]) >= 0
          ? Number(row[key])
          : 0,
      ]),
    ),
  }));
}
export const labels = {
  voices: "音色管理",
  system: "系统语音",
  af: "默认女声",
  af_bella: "Bella",
  af_nicole: "Nicole",
  af_sarah: "Sarah",
  af_sky: "Sky",
  am_adam: "Adam",
  am_michael: "Michael",
  bf_emma: "Emma",
  bf_isabella: "Isabella",
  bm_george: "George",
  bm_lewis: "Lewis",
  app_open: "应用打开",
  app_foreground_duration: "前台使用",
  reading_duration: "阅读",
  listening_duration: "听书",
  import_started: "开始导入",
  import_result: "导入结果",
  transfer_receive_result: "传书接收",
  paywall_view: "付费页访问",
  purchase_result: "购买结果",
  restore_purchase_result: "恢复购买",
  vertical_scroll: "上下滚动",
  horizontal_pagination: "左右分页",
  foreground: "前台",
  background: "后台",
  library: "书架",
  reader: "阅读",
  listening: "听书",
  import: "导入",
  settings: "设置",
  web_transfer: "网站传书",
  paywall: "订阅",
  help: "帮助",
  unknown: "未知",
  monthly: "月付",
  annual: "年付",
  lifetime: "永久",
  view: "访问",
  success: "成功",
  failure: "失败",
  cancelled: "取消",
  pending: "待处理",
  no_files: "无新文件",
  no_purchases: "无购买记录",
};
export const label = (value) => labels[value] ?? value ?? "—";
