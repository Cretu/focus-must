import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const modelSource = fs.readFileSync(path.join(__dirname, "..", "Model.js"), "utf8");

const sandbox = {};
vm.createContext(sandbox);
vm.runInContext(modelSource, sandbox);

const M = sandbox;

// 1. Markup neutralization regression tests (UI safety)
assert.equal(
  M.sanitizePlainText('<img src="https://example.invalid/tracker">Hello'),
  "Hello",
  "strips HTML/rich-text img tags"
);
assert.equal(
  M.sanitizePlainText("Task <b>urgent</b> & <script>alert(1)</script>"),
  "Task urgent & alert(1)"
);
assert.equal(
  M.sanitizePlainText("Left < Right"),
  "Left \u2039 Right",
  "neutralizes stray angle brackets"
);
assert.equal(
  M.sanitizePlainText("Line1\nLine2\t\x00End"),
  "Line1 Line2 End",
  "strips control characters"
);
assert.equal(
  M.sanitizePlainText("A".repeat(20), 10),
  "AAAAAAAAA…",
  "truncates to maxLength"
);

// 2. App whitelist & blocking logic
assert.equal(M.isAlwaysAllowedAppId(""), true);
assert.equal(M.isAlwaysAllowedAppId("quickshell"), true);
assert.equal(M.isAlwaysAllowedAppId("polkit-gnome-authentication-agent-1"), true);
assert.equal(M.isAlwaysAllowedAppId("xdg-desktop-portal-gtk"), true);
assert.equal(M.isAlwaysAllowedAppId("org.omarchy.terminal"), false, "Omarchy user terminal must be whitelist-controllable");
assert.equal(M.isAlwaysAllowedAppId("org.omarchy.pi"), false, "Omarchy agent apps must be whitelist-controllable");
assert.equal(M.isAlwaysAllowedAppId("google-chrome"), false);

const focusOpts = {
  isFocusing: true,
  paused: false,
  isOnBreak: false,
  blockDistractions: true,
  defaultWhitelist: ["foot"],
  sessionWhitelist: ["code"],
  tempAllows: { "slack": 2000 },
  nowSecs: 1500
};

assert.equal(M.isAppAllowed("FOOT", focusOpts), true, "case-insensitive default whitelist");
assert.equal(M.isAppAllowed("code", focusOpts), true, "session whitelist");
assert.equal(M.isAppAllowed("Slack", focusOpts), true, "active temp allow");
assert.equal(M.isAppAllowed("Slack", { ...focusOpts, nowSecs: 2001 }), false, "expired temp allow");
assert.equal(M.isAppAllowed("discord", focusOpts), false, "non-whitelisted app blocked");
assert.equal(M.isAppAllowed("discord", { ...focusOpts, paused: true }), true, "paused allows all");
assert.equal(M.isAppAllowed("discord", { ...focusOpts, isOnBreak: true }), true, "break allows all");
assert.equal(M.isAppAllowed("discord", { ...focusOpts, blockDistractions: false }), true, "disabled blocking allows all");

// 3. Formatting & helpers
assert.equal(M.formatDurationClock(0), "00:00");
assert.equal(M.formatDurationClock(65), "01:05");
assert.equal(M.formatDurationClock(3661), "01:01:01");
assert.equal(M.formatHourRange(9), "09:00~10:00");
assert.equal(M.formatHourRange(23), "23:00~00:00");

// 4. History grouping, filtering & recent tasks
const now = new Date(2026, 11, 5, 18, 0, 0);
const todayTs = Math.floor(new Date(2026, 11, 5, 10, 0, 0).getTime() / 1000);
const yestTs = Math.floor(new Date(2026, 11, 4, 15, 0, 0).getTime() / 1000);
const sessions = [
  { session_type: "focus", started_at: todayTs, ended_at: todayTs + 600, duration_secs: 600, task: "Write plugin" },
  { session_type: "break", started_at: todayTs - 300, ended_at: todayTs, duration_secs: 300, task: "" },
  { session_type: "focus", started_at: yestTs, ended_at: yestTs + 900, duration_secs: 900, task: "Write plugin" },
  { session_type: "focus", started_at: yestTs - 1000, ended_at: yestTs - 400, duration_secs: 600, task: "Review PR" }
];

assert.equal(M.filterHistory(sessions, "all").length, 4);
assert.equal(M.filterHistory(sessions, "focus").length, 3);
assert.equal(M.filterHistory(sessions, "break").length, 1);

const groups = M.groupHistoryByDay(sessions, "Today", "Yesterday", null, now);
assert.equal(groups.length, 2);
assert.equal(groups[0].label, "Today");
assert.equal(groups[0].items.length, 2);
assert.equal(groups[1].label, "Yesterday");

assert.deepEqual(Array.from(M.recentTasksFromHistory(sessions, 6)), ["Write plugin", "Review PR"]);

// 5. Input parsing & array toggling
assert.equal(M.parseMinutesInput("25", 480), 25);
assert.equal(M.parseMinutesInput("999", 480), 480);
assert.equal(M.parseMinutesInput("abc", 480), 0);
assert.equal(M.parseMinutesInput("0", 480), 0);
assert.deepEqual(Array.from(M.toggleArrayItem(["foot"], "code")), ["foot", "code"]);
assert.deepEqual(Array.from(M.toggleArrayItem(["foot", "code"], "FOOT")), ["code"]);

// 6. Hyprland address & openwindow event parsing
assert.equal(M.normalizeHexAddress("5602842CE820"), "0x5602842ce820");
assert.equal(M.normalizeHexAddress("0xAbCd"), "0xabcd");
assert.equal(M.normalizeHexAddress("not-hex"), "");

const parsedWin = M.parseOpenWindowEvent("5602842ce820,11,google-chrome,Docs, Q&A - Google Chrome");
assert.equal(parsedWin.address, "0x5602842ce820");
assert.equal(parsedWin.workspaceName, "11");
assert.equal(parsedWin.appClass, "google-chrome");
assert.equal(parsedWin.title, "Docs, Q&A - Google Chrome");
assert.equal(M.parseOpenWindowEvent("malformed"), null);

// 7. Multi-monitor foreground blocked detection
const toplevels = [
  { address: "0x1", appId: "foot", workspaceId: 1, workspaceName: "1" },
  { address: "0x2", appId: "google-chrome", workspaceId: 11, workspaceName: "11" },
  { address: "0x3", appId: "discord", workspaceId: -98, workspaceName: "special:minimized" },
  { address: "0x4", appId: "spotify", workspaceId: -99, workspaceName: "special:scratchpad" },
  { address: "0x5", appId: "steam", workspaceId: 11, workspaceName: "11" }
];
const mon1Blocked = M.computeMonitorBlockedItems(
  { activeWorkspaceId: 1, specialWorkspaceName: "" },
  toplevels,
  focusOpts,
  {},
  5000
);
assert.equal(mon1Blocked.length, 0, "monitor 1 with foot only is unobstructed");

const mon2Blocked = M.computeMonitorBlockedItems(
  { activeWorkspaceId: 11, specialWorkspaceName: "" },
  toplevels,
  focusOpts,
  { "0x5": 4500 },
  5000
);
assert.equal(mon2Blocked.length, 1, "monitor 2 catches chrome, skips closing steam");
assert.equal(mon2Blocked[0].appId, "google-chrome");

const specialOverlayBlocked = M.computeMonitorBlockedItems(
  { activeWorkspaceId: 1, specialWorkspaceName: "special:scratchpad" },
  toplevels,
  focusOpts,
  {},
  5000
);
assert.equal(specialOverlayBlocked.length, 1, "special workspace covering monitor detects spotify");
assert.equal(specialOverlayBlocked[0].appId, "spotify");

const minimizedOpenBlocked = M.computeMonitorBlockedItems(
  { activeWorkspaceId: 1, specialWorkspaceName: "special:minimized" },
  toplevels,
  focusOpts,
  {},
  5000
);
assert.equal(minimizedOpenBlocked.length, 1, "visible special:minimized workspace catches discord");
assert.equal(minimizedOpenBlocked[0].appId, "discord");

const underlayBlocked = M.computeMonitorBlockedItems(
  { activeWorkspaceId: 11, specialWorkspaceName: "special:empty" },
  toplevels,
  { ...focusOpts, sessionWhitelist: ["code", "steam"] },
  {},
  5000
);
assert.equal(underlayBlocked.length, 1, "active normal workspace behind special workspace is still checked");
assert.equal(underlayBlocked[0].appId, "google-chrome");


// 6. Focus length clamping and app usage ranking
assert.equal(M.clampFocusMinutes(0), 0);
assert.equal(M.clampFocusMinutes(45), 45);
assert.equal(M.clampFocusMinutes("30"), 30);
assert.equal(M.clampFocusMinutes(-5), 0);
assert.equal(M.clampFocusMinutes(9999), 480);
assert.equal(M.clampFocusMinutes("abc"), 0);

const ranked = M.rankAppUsage(
  [
    { app_id: "code", seconds: 600 },
    { app_id: "chrome", seconds: 1200 },
    { app_id: "code", seconds: 300 },
    { app_id: "zero", seconds: 0 },
    { app_id: "", seconds: 50 },
    null,
  ],
  5
);
assert.equal(ranked.totalSeconds, 2100, "totals sum valid rows only");
assert.equal(
  JSON.stringify(ranked.items.map((i) => i.appId)),
  JSON.stringify(["chrome", "code"]),
  "sorted by seconds desc, duplicates merged"
);
assert.equal(ranked.items[0].seconds, 1200);
assert.equal(ranked.items[1].seconds, 900, "same app rows are merged");
assert.ok(Math.abs(ranked.items[0].share - 1200 / 2100) < 1e-9, "share is relative to total");
assert.ok(Math.abs(ranked.items[1].share - 900 / 2100) < 1e-9);

const limited = M.rankAppUsage([{ app_id: "a", seconds: 10 }, { app_id: "b", seconds: 20 }], 1);
assert.equal(limited.items.length, 1, "limit is respected");
assert.equal(limited.items[0].appId, "b");
assert.equal(limited.totalSeconds, 30, "total covers all rows, not just the limited ones");

assert.equal(JSON.stringify(M.rankAppUsage([], 8)), JSON.stringify({ items: [], totalSeconds: 0 }));
assert.equal(JSON.stringify(M.rankAppUsage(null, 8)), JSON.stringify({ items: [], totalSeconds: 0 }));

console.log("test_model.mjs: all assertions passed");
