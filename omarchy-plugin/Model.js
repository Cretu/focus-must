// Pure helpers for io.github.cretu.focus-must (no Qt/Quickshell state).

var MIN_SESSION_DURATION_SECS = 10;
var MAX_BREAK_MINUTES = 480;
var MAX_FOCUS_MINUTES = 480;
var APP_RANKING_LIMIT = 8;
var TEMP_ALLOW_SECONDS = 120;
var NOTIFY_THROTTLE_SECS = 20;

// System/compositor auth & portal helpers that should never be blocked during focus.
// Note: Omarchy user apps/terminals (org.omarchy.terminal, org.omarchy.pi, etc.)
// also use the org.omarchy.* prefix, so they must remain controllable by the whitelist.
var SYSTEM_ALLOWED_PREFIXES = [
  "xdg-desktop-portal",
  "polkit"
];

var SYSTEM_ALLOWED_EXACT = [
  "quickshell",
  "omarchy",
  "gcr-prompter",
  "pinentry",
  "pinentry-qt",
  "pinentry-gnome3"
];

function sanitizePlainText(value, maxLength) {
  var limit = maxLength > 0 ? maxLength : 240;
  var text = String(value === undefined || value === null ? "" : value);
  // Neutralize HTML/QML rich-text markup shapes before passing to any shared
  // component whose internal Text format is outside plugin control.
  text = text.replace(/[\u0000-\u001f\u007f]/g, " ");
  text = text.replace(/<[^>]*>/g, "");
  text = text.replace(/</g, "\u2039").replace(/>/g, "\u203a");
  text = text.replace(/\s+/g, " ").trim();
  if (text.length > limit) return text.slice(0, limit - 1) + "…";
  return text;
}

function normalizeAppId(appId) {
  return String(appId || "").trim().toLowerCase();
}

function isAlwaysAllowedAppId(appId) {
  var norm = normalizeAppId(appId);
  if (!norm) return true;
  if (SYSTEM_ALLOWED_EXACT.indexOf(norm) >= 0) return true;
  for (var i = 0; i < SYSTEM_ALLOWED_PREFIXES.length; i++) {
    if (norm.indexOf(SYSTEM_ALLOWED_PREFIXES[i]) === 0) return true;
  }
  return false;
}

function listContainsAppId(list, appId) {
  var target = normalizeAppId(appId);
  if (!target || !Array.isArray(list)) return false;
  for (var i = 0; i < list.length; i++) {
    if (normalizeAppId(list[i]) === target) return true;
  }
  return false;
}

function isAppAllowed(appId, opts) {
  var o = opts || {};
  if (o.paused) return true;
  if (o.isOnBreak) return true;
  if (o.blockDistractions === false) return true;
  if (!o.isFocusing) return true;
  if (isAlwaysAllowedAppId(appId)) return true;
  if (listContainsAppId(o.defaultWhitelist, appId)) return true;
  if (listContainsAppId(o.sessionWhitelist, appId)) return true;

  var key = normalizeAppId(appId);
  var nowSecs = Number(o.nowSecs || 0);
  var tempAllows = o.tempAllows || {};
  if (key && Number(tempAllows[key] || 0) > nowSecs) return true;

  return false;
}

function pad2(n) {
  var v = Math.max(0, Math.floor(Number(n) || 0));
  return v < 10 ? "0" + v : String(v);
}

function formatDurationClock(totalSecs) {
  var total = Math.max(0, Math.floor(Number(totalSecs) || 0));
  var hours = Math.floor(total / 3600);
  var mins = Math.floor((total % 3600) / 60);
  var secs = total % 60;
  if (hours > 0) return pad2(hours) + ":" + pad2(mins) + ":" + pad2(secs);
  return pad2(mins) + ":" + pad2(secs);
}

function formatTimeOfDay(unixSecs, localeObj) {
  var d = new Date(Number(unixSecs || 0) * 1000);
  if (localeObj && typeof d.toLocaleTimeString === "function") {
    return d.toLocaleTimeString(localeObj, "HH:mm:ss");
  }
  return pad2(d.getHours()) + ":" + pad2(d.getMinutes()) + ":" + pad2(d.getSeconds());
}

function formatHourRange(hour) {
  var startHour = ((Math.floor(Number(hour) || 0) % 24) + 24) % 24;
  var endHour = (startHour + 1) % 24;
  return pad2(startHour) + ":00~" + pad2(endHour) + ":00";
}

function filterHistory(items, tab) {
  var list = Array.isArray(items) ? items : [];
  if (!tab || tab === "all") return list;
  var out = [];
  for (var i = 0; i < list.length; i++) {
    if (list[i] && list[i].session_type === tab) out.push(list[i]);
  }
  return out;
}

function dayKeyForDate(d) {
  return d.getFullYear() + "-" + pad2(d.getMonth() + 1) + "-" + pad2(d.getDate());
}

function groupHistoryByDay(items, todayLabel, yesterdayLabel, formatLocaleObj, nowDate) {
  var list = Array.isArray(items) ? items : [];
  var now = nowDate || new Date();
  var todayStart = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime();
  var groups = [];
  var indexByKey = {};

  for (var i = 0; i < list.length; i++) {
    var session = list[i];
    if (!session) continue;
    var d = new Date(Number(session.started_at || 0) * 1000);
    var key = dayKeyForDate(d);
    if (indexByKey[key] === undefined) {
      var itemStart = new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime();
      var diffDays = Math.round((todayStart - itemStart) / 86400000);
      var label;
      if (diffDays === 0) label = todayLabel || "Today";
      else if (diffDays === 1) label = yesterdayLabel || "Yesterday";
      else if (formatLocaleObj && typeof d.toLocaleDateString === "function") label = d.toLocaleDateString(formatLocaleObj);
      else label = key;
      indexByKey[key] = groups.length;
      groups.push({ dateKey: key, label: label, items: [] });
    }
    groups[indexByKey[key]].items.push(session);
  }
  return groups;
}

function recentTasksFromHistory(items, maxCount) {
  var limit = maxCount > 0 ? maxCount : 6;
  var list = Array.isArray(items) ? items : [];
  var sorted = list
    .filter(function(s) { return s && s.session_type === "focus" && String(s.task || "").trim().length > 0; })
    .slice()
    .sort(function(a, b) { return Number(b.started_at || 0) - Number(a.started_at || 0); });
  var seen = {};
  var out = [];
  for (var i = 0; i < sorted.length && out.length < limit; i++) {
    var task = String(sorted[i].task || "").trim();
    if (!seen[task]) {
      seen[task] = true;
      out.push(task);
    }
  }
  return out;
}

function parseMinutesInput(raw, maxMinutes) {
  var cap = maxMinutes > 0 ? maxMinutes : MAX_BREAK_MINUTES;
  var trimmed = String(raw || "").trim();
  if (!/^\d+$/.test(trimmed)) return 0;
  var num = parseInt(trimmed, 10);
  if (!isFinite(num) || num < 1) return 0;
  return Math.min(cap, num);
}

function toggleArrayItem(arr, item) {
  var list = Array.isArray(arr) ? arr.slice() : [];
  var target = normalizeAppId(item);
  var next = [];
  var found = false;
  for (var i = 0; i < list.length; i++) {
    if (normalizeAppId(list[i]) === target) {
      found = true;
    } else {
      next.push(list[i]);
    }
  }
  if (!found && String(item || "").trim() !== "") next.push(String(item).trim());
  return next;
}

// Focus length in minutes; 0 means an open-ended session.
function clampFocusMinutes(raw) {
  var num = Math.floor(Number(raw) || 0);
  if (!isFinite(num) || num < 0) return 0;
  return Math.min(MAX_FOCUS_MINUTES, num);
}

// Turns raw { app_id, seconds } rows into a ranked list with shares of the total.
// Rows for the same app are merged, so callers may pass per-session rows directly.
function rankAppUsage(entries, limit) {
  var max = limit > 0 ? limit : APP_RANKING_LIMIT;
  var list = Array.isArray(entries) ? entries : [];
  var byApp = {};
  var order = [];
  var total = 0;
  for (var i = 0; i < list.length; i++) {
    var entry = list[i];
    if (!entry) continue;
    var appId = String(entry.app_id !== undefined ? entry.app_id : (entry.appId || "")).trim();
    var secs = Math.max(0, Math.floor(Number(
      entry.seconds !== undefined ? entry.seconds : (entry.total_secs || 0)
    ) || 0));
    if (!appId || secs <= 0) continue;
    var key = normalizeAppId(appId);
    if (!byApp[key]) {
      byApp[key] = { appId: appId, seconds: 0 };
      order.push(key);
    }
    byApp[key].seconds += secs;
    total += secs;
  }
  var cleaned = [];
  for (var k = 0; k < order.length; k++) cleaned.push(byApp[order[k]]);
  cleaned.sort(function(a, b) {
    if (b.seconds !== a.seconds) return b.seconds - a.seconds;
    return a.appId < b.appId ? -1 : (a.appId > b.appId ? 1 : 0);
  });
  var out = [];
  for (var j = 0; j < cleaned.length && out.length < max; j++) {
    out.push({
      appId: cleaned[j].appId,
      seconds: cleaned[j].seconds,
      share: total > 0 ? cleaned[j].seconds / total : 0
    });
  }
  return { items: out, totalSeconds: total };
}

function normalizeHexAddress(addr) {
  var s = String(addr || "").trim().toLowerCase();
  if (!s) return "";
  if (s.indexOf("0x") !== 0) s = "0x" + s;
  return /^0x[0-9a-f]+$/.test(s) ? s : "";
}

// Hyprland socket2 `openwindow` payload: ADDRESS,WORKSPACENAME,CLASS,TITLE
function parseOpenWindowEvent(data) {
  var raw = String(data || "");
  if (!raw) return null;
  var first = raw.indexOf(",");
  if (first < 0) return null;
  var second = raw.indexOf(",", first + 1);
  if (second < 0) return null;
  var third = raw.indexOf(",", second + 1);
  if (third < 0) return null;
  return {
    address: normalizeHexAddress(raw.slice(0, first)),
    workspaceName: raw.slice(first + 1, second).trim(),
    appClass: raw.slice(second + 1, third).trim(),
    title: raw.slice(third + 1)
  };
}

// Returns foreground non-whitelisted windows visible on a specific monitor.
// `monitorState`: { activeWorkspaceId, activeWorkspaceName, specialWorkspaceName }
// `toplevels`: [{ address, appId, workspaceId, workspaceName, mapped, hidden }]
function computeMonitorBlockedItems(monitorState, toplevels, allowOpts, closingAddresses, nowMs) {
  if (!monitorState || !Array.isArray(toplevels)) return [];
  var specialName = String(monitorState.specialWorkspaceName || "");
  var activeWsId = Number(monitorState.activeWorkspaceId || -1);
  var activeWsName = String(monitorState.activeWorkspaceName || "");
  var hasSpecial = specialName !== "";
  var hasActiveWs = activeWsId >= 1 || (activeWsName !== "" && activeWsName !== "special:minimized");
  if (!hasSpecial && !hasActiveWs) return [];

  var closing = closingAddresses || {};
  var now = Number(nowMs || 0);
  var out = [];
  for (var i = 0; i < toplevels.length; i++) {
    var t = toplevels[i];
    if (!t) continue;
    if (t.mapped === false || t.hidden === true) continue;
    var appId = String(t.appId || "").trim();
    if (!appId) continue;
    var addr = normalizeHexAddress(t.address);
    if (addr && closing[addr] && (now - Number(closing[addr])) < 1500) continue;

    var wsName = String(t.workspaceName || "");
    var wsId = Number(t.workspaceId || -1);

    // Only ignore special:minimized when that special workspace is closed on this monitor.
    if (wsName === "special:minimized" && specialName !== "special:minimized") continue;

    var visibleInSpecial = hasSpecial && wsName === specialName;
    var visibleInActive = hasActiveWs
      && wsName !== "special:minimized"
      && ((activeWsId >= 1 && wsId === activeWsId) || (activeWsName !== "" && wsName === activeWsName));
    if (!visibleInSpecial && !visibleInActive) continue;

    if (!isAppAllowed(appId, allowOpts)) {
      out.push({
        address: addr,
        appId: appId,
        workspaceId: wsId,
        workspaceName: wsName
      });
    }
  }
  return out;
}
