import { config } from "./runtime-config.js";
import { AdminSession, validateConfig } from "./api.js";
import { featureRows, formatDuration, label, voiceRows } from "./model.js";

const $ = (id) => document.getElementById(id);
const number = (value) =>
  value === null || value === undefined
    ? "—"
    : Number(value).toLocaleString("zh-CN");
const timestamp = (value) =>
  value
    ? new Date(value).toLocaleString("zh-CN", {
      timeZone: "Asia/Shanghai",
      hour12: false,
    })
    : "—";
const today = new Date(Date.now() + 8 * 3600000).toISOString().slice(0, 10);
const daysAgo = (n) =>
  new Date(Date.parse(today) - n * 86400000).toISOString().slice(0, 10);
const names = {
  overview: "数据概览",
  active: "活跃趋势",
  versions: "系统版本",
  screens: "页面分析",
  durations: "阅读与听书",
  voices: "音色使用",
  features: "功能与订阅",
  retention: "留存",
  quality: "数据质量",
  history: "历史日汇总",
  settings: "管理设置",
  downloads: "EPUB 下载",
};
let view = "overview",
  snapshot = null,
  history = null,
  downloads = null,
  downloadQuery = null,
  downloadPage = 1,
  session,
  loading = false,
  uiEpoch = 0;
function node(tag, text, className) {
  const element = document.createElement(tag);
  if (text !== undefined) element.textContent = text;
  if (className) element.className = className;
  return element;
}
function status(id, text, error = false) {
  $(id).textContent = text;
  $(id).classList.toggle("error", error);
}
function note(text, warning = false) {
  $("content").append(node("p", text, warning ? "note warning" : "note"));
}
function table(title, headings, rows) {
  const wrap = node("div", undefined, "table-wrap"),
    t = node("table"),
    head = node("thead"),
    body = node("tbody");
  t.append(node("caption", title));
  const hr = node("tr");
  headings.forEach((text) => {
    const th = node("th", text);
    th.scope = "col";
    hr.append(th);
  });
  head.append(hr);
  if (!rows.length) {
    const td = node("td", "当前筛选范围暂无数据", "empty");
    td.colSpan = headings.length;
    const tr = node("tr");
    tr.append(td);
    body.append(tr);
  }
  for (const row of rows) {
    const tr = node("tr");
    for (const value of row) {
      const td = node("td");
      if (value instanceof Node) td.append(value);
      else td.textContent = value ?? "—";
      tr.append(td);
    }
    body.append(tr);
  }
  t.append(head, body);
  wrap.append(t);
  $("content").append(wrap);
}
function metrics(items) {
  const dl = node("dl", undefined, "metrics");
  for (const [title, value, detail] of items) {
    const cell = node("div", undefined, "metric");
    cell.append(node("dt", title), node("dd", value));
    if (detail) cell.append(node("small", detail));
    dl.append(cell);
  }
  $("content").append(dl);
}
function dailyTable(data) {
  table(
    "按日趋势",
    ["日期", "活跃设备", "新增设备", "阅读时长", "听书时长"],
    data.map(
      (d) => [
        d.day,
        number(d.active_devices),
        number(d.new_devices),
        formatDuration(d.reading_seconds),
        formatDuration(d.listening_seconds),
      ],
    ),
  );
}
function render() {
  $("content").replaceChildren();
  $("view-title").textContent = names[view];
  $("content").setAttribute("aria-labelledby", `tab-${view}`);
  if (view === "downloads") {
    if (!downloads) { note("尚未获取数据"); return; }
    metrics([["客户端确认下载入库次数",number(downloads.summary.confirmed_completions)],["首次下载授权数",number(downloads.summary.first_grants)]]);
    note(`统计起点：${timestamp(downloads.started_at)}。此前历史不完整，不回填完成日期；按服务端收到确认回执的 UTC 日期统计。`);
    note("确认入库来自客户端 SHA 校验与本地提交后的业务回执，不是 Storage/CDN 传输证明或真实带宽。仅统计书城，不包含本地导入、传书与包内初始化。");
    table("按日趋势（UTC）",["日期","首次授权","确认入库"],downloads.daily.map(d=>[d.day,number(d.first_grants),number(d.confirmed_completions)]));
    table("逐书 / 版本排行",["书名","作者","版本","首次授权","确认入库"],downloads.books.map(b=>[b.title,b.authors.join(", "),b.edition_version,number(b.first_grants),number(b.confirmed_completions)]));
    const paging = node("div",undefined,"pagination");
    const previous = node("button","上一页"), next = node("button","下一页");
    previous.type = next.type = "button";
    previous.disabled = downloads.page <= 1;
    next.disabled = downloads.page * downloads.page_size >= downloads.total_rows;
    const changePage = (delta) => {
      if (loading) return;
      downloadPage = downloads.page + delta;
      loadData(false, {...downloadQuery, page: downloadPage});
    };
    previous.addEventListener("click",()=>changePage(-1));
    next.addEventListener("click",()=>changePage(1));
    paging.append(previous,node("span",`第 ${downloads.page} 页 · ${number(downloads.total_rows)} 项`),next);
    $("content").append(paging);
    return;
  }
  if (view === "history") {
    note(
      "历史数据仅为按日汇总，不将每日去重数相加作为区间活跃设备、WAU 或 MAU。历史汇总不支持版本筛选。",
    );
    table(
      "历史日汇总",
      ["日期", "当日活跃", "新增", "阅读", "听书", "汇总时间"],
      (history?.daily ?? []).map(
        (d) => [
          d.day,
          number(d.overview?.active_devices),
          number(d.overview?.new_devices),
          formatDuration(d.overview?.reading_seconds),
          formatDuration(d.overview?.listening_seconds),
          timestamp(d.calculated_at),
        ],
      ),
    );
    return;
  }
  if (!snapshot) {
    note("尚未获取数据");
    return;
  }
  const o = snapshot.overview;
  if (view === "overview") {
    metrics([
      ["区间活跃设备", number(o.active_devices), "所选日期内去重"],
      ["新增设备", number(o.new_devices), "首次有效统计，不是安装量"],
      ["阅读时长", formatDuration(o.reading_seconds)],
      ["听书时长", formatDuration(o.listening_seconds), "包含后台实际播放"],
    ]);
    dailyTable(snapshot.daily);
    note(
      "阅读与听书可以同时发生，不应相加为使用总时长。前台使用时长：" +
        formatDuration(o.foreground_seconds) + "。",
    );
  } else if (view === "active") {
    metrics([
      ["DAU", number(o.dau), "截至结束日期，当日去重"],
      ["WAU", number(o.wau), "截至结束日期，最近 7 日"],
      ["MAU", number(o.mau), "截至结束日期，最近 30 日"],
      ["区间去重", number(o.active_devices)],
    ]);
    dailyTable(snapshot.daily);
    note(
      "统计身份由应用独立生成；重装、授权变化及离线漏报都会影响覆盖范围。若滚动窗口超出原始数据保留期，WAU / MAU 显示为 —，不将不完整数据标为精确结果。",
    );
  } else if (view === "versions") {
    table(
      "区间内最后一次有效活跃的系统版本",
      ["iOS 版本", "活跃设备", "占比"],
      snapshot.system_versions.map((v) => {
        const share = node("span", `${Number(v.percentage).toFixed(1)}%`),
          meter = node("meter");
        meter.min = 0;
        meter.max = 100;
        meter.value = Number(v.percentage);
        meter.setAttribute("aria-label", `iOS ${label(v.version)} 占比`);
        share.append(meter);
        return [label(v.version), number(v.devices), share];
      }),
    );
    note(
      "同一设备在区间内升级后只计入最后一次活跃的系统版本。未知版本包含在占比分母中。",
    );
  } else if (view === "screens") {
    table(
      "页面访问与前台停留",
      ["页面", "访问设备", "访问次数", "前台停留", "人均访问"],
      snapshot.screens.map(
        (s) => [
          label(s.screen),
          number(s.devices),
          number(s.visits),
          formatDuration(s.seconds),
          s.devices ? (s.visits / s.devices).toFixed(2) : "—",
        ],
      ),
    );
  } else if (view === "durations") {
    metrics([["阅读时长", formatDuration(o.reading_seconds)], [
      "听书时长",
      formatDuration(o.listening_seconds),
    ], ["前台使用", formatDuration(o.foreground_seconds)]]);
    table(
      "阅读方式与听书场景",
      ["类型", "场景", "设备", "时长", "人均时长"],
      snapshot.durations.map(
        (d) => [
          label(d.event_name),
          label(d.dimension),
          number(d.devices),
          formatDuration(d.seconds),
          d.devices ? formatDuration(d.seconds / d.devices) : "—",
        ],
      ),
    );
    note(
      "听书以实际播放状态计算，暂停、加载和失败不计时；按事件上报时的系统版本筛选时长。",
    );
  } else if (view === "voices") {
    table(
      "音色使用汇总",
      [
        "音色",
        "选择",
        "试听",
        "试听成功",
        "开始下载",
        "下载成功",
        "下载失败",
        "删除",
        "播放开始",
        "听书时长",
        "设备",
      ],
      voiceRows(snapshot.voices).map((v) => [
        label(v.voice_id),
        number(v.selections),
        number(v.previews),
        number(v.preview_successes),
        number(v.downloads_started),
        number(v.download_successes),
        number(v.download_failures),
        number(v.deletions),
        number(v.playback_starts),
        formatDuration(v.listening_seconds),
        number(v.devices),
      ]),
    );
  } else if (view === "features") {
    table(
      "功能流程结果",
      ["功能", "类型", "成功", "失败", "取消", "其他结果", "成功率"],
      featureRows(snapshot.features).map(
        (f) => [
          label(f.name),
          label(f.category),
          number(f.success),
          number(f.failure),
          number(f.cancelled),
          number(f.other),
          f.rate,
        ],
      ),
    );
    note(
      "成功率 = 成功 /（成功 + 失败），不含取消、待处理、无新文件或无购买记录。购买统计仅反映客户端流程，不是财务结算数据。",
    );
    table(
      "事件明细汇总",
      ["事件", "类型", "结果", "次数"],
      snapshot.features.map(
        (f) => [
          label(f.event_name),
          label(f.category),
          label(f.result),
          number(f.events),
        ],
      ),
    );
  } else if (view === "retention") {
    table(
      "新增设备留存",
      ["新增日期", "新增设备", "次日", "第 7 日", "第 30 日"],
      snapshot.retention.map(
        (r) => [
          r.day,
          number(r.devices),
          ...["day_1", "day_7", "day_30"].map((k) =>
            r.rates[k] === null
              ? "未到观察期"
              : `${Number(r.rates[k]).toFixed(1)}%`
          ),
        ],
      ),
    );
    note(
      "按首次有效统计日期分组。版本筛选使用首次统计时的版本；未到观察期不计为 0。",
    );
  } else if (view === "quality") {
    const q = snapshot.quality;
    metrics([
      ["已接收事件", number(q.accepted)],
      ["重复事件", number(q.duplicates)],
      ["被拒绝事件", number(q.rejected)],
      ["迟到事件", number(q.late), "超过 5 分钟后送达"],
    ]);
    table("汇总运行状态", ["指标", "状态"], [
      ["最近接收", timestamp(q.last_received_at)],
      ["最近汇总", timestamp(q.last_aggregated_at)],
      ["待重算日期", number(q.pending_days)],
    ]);
    note(
      "接收质量按北京时间接收日期统计，不与事件发生日期混用。鉴权失败或网关拦截的请求不包含在事件接收数量中。",
    );
  } else if (view === "settings") {
    const dl = node("dl", undefined, "settings-list");
    for (
      const [key, value] of [
        ["管理员", session.user?.email],
        ["会话到期", timestamp(session.expiresAt * 1000)],
        ["会话存储", "仅当前页面内存"],
        [
          "数据保留",
          "原始事件 60 天；最小身份元数据与日汇总 2 年；操作审计 90 天",
        ],
      ]
    ) {
      const row = node("div");
      row.append(node("dt", key), node("dd", value));
      dl.append(row);
    }
    $("content").append(dl);
    note(
      "管理员账号、密码与身份验证器在 Supabase Auth 中维护；后台接口始终校验服务端管理员白名单。",
    );
    table(
      "最近管理操作",
      ["操作", "时间"],
      (snapshot.audit ?? []).map(
        (a) => [
          a.action === "history" ? "查看历史汇总" : "查看统计概览",
          timestamp(a.occurred_at),
        ],
      ),
    );
  }
}
function options(id, values, all) {
  const select = $(id), selected = select.value;
  select.replaceChildren(new Option(all, ""));
  for (const value of values) {
    select.add(new Option(value === "unknown" ? "未知" : value, value));
  }
  if (values.includes(selected)) select.value = selected;
}
function filters() {
  return {
    from: $("from").value,
    to: $("to").value,
    appVersion: $("app-version").value,
    osVersion: $("os-version").value,
  };
}
const messages = {
  administrator_required: "该账号没有管理权限。",
  mfa_required: "此账号需要完成双重认证。",
  authentication_failed: "登录或验证码验证失败。",
  invalid_mfa: "请输入六位验证码。",
  invalid_mfa_setup: "验证器绑定暂不可用，请退出后重新登录。",
  session_expired: "会话已过期，请重新登录。",
  invalid_query: "请选择有效的日期和版本范围。",
  service_unavailable: "统计服务暂不可用。",
  rate_limited: "请求过于频繁，请稍后再试。",
};
function errorMessage(error) {
  return messages[error.message] ?? "请求失败，请稍后重试。";
}
function resetLogin() {
  snapshot = null;
  history = null;
  downloads = null;
  downloadQuery = null;
  $("content").replaceChildren();
  $("workspace").hidden = true;
  $("login").hidden = false;
  $("login-form").hidden = false;
  $("mfa-form").hidden = true;
  $("mfa-setup").hidden = true;
  $("mfa-qr").removeAttribute("src");
  $("mfa-code").value = "";
  $("password").value = "";
  $("sign-in").disabled = false;
  $("mfa-form").querySelector("[type=submit]").disabled = false;
}
async function loadData(initial = false, acknowledgedDownloadQuery = null) {
  const epoch = uiEpoch;
  if (loading) return;
  loading = true;
  document.querySelectorAll(".pagination button").forEach(button=>{button.disabled=true;});
  $("filters").querySelectorAll("input,select,button").forEach(control=>{control.disabled=true;});
  $("content").replaceChildren();
  $("updated").textContent = "";
  $("refresh").disabled = true;
  $("refresh").classList.add("loading");
  $("content").setAttribute("aria-busy", "true");
  status(initial ? "login-status" : "status", "正在获取数据…");
  try {
    if (view === "downloads") {
      const query = acknowledgedDownloadQuery ?? {...filters(),search:$("download-search").value,edition:$("download-edition").value,sort:$("download-sort").value,page:downloadPage,page_size:25};
      const result = await session.downloadStatistics(query);
      if (epoch !== uiEpoch) return;
      downloads = result;
      downloadQuery = {...query, page: result.page};
      downloadPage = result.page;
      $("updated").textContent = `数据区间：${result.from} 至 ${result.to}（UTC）`;
    } else if (view === "history") {
      const result = await session.history(filters());
      if (epoch !== uiEpoch) return;
      history = result;
      $("updated").textContent = `数据区间：${$("from").value} 至 ${$("to").value}（Asia/Shanghai）`;
    } else {
      const result = await session.summary(filters());
      if (epoch !== uiEpoch) return;
      snapshot = result;
      options("app-version", snapshot.filters.app_versions, "全部版本");
      options(
        "os-version",
        [
          ...new Set(
            snapshot.filters.os_versions.flatMap((v) =>
              v === "unknown" ? [v] : [v.split(".")[0], v]
            ),
          ),
        ].sort((a, b) => a.localeCompare(b, undefined, { numeric: true })),
        "全部系统",
      );
      $("updated").textContent =
        `数据区间：${snapshot.from} 至 ${snapshot.to} · 更新时间：${
          timestamp(snapshot.updated_at)
        }`;
    }
    $("login").hidden = true;
    $("workspace").hidden = false;
    $("account-email").textContent = session.user?.email ?? "";
    status("status", "");
    status("login-status", "");
    render();
  } catch (error) {
    if (epoch !== uiEpoch) return;
    if (
      initial || error.message === "session_expired" ||
      error.message === "administrator_required"
    ) {
      await session.signOut();
      if (epoch !== uiEpoch) return;
      resetLogin();
      status("login-status", errorMessage(error), true);
    } else {
      $("content").replaceChildren();
      status("status", errorMessage(error), true);
    }
  } finally {
    if (epoch === uiEpoch) {
      loading = false;
      $("refresh").disabled = false;
      $("refresh").classList.remove("loading");
      $("content").removeAttribute("aria-busy");
      $("filters").querySelectorAll("input,select,button").forEach(control=>{control.disabled=false;});
      $("app-version").disabled = view === "history" || view === "downloads";
      $("os-version").disabled = view === "history" || view === "downloads";
    }
  }
}
function selectView(next) {
  if (loading) return;
  view = next;
  for (const tab of $("navigation").querySelectorAll("[role=tab]")) {
    const selected = tab.dataset.view === next;
    tab.setAttribute("aria-selected", String(selected));
    tab.tabIndex = selected ? 0 : -1;
  }
  const historical = next === "history";
  const business = next === "downloads";
  document.querySelectorAll(".download-filter").forEach(el=>{el.hidden=!business;});
  $("coverage-note").textContent = business ? "独立书城业务聚合，不关联可选行为统计或设备身份。时区：UTC。" : "仅统计已同意并成功上报的设备，不等同于安装量或传书设备数。时区：Asia/Shanghai。";
  $("app-version").disabled = historical || business;
  $("os-version").disabled = historical || business;
  $("from").min = daysAgo(historical ? 729 : business ? 365 : 59);
  $("to").min = $("from").min;
  $("to").max = business ? new Date().toISOString().slice(0,10) : today;
  if ($("to").value > $("to").max) $("to").value = $("to").max;
  if ($("from").value < $("from").min) $("from").value = daysAgo(29);
  $("view-title").textContent = names[next];
  loadData();
}
$("from").value = daysAgo(29);
$("to").value = today;
for (const id of ["from", "to"]) {
  $(id).min = daysAgo(59);
  $(id).max = today;
}
$("filters").addEventListener("submit", (event) => {
  event.preventDefault();
  if (loading) return;
  downloadPage = 1;
  loadData();
});
$("refresh").addEventListener("click", () => loadData());
$("navigation").addEventListener("click", (event) => {
  const tab = event.target.closest("[data-view]");
  if (tab) selectView(tab.dataset.view);
});
$("navigation").addEventListener("keydown", (event) => {
  const tabs = [...$("navigation").querySelectorAll("[role=tab]")],
    index = tabs.indexOf(document.activeElement);
  if (
    index < 0 ||
    !["ArrowDown", "ArrowRight", "ArrowUp", "ArrowLeft", "Home", "End"]
      .includes(event.key)
  ) return;
  event.preventDefault();
  const n = event.key === "Home"
    ? 0
    : event.key === "End"
    ? tabs.length - 1
    : (index + (["ArrowDown", "ArrowRight"].includes(event.key) ? 1 : -1) +
      tabs.length) % tabs.length;
  tabs[n].focus();
  selectView(tabs[n].dataset.view);
});
$("login-form").addEventListener("submit", async (event) => {
  const epoch = ++uiEpoch;
  event.preventDefault();
  $("sign-in").disabled = true;
  status("login-status", "正在登录…");
  try {
    await session.signIn($("email").value.trim(), $("password").value);
    if (epoch !== uiEpoch) return;
    if (session.needsEnrollment || session.needsMFA) {
      $("login-form").hidden = true;
      if (session.needsEnrollment) {
        const enrollment = await session.enrollMFA();
        if (epoch !== uiEpoch) return;
        $("mfa-qr").src = enrollment.qrImageURL;
        $("mfa-setup").hidden = false;
      }
      $("mfa-form").hidden = false;
      status("login-status", "");
      $("mfa-code").focus();
    } else await loadData(true);
  } catch (error) {
    if (epoch !== uiEpoch) return;
    await session.signOut();
    if (epoch !== uiEpoch) return;
    resetLogin();
    status("login-status", errorMessage(error), true);
  } finally {
    if (epoch === uiEpoch) {
      $("password").value = "";
      $("sign-in").disabled = false;
    }
  }
});
$("mfa-form").addEventListener("submit", async (event) => {
  event.preventDefault();
  const epoch = uiEpoch;
  const button = $("mfa-form").querySelector("[type=submit]");
  button.disabled = true;
  try {
    await session.verifyMFA($("mfa-code").value.trim());
    if (epoch !== uiEpoch) return;
    $("mfa-setup").hidden = true;
    $("mfa-qr").removeAttribute("src");
    await loadData(true);
  } catch (error) {
    if (epoch !== uiEpoch) return;
    status("login-status", errorMessage(error), true);
  } finally {
    if (epoch === uiEpoch) {
      button.disabled = false;
      $("mfa-code").value = "";
    }
  }
});
async function logout() {
  uiEpoch++;
  loading = false;
  const pending = session.signOut();
  resetLogin();
  status("login-status", "已退出登录");
  await pending;
}
$("sign-out").addEventListener("click", logout);
$("cancel-mfa").addEventListener("click", logout);
try {
  if (!validateConfig(config).ready) throw new Error("not_configured");
  session = new AdminSession(config);
} catch {
  $("login-form").hidden = true;
  status("login-status", "统计后台尚未配置。", true);
}
