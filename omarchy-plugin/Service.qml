import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

Item {
  id: root

  readonly property string pluginId: "io.github.cretu.focus-must"
  property string omarchyPath: Quickshell.env("OMARCHY_PATH")
  property var shell: null
  property var manifest: null
  property var barWidgetRegistry: null
  property var pluginRegistry: null

  readonly property string storageScript: decodeURIComponent(String(Qt.resolvedUrl("storage.py")).replace(/^file:\/\//, ""))

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  // ---- Authoritative session & settings state -----------------------------
  property int focusStartedAt: 0
  property bool paused: false
  property int pausedAt: 0
  property int freeActivityStartedAt: 0
  property int freeActivityEndAt: 0
  property string taskDescription: ""
  property var sessionWhitelist: []
  property var defaultWhitelist: []
  property int focusGoalMinutes: 0
  property bool soundAlerts: true
  property bool blockDistractions: true
  property bool allowTempPass: true
  property bool allowPause: true
  // Default focus length used when a session starts without an explicit one.
  property int focusDurationMinutes: 0
  property bool allowEarlyEnd: true
  property int remindersFired: 0
  // Length this session was started with; 0 means open-ended.
  property int focusTargetMinutes: 0
  // normalizedAppId -> seconds of foreground time during the running session.
  property var _usageByApp: ({})

  property bool breakReminderVisible: false
  property int breakReminderFiredMinutes: 0

  // Map: normalizedAppId -> expiry unix secs
  property var tempAllows: ({})
  // Throttle notifications: normalizedAppId -> ms timestamp
  property var _lastNotifyByApp: ({})
  // Window addresses present before focus started (or allowed on creation),
  // so pre-existing foreground apps get shielded rather than force-closed,
  // while newly opened unsupported windows are blocked immediately.
  property var _knownWindowAddresses: ({})
  // Newly opened unsupported window addresses currently being closed.
  property var _closingAddresses: ({})
  // Track last non-self active appId for Settings diagnostics
  property string lastFrontmost: ""
  // Current active/focused monitor name (for keyboard focus priming on shield)
  property string activeMonitorName: ""
  // Reactive tick bumped whenever Hyprland monitor/workspace/toplevel state changes
  property int hyprRevision: 0
  // Bumped when a blocked window receives focus so its monitor shield primes keyboard focus
  property int shieldFocusPrimeTick: 0

  property int nowSecs: Math.floor(Date.now() / 1000)

  readonly property bool isFocusing: focusStartedAt > 0
  readonly property bool isPaused: focusStartedAt > 0 && paused
  readonly property bool isOnBreak: freeActivityEndAt > 0
  readonly property int elapsedSecs: isFocusing
    ? Math.max(0, (paused && pausedAt > 0 ? pausedAt : nowSecs) - focusStartedAt)
    : 0
  readonly property int breakRemainingSecs: isOnBreak
    ? Math.max(0, freeActivityEndAt - nowSecs)
    : 0
  readonly property int focusTargetSecs: focusTargetMinutes * 60
  readonly property int focusRemainingSecs: isFocusing && focusTargetMinutes > 0
    ? Math.max(0, focusTargetSecs - elapsedSecs)
    : 0
  readonly property bool canPause: isFocusing && !paused && allowPause
  // Early ending is only locked while a target length is still ahead of the user.
  readonly property bool earlyEndLocked: isFocusing
    && !allowEarlyEnd
    && focusTargetMinutes > 0
    && elapsedSecs < focusTargetSecs

  // ---- History & Analytics ------------------------------------------------
  property var historyItems: []
  property bool historyHasMore: false
  property bool historyLoading: false
  property var analyticsData: ({
    summary: {
      total_focus_secs: 0,
      total_break_secs: 0,
      total_sessions: 0,
      focus_sessions: 0,
      break_sessions: 0
    },
    daily_trend: [],
    focus_hour_distribution: [],
    app_ranking: { items: [], total_seconds: 0 }
  })
  readonly property var recentTasks: Model.recentTasksFromHistory(historyItems, 6)

  // ---- Running Apps -------------------------------------------------------
  property var runningApps: []
  property bool loaded: false
  property string lastError: ""

  // True when the saved session could not be restored. Every session write is
  // refused while it holds, so an existing session on disk is never overwritten.
  property bool sessionRestoreBlocked: false

  // ---- Bar placement ------------------------------------------------------
  // Section of the bar this widget currently sits in ("" when not placed).
  property string barSection: ""
  readonly property var barSections: ["left", "centerBegin", "center", "centerEnd", "right", "tray"]

  // ---- Storage Process Queue ----------------------------------------------
  property var _writeQueue: []
  property string _activeWriteStdout: ""
  property string _activeWriteStderr: ""
  property string _activeWriteCmd: ""
  property string _loadStdout: ""
  property string _loadStderr: ""
  property string _pageStdout: ""
  property string _pageStderr: ""

  function _enqueueStorageWrite(cmd, payloadObj) {
    _writeQueue = _writeQueue.concat([{ cmd: cmd, json: JSON.stringify(payloadObj || {}) }])
    _pumpWriteQueue()
  }

  function _pumpWriteQueue() {
    if (writeProcess.running || _writeQueue.length === 0) return
    var next = _writeQueue[0]
    _writeQueue = _writeQueue.slice(1)
    _activeWriteCmd = next.cmd
    _activeWriteStdout = ""
    _activeWriteStderr = ""
    writeProcess.command = [
      "bash", "-c",
      'printf %s "$2" | python3 "$1" "$3"',
      "focusmust-write",
      root.storageScript,
      next.json,
      next.cmd
    ]
    writeProcess.running = true
  }

  function _persistSessionState() {
    if (root.sessionRestoreBlocked) return
    _enqueueStorageWrite("save-session", {
      focus_started_at: root.focusStartedAt,
      paused: root.paused,
      paused_at: root.pausedAt,
      free_activity_started_at: root.freeActivityStartedAt,
      free_activity_end_at: root.freeActivityEndAt,
      task_description: root.taskDescription,
      session_whitelist: root.sessionWhitelist,
      reminders_fired: root.remindersFired,
      focus_target_minutes: root.focusTargetMinutes
    })
  }

  // Foreground time per app, flushed once the session it belongs to is recorded.
  function _flushUsage(sessionStartedAt) {
    if (root.sessionRestoreBlocked) return
    var entries = []
    for (var key in root._usageByApp) {
      var secs = Math.max(0, Math.floor(Number(root._usageByApp[key]) || 0))
      if (secs > 0) entries.push({ app_id: key, seconds: secs })
    }
    root._usageByApp = ({})
    if (entries.length === 0 || sessionStartedAt <= 0) return
    _enqueueStorageWrite("append-usage", {
      session_started_at: sessionStartedAt,
      entries: entries
    })
  }

  // One tick of foreground time for the app the user is actually working in.
  function _trackActiveAppUsage() {
    var appId = ""
    var activeWl = ToplevelManager.activeToplevel
    if (activeWl && activeWl.appId) appId = String(activeWl.appId).trim()
    if (!appId) {
      var info = _extractToplevelInfo(Hyprland.activeToplevel)
      if (info) appId = info.appId
    }
    // The shell and portal helpers are not "apps the user chose to use".
    if (!appId || Model.isAlwaysAllowedAppId(appId)) return
    var key = Model.normalizeAppId(appId)
    if (!key) return
    var next = Object.assign({}, root._usageByApp)
    next[key] = Math.max(0, Math.floor(Number(next[key]) || 0)) + 1
    root._usageByApp = next
  }

  function _appendCompletedSession(sessionType, startedAt, endedAt, durationSecs, task, whitelist) {
    if (root.sessionRestoreBlocked) return
    if (durationSecs < Model.MIN_SESSION_DURATION_SECS) return
    _enqueueStorageWrite("append-session", {
      session_type: sessionType,
      started_at: startedAt,
      ended_at: endedAt,
      duration_secs: durationSecs,
      task: task || "",
      whitelist: whitelist || []
    })
  }

  function loadInitial() {
    if (loadProcess.running) return
    root.sessionRestoreBlocked = true
    _loadStdout = ""
    _loadStderr = ""
    loadProcess.command = ["python3", root.storageScript, "load"]
    loadProcess.running = true
  }

  function loadMoreHistory() {
    if (pageProcess.running || !root.historyHasMore || root.historyLoading) return
    root.historyLoading = true
    _pageStdout = ""
    _pageStderr = ""
    pageProcess.command = [
      "python3", root.storageScript, "history-page",
      String(root.historyItems.length), "50"
    ]
    pageProcess.running = true
  }

  // ---- Sound & Notifications ----------------------------------------------
  function playAlertSound() {
    Util.execArgv([
      "bash", "-c",
      'if command -v paplay >/dev/null 2>&1 && [[ -f /usr/share/sounds/freedesktop/stereo/complete.oga ]]; then paplay /usr/share/sounds/freedesktop/stereo/complete.oga; elif command -v pw-play >/dev/null 2>&1 && [[ -f /usr/share/sounds/freedesktop/stereo/complete.oga ]]; then pw-play /usr/share/sounds/freedesktop/stereo/complete.oga; elif command -v paplay >/dev/null 2>&1 && [[ -f /usr/share/sounds/freedesktop/stereo/bell.oga ]]; then paplay /usr/share/sounds/freedesktop/stereo/bell.oga; fi'
    ])
  }

  function playBlockSound() {
    Util.execArgv([
      "bash", "-c",
      'if command -v paplay >/dev/null 2>&1 && [[ -f /usr/share/sounds/freedesktop/stereo/dialog-warning.oga ]]; then paplay /usr/share/sounds/freedesktop/stereo/dialog-warning.oga; elif command -v pw-play >/dev/null 2>&1 && [[ -f /usr/share/sounds/freedesktop/stereo/dialog-warning.oga ]]; then pw-play /usr/share/sounds/freedesktop/stereo/dialog-warning.oga; fi'
    ])
  }

  function sendNotification(title, body, appIdForTempAllow, isTransient, urgency) {
    var bin = root.omarchyPath ? (root.omarchyPath + "/bin/omarchy-notification-send") : "omarchy-notification-send"
    var safeTitle = Model.sanitizePlainText(title, 120)
    var safeBody = Model.sanitizePlainText(body, 220)
    var args = [bin, "--app-name", "Focus Must", "-g", "󰕥", "-u", urgency || "normal"]
    if (isTransient) args.push("--transient")
    args.push(safeTitle)
    args.push(safeBody)
    if (root.allowTempPass && appIdForTempAllow && String(appIdForTempAllow).trim() !== "") {
      args = args.concat([
        "--action", strings.t("notify.tempAllowAction"),
        "omarchy-shell", "io.github.cretu.focus-must", "tempAllow",
        "--with", String(appIdForTempAllow).trim()
      ])
    }
    Util.execArgv(args)
  }

  function testSound() {
    playAlertSound()
  }

  function testNotification() {
    sendNotification(strings.t("plugin.title"), strings.t("notify.testBody"), "", false, "low")
  }

  // ---- App Discovery & Whitelist Helpers ----------------------------------
  function resolveAppInfo(appId) {
    var id = String(appId || "").trim()
    var entry = id ? DesktopEntries.heuristicLookup(id) : null
    var name = entry && entry.name ? String(entry.name) : id
    var iconUrl = ""
    if (entry && entry.icon) {
      var resolved = Quickshell.iconPath(String(entry.icon), true)
      if (resolved && resolved.length > 0) iconUrl = resolved
    }
    return {
      appId: id,
      name: Model.sanitizePlainText(name, 80) || id,
      icon: iconUrl,
      windowCount: 0
    }
  }

  function _extractToplevelInfo(t) {
    if (!t) return null
    var ipc = t.lastIpcObject || ({})
    var wl = t.wayland || null
    var appId = String((wl && wl.appId) ? wl.appId : (ipc.class || ipc.initialClass || "")).trim()
    if (!appId) return null
    var ws = t.workspace || ipc.workspace || null
    var wsId = ws && ws.id !== undefined ? Number(ws.id) : -1
    var wsName = ws && ws.name ? String(ws.name) : ""
    return {
      address: Model.normalizeHexAddress(t.address || ipc.address),
      appId: appId,
      workspaceId: wsId,
      workspaceName: wsName,
      mapped: ipc.mapped !== false,
      hidden: ipc.hidden === true
    }
  }

  function refreshRunningApps() {
    Hyprland.refreshToplevels()
    var toplevels = Hyprland.toplevels ? Hyprland.toplevels.values : []
    var byKey = {}
    var ordered = []
    for (var i = 0; i < toplevels.length; i++) {
      var parsed = _extractToplevelInfo(toplevels[i])
      if (!parsed || !parsed.appId || Model.isAlwaysAllowedAppId(parsed.appId)) continue
      var appId = parsed.appId
      var key = Model.normalizeAppId(appId)
      if (byKey[key]) {
        byKey[key].windowCount += 1
        continue
      }
      var info = resolveAppInfo(appId)
      info.windowCount = 1
      byKey[key] = info
      ordered.push(info)
    }
    ordered.sort(function(a, b) {
      return a.name.toLowerCase().localeCompare(b.name.toLowerCase())
    })
    root.runningApps = ordered
  }

  function snapshotKnownWindows() {
    Hyprland.refreshMonitors()
    Hyprland.refreshWorkspaces()
    Hyprland.refreshToplevels()
    var toplevels = Hyprland.toplevels ? Hyprland.toplevels.values : []
    var next = ({})
    for (var i = 0; i < toplevels.length; i++) {
      var t = toplevels[i]
      var ipc = t ? (t.lastIpcObject || ({})) : ({})
      var addr = Model.normalizeHexAddress(t ? (t.address || ipc.address) : "")
      if (addr) next[addr] = true
    }
    root._knownWindowAddresses = next
    root._closingAddresses = ({})
    root.hyprRevision++
  }

  // ---- Session Actions ----------------------------------------------------
  function _finalizeBreakSession(now) {
    if (root.freeActivityStartedAt > 0 && root.freeActivityEndAt > 0) {
      var dur = Math.max(0, now - root.freeActivityStartedAt)
      _appendCompletedSession("break", root.freeActivityStartedAt, now, dur, "", [])
    }
    root.freeActivityStartedAt = 0
    root.freeActivityEndAt = 0
  }

  function startFocus(task, whitelist, targetMinutes) {
    if (root.sessionRestoreBlocked) return false
    var cleanTask = Model.sanitizePlainText(task, 300)
    if (!cleanTask) return false
    var now = Math.floor(Date.now() / 1000)
    if (root.isOnBreak) _finalizeBreakSession(now)

    root.nowSecs = now
    root.sessionWhitelist = Array.isArray(whitelist) ? whitelist.slice() : root.defaultWhitelist.slice()
    root.taskDescription = cleanTask
    root.focusStartedAt = now
    root.paused = false
    root.pausedAt = 0
    root.remindersFired = 0
    root.breakReminderVisible = false
    root.tempAllows = ({})
    root.focusTargetMinutes = Model.clampFocusMinutes(
      targetMinutes !== undefined && targetMinutes !== null ? targetMinutes : root.focusDurationMinutes
    )
    root._usageByApp = ({})
    snapshotKnownWindows()
    _persistSessionState()
    if (root.shell) root.shell.hide("io.github.cretu.focus-must")
    hyprRefresh.restart()
    return true
  }

  function pauseFocus() {
    if (root.sessionRestoreBlocked) return false
    if (!root.isFocusing || root.paused || !root.allowPause) return false
    var now = Math.floor(Date.now() / 1000)
    root.nowSecs = now
    root.paused = true
    root.pausedAt = now
    root.hyprRevision++
    _persistSessionState()
    return true
  }

  function resumeFocus(whitelist) {
    if (root.sessionRestoreBlocked) return false
    if (!root.isFocusing || !root.paused) return false
    var now = Math.floor(Date.now() / 1000)
    if (Array.isArray(whitelist)) {
      root.sessionWhitelist = whitelist.slice()
    }
    if (root.pausedAt > 0) {
      var pausedFor = Math.max(0, now - root.pausedAt)
      root.focusStartedAt = root.focusStartedAt + pausedFor
    }
    root.nowSecs = now
    root.paused = false
    root.pausedAt = 0
    snapshotKnownWindows()
    _persistSessionState()
    if (root.shell) root.shell.hide("io.github.cretu.focus-must")
    hyprRefresh.restart()
    return true
  }

  // Records the running focus session (history + app usage) and clears its state.
  function _finalizeFocusSession(now) {
    var effectiveEnd = root.paused && root.pausedAt > 0 ? root.pausedAt : now
    var dur = Math.max(0, effectiveEnd - root.focusStartedAt)
    var startedAt = root.focusStartedAt
    _appendCompletedSession("focus", startedAt, effectiveEnd, dur, root.taskDescription, root.sessionWhitelist)
    // Usage belongs to recorded sessions only, so the ranking never counts time
    // from a session that was too short to reach history.
    if (dur >= Model.MIN_SESSION_DURATION_SECS) _flushUsage(startedAt)
    else root._usageByApp = ({})

    root.focusStartedAt = 0
    root.paused = false
    root.pausedAt = 0
    root.taskDescription = ""
    root.sessionWhitelist = []
    root.remindersFired = 0
    root.focusTargetMinutes = 0
    root.breakReminderVisible = false
    root.tempAllows = ({})
    root._knownWindowAddresses = ({})
    root._closingAddresses = ({})
  }

  // `force` is used by the automatic completion when the target length is reached.
  function endFocus(force) {
    if (root.sessionRestoreBlocked) return false
    if (!root.isFocusing) return false
    if (!force && root.earlyEndLocked) return false
    var now = Math.floor(Date.now() / 1000)
    _finalizeFocusSession(now)
    root.hyprRevision++
    _persistSessionState()
    return true
  }

  function _completeFocusTarget(now) {
    var minutes = root.focusTargetMinutes
    _finalizeFocusSession(now)
    root.hyprRevision++
    _persistSessionState()
    if (root.soundAlerts) root.playAlertSound()
    root.sendNotification(
      strings.t("notify.focusDoneTitle"),
      strings.t("notify.focusDoneBody").arg(Commons.I18n.formatNumber(minutes)),
      "",
      false,
      "normal"
    )
    if (root.shell) root.shell.summon("io.github.cretu.focus-must", "{}")
  }

  function startBreak(minutes) {
    if (root.sessionRestoreBlocked) return false
    var mins = Math.max(1, Math.min(Model.MAX_BREAK_MINUTES, Math.floor(Number(minutes) || 0)))
    if (!mins) return false
    var now = Math.floor(Date.now() / 1000)
    if (root.isFocusing) _finalizeFocusSession(now)

    root.nowSecs = now
    root.freeActivityStartedAt = now
    root.freeActivityEndAt = now + mins * 60
    root.hyprRevision++
    _persistSessionState()
    if (root.shell) root.shell.hide("io.github.cretu.focus-must")
    return true
  }

  function endBreak() {
    if (root.sessionRestoreBlocked) return false
    if (!root.isOnBreak) return false
    var now = Math.floor(Date.now() / 1000)
    _finalizeBreakSession(now)
    root.nowSecs = now
    _persistSessionState()
    return true
  }

  function dismissBreakReminder() {
    root.breakReminderVisible = false
    if (root.shell) root.shell.hide("io.github.cretu.focus-must")
  }

  function tempAllowApp(appId, seconds) {
    if (!root.allowTempPass) return false
    var key = Model.normalizeAppId(appId)
    if (!key) return false
    var dur = seconds > 0 ? seconds : Model.TEMP_ALLOW_SECONDS
    var next = Object.assign({}, root.tempAllows)
    next[key] = Math.floor(Date.now() / 1000) + dur
    root.tempAllows = next
    _restoreMinimizedByAppId(key)
    root.hyprRevision++
    return true
  }

  function tempAllowApps(appIds, seconds) {
    if (!root.allowTempPass || !Array.isArray(appIds) || appIds.length === 0) return false
    var dur = seconds > 0 ? seconds : Model.TEMP_ALLOW_SECONDS
    var expiry = Math.floor(Date.now() / 1000) + dur
    var next = Object.assign({}, root.tempAllows)
    var changed = false
    for (var i = 0; i < appIds.length; i++) {
      var key = Model.normalizeAppId(appIds[i])
      if (key) {
        next[key] = expiry
        changed = true
      }
    }
    if (!changed) return false
    root.tempAllows = next
    root.hyprRevision++
    return true
  }

  function _restoreMinimizedByAppId(normalizedAppId) {
    Hyprland.refreshToplevels()
    var monitor = Hyprland.focusedMonitor
    var targetWs = monitor && monitor.activeWorkspace ? monitor.activeWorkspace.id : -1
    if (!(targetWs >= 1)) return
    var toplevels = Hyprland.toplevels ? Hyprland.toplevels.values : []
    for (var i = 0; i < toplevels.length; i++) {
      var info = _extractToplevelInfo(toplevels[i])
      if (!info || info.workspaceName !== "special:minimized") continue
      if (Model.normalizeAppId(info.appId) !== normalizedAppId) continue
      var addr = info.address
      if (!addr) continue
      var target = "window = \"address:" + addr + "\""
      Hyprland.dispatch("hl.dsp.window.move({ workspace = \"" + targetWs + "\", " + target + " })")
      Hyprland.dispatch("hl.dsp.focus({ " + target + " })")
      break
    }
  }

  function saveSettings(opts) {
    var o = opts || ({})
    root.defaultWhitelist = Array.isArray(o.defaultWhitelist) ? o.defaultWhitelist.slice() : []
    root.focusGoalMinutes = Math.max(0, Math.min(180, Math.floor(Number(o.breakReminderMinutes) || 0)))
    root.soundAlerts = o.soundAlerts !== undefined ? !!o.soundAlerts : root.soundAlerts
    root.blockDistractions = o.blockDistractions !== undefined ? !!o.blockDistractions : root.blockDistractions
    root.allowTempPass = o.allowTempPass !== undefined ? !!o.allowTempPass : root.allowTempPass
    root.allowPause = o.allowPause !== undefined ? !!o.allowPause : root.allowPause
    root.allowEarlyEnd = o.allowEarlyEnd !== undefined ? !!o.allowEarlyEnd : root.allowEarlyEnd
    root.focusDurationMinutes = Model.clampFocusMinutes(
      o.focusDurationMinutes !== undefined ? o.focusDurationMinutes : root.focusDurationMinutes
    )
    if (!root.allowTempPass) {
      root.tempAllows = ({})
    }
    // Pausing is disabled while a session runs, so it cannot be undone mid-session.
    if (!root.allowPause && root.isFocusing && root.paused) {
      root.resumeFocus()
    }
    root.hyprRevision++
    _enqueueStorageWrite("save-settings", {
      default_whitelist: root.defaultWhitelist,
      break_reminder_minutes: root.focusGoalMinutes,
      sound_alerts: root.soundAlerts,
      block_distractions: root.blockDistractions,
      allow_temp_pass: root.allowTempPass,
      allow_pause: root.allowPause,
      focus_duration_minutes: root.focusDurationMinutes,
      allow_early_end: root.allowEarlyEnd
    })
  }

  // ---- Multi-Monitor Foreground & Launch Enforcement ----------------------
  function _currentAllowOpts(now) {
    return {
      isFocusing: root.isFocusing,
      paused: root.paused,
      isOnBreak: root.isOnBreak,
      blockDistractions: root.blockDistractions,
      defaultWhitelist: root.defaultWhitelist,
      sessionWhitelist: root.sessionWhitelist,
      tempAllows: root.tempAllows,
      nowSecs: now !== undefined ? now : Math.floor(Date.now() / 1000)
    }
  }

  function _monitorForScreenName(screenName) {
    var name = String(screenName || "")
    if (!name) return null
    var monitors = Hyprland.monitors ? Hyprland.monitors.values : []
    for (var i = 0; i < monitors.length; i++) {
      if (String(monitors[i].name || "") === name) return monitors[i]
    }
    return null
  }

  function blockedAppsOnScreen(screenName, _rev, force) {
    if (!force && (!root.isFocusing || root.paused || !root.blockDistractions)) return []
    var opts = force ? _debugAllowOpts() : _currentAllowOpts()
    return _blockedForScreen(screenName, opts)
  }

  function _debugAllowOpts() {
    return {
      isFocusing: true,
      paused: false,
      isOnBreak: false,
      blockDistractions: true,
      defaultWhitelist: root.defaultWhitelist,
      sessionWhitelist: root.sessionWhitelist,
      tempAllows: root.tempAllows,
      nowSecs: Math.floor(Date.now() / 1000)
    }
  }

  function _blockedForScreen(screenName, opts) {
    var monitor = _monitorForScreenName(screenName)
    if (!monitor) return []

    var ipcMon = monitor.lastIpcObject || ({})
    var special = ipcMon.specialWorkspace || null
    var specialName = special && special.name ? String(special.name) : ""
    var activeWs = monitor.activeWorkspace || ipcMon.activeWorkspace || null
    var activeWsId = activeWs && activeWs.id !== undefined ? Number(activeWs.id) : -1
    var activeWsName = activeWs && activeWs.name ? String(activeWs.name) : ""

    var toplevels = Hyprland.toplevels ? Hyprland.toplevels.values : []
    var normalized = []
    for (var i = 0; i < toplevels.length; i++) {
      var parsed = _extractToplevelInfo(toplevels[i])
      if (!parsed) continue
      normalized.push(parsed)
    }

    var blocked = Model.computeMonitorBlockedItems(
      {
        activeWorkspaceId: activeWsId,
        activeWorkspaceName: activeWsName,
        specialWorkspaceName: specialName
      },
      normalized,
      opts,
      root._closingAddresses,
      Date.now()
    )

    return blocked.map(function(item) {
      var info = resolveAppInfo(item.appId)
      return {
        address: item.address,
        appId: item.appId,
        name: info.name,
        icon: info.icon,
        workspaceId: item.workspaceId,
        workspaceName: item.workspaceName
      }
    })
  }

  // ---- Bar placement ------------------------------------------------------
  function _applyShellConfig(raw) {
    try {
      var cfg = JSON.parse(String(raw || "{}"))
      var layout = cfg && cfg.bar && cfg.bar.layout ? cfg.bar.layout : ({})
      for (var i = 0; i < root.barSections.length; i++) {
        var section = root.barSections[i]
        var arr = layout[section]
        if (!Array.isArray(arr)) continue
        for (var j = 0; j < arr.length; j++) {
          var entry = arr[j]
          if (entry && String(entry.id || "") === root.pluginId) {
            root.barSection = section
            return
          }
        }
      }
      root.barSection = ""
    } catch (e) {
      // A shell.json we cannot parse simply leaves the current section unknown.
    }
  }

  // Moves the widget with Omarchy's own bar command, so the layout stays authoritative.
  function setBarSection(section) {
    var target = String(section || "")
    if (root.barSections.indexOf(target) === -1) return false
    if (barMoveProcess.running) return false
    barMoveProcess.command = ["omarchy", "bar", "move", root.pluginId, "--section", target]
    barMoveProcess.running = true
    return true
  }

  FileView {
    id: shellConfigFile
    path: Quickshell.env("HOME") + "/.config/omarchy/shell.json"
    watchChanges: true
    printErrors: false
    onLoaded: root._applyShellConfig(text())
    onFileChanged: reload()
  }

  Process {
    id: barMoveProcess
    running: false
    command: []
    stderr: StdioCollector { id: barMoveStderr; waitForEnd: true }
    onExited: function(exitCode) {
      if (exitCode !== 0) {
        root.lastError = String(barMoveStderr.text || "Could not move the bar widget").trim()
      }
      shellConfigFile.reload()
    }
  }

  // Diagnostics snapshot: what the shield would cover right now, even while idle.
  function debugState() {
    var qsScreens = Quickshell.screens || []
    var screens = []
    for (var i = 0; i < qsScreens.length; i++) {
      var s = qsScreens[i]
      var name = s && s.name ? String(s.name) : ""
      var monitor = _monitorForScreenName(name)
      var ipcMon = monitor && monitor.lastIpcObject ? monitor.lastIpcObject : ({})
      var activeWs = (monitor && monitor.activeWorkspace) || ipcMon.activeWorkspace || null
      var special = ipcMon.specialWorkspace || null
      var items = blockedAppsOnScreen(name, root.hyprRevision, true)
      screens.push({
        screen: name,
        monitorFound: !!monitor,
        activeWsId: activeWs && activeWs.id !== undefined ? Number(activeWs.id) : -1,
        activeWsName: activeWs && activeWs.name ? String(activeWs.name) : "",
        specialName: special && special.name ? String(special.name) : "",
        blockedCount: items.length,
        blocked: items.map(function(it) {
          return it.appId + "@" + it.workspaceName + "(" + it.workspaceId + ")"
        })
      })
    }

    var toplevels = Hyprland.toplevels ? Hyprland.toplevels.values : []
    var dbgOpts = _debugAllowOpts()
    var tl = []
    for (var j = 0; j < toplevels.length; j++) {
      var info = _extractToplevelInfo(toplevels[j])
      tl.push(info ? {
        addr: info.address,
        appId: info.appId,
        wsId: info.workspaceId,
        wsName: info.workspaceName,
        mapped: info.mapped,
        hidden: info.hidden,
        allowed: Model.isAppAllowed(info.appId, dbgOpts)
      } : { parseError: true })
    }

    return {
      isFocusing: root.isFocusing,
      paused: root.paused,
      blockDistractions: root.blockDistractions,
      allowTempPass: root.allowTempPass,
      allowPause: root.allowPause,
      allowEarlyEnd: root.allowEarlyEnd,
      focusDurationMinutes: root.focusDurationMinutes,
      focusTargetMinutes: root.focusTargetMinutes,
      earlyEndLocked: root.earlyEndLocked,
      barSection: root.barSection,
      sessionRestoreBlocked: root.sessionRestoreBlocked,
      lastError: root.lastError,
      usageByApp: root._usageByApp,
      hyprRevision: root.hyprRevision,
      activeMonitorName: root.activeMonitorName,
      lastFrontmost: root.lastFrontmost,
      defaultWhitelist: root.defaultWhitelist,
      sessionWhitelist: root.sessionWhitelist,
      knownAddresses: Object.keys(root._knownWindowAddresses).length,
      screenCount: qsScreens.length,
      monitorCount: Hyprland.monitors ? Hyprland.monitors.values.length : -1,
      toplevelCount: toplevels.length,
      screens: screens,
      toplevels: tl
    }
  }

  function minimizeBlockedOnScreen(screenName) {
    var monitor = _monitorForScreenName(screenName)
    if (!monitor) return
    var ipcMon = monitor.lastIpcObject || ({})
    var special = ipcMon.specialWorkspace || null
    var specialName = special && special.name ? String(special.name) : ""
    var activeWs = monitor.activeWorkspace || ipcMon.activeWorkspace || null
    var activeWsId = activeWs && activeWs.id !== undefined ? Number(activeWs.id) : -1

    var items = blockedAppsOnScreen(screenName, root.hyprRevision)
    for (var i = 0; i < items.length; i++) {
      var item = items[i]
      if (!item.address || item.workspaceName === "special:minimized") continue
      var target = "window = \"address:" + item.address + "\""
      if (item.workspaceId >= 1) {
        Hyprland.dispatch("hl.dsp.window.tag({ tag = \"+omarchy-minimized-from-" + item.workspaceId + "\", " + target + " })")
      }
      Hyprland.dispatch("hl.dsp.window.move({ workspace = \"special:minimized\", follow = false, " + target + " })")
    }
    if (specialName) {
      var shortSpecial = specialName.indexOf("special:") === 0 ? specialName.slice("special:".length) : specialName
      if (/^[A-Za-z0-9_-]+$/.test(shortSpecial)) {
        Hyprland.dispatch("hl.dsp.workspace.toggle_special(\"" + shortSpecial + "\")")
      }
    } else if (activeWsId >= 1) {
      Hyprland.dispatch("hl.dsp.focus({ workspace = \"" + activeWsId + "\" })")
    }
    root.hyprRevision++
    hyprRefresh.restart()
  }

  function tempAllowBlockedOnScreen(screenName) {
    if (!root.allowTempPass) return
    var items = blockedAppsOnScreen(screenName, root.hyprRevision)
    var appIds = items.map(function(it) { return it.appId })
    tempAllowApps(appIds, Model.TEMP_ALLOW_SECONDS)
  }

  function _blockNewlyOpenedWindow(addr, appId) {
    if (!addr) return
    var nowMs = Date.now()
    var nextClosing = Object.assign({}, root._closingAddresses)
    nextClosing[addr] = nowMs
    root._closingAddresses = nextClosing

    // Close newly launched distracting window directly at compositor level
    Hyprland.dispatch("hl.dsp.window.close({ window = \"address:" + addr + "\" })")
    if (root.soundAlerts) playBlockSound()

    var key = Model.normalizeAppId(appId)
    var lastAt = Number(root._lastNotifyByApp[key] || 0)
    if (nowMs - lastAt >= 3000) {
      var nextNotify = Object.assign({}, root._lastNotifyByApp)
      nextNotify[key] = nowMs
      root._lastNotifyByApp = nextNotify

      var info = resolveAppInfo(appId)
      sendNotification(
        strings.t("notify.blockedNewTitle"),
        strings.t("notify.blockedNewBody").arg(info.name),
        appId,
        true,
        "normal"
      )
    }
    hyprRefresh.restart()
  }

  function _evaluateToplevels() {
    var activeWl = ToplevelManager.activeToplevel
    var activeAppId = activeWl ? String(activeWl.appId || "").trim() : ""
    var hyprActive = Hyprland.activeToplevel
    var hyprActiveInfo = _extractToplevelInfo(hyprActive)
    if (!activeAppId && hyprActiveInfo) activeAppId = hyprActiveInfo.appId
    if (activeAppId && !Model.isAlwaysAllowedAppId(activeAppId)) {
      root.lastFrontmost = activeAppId
    }
    var focusedMon = Hyprland.focusedMonitor
    root.activeMonitorName = focusedMon && focusedMon.name ? String(focusedMon.name) : ""

    if (root.isFocusing && !root.paused && root.blockDistractions) {
      var toplevels = Hyprland.toplevels ? Hyprland.toplevels.values : []
      var now = Math.floor(Date.now() / 1000)
      var nowMs = Date.now()
      var opts = _currentAllowOpts(now)
      var nextKnown = Object.assign({}, root._knownWindowAddresses)
      var knownDirty = false

      for (var i = 0; i < toplevels.length; i++) {
        var info = _extractToplevelInfo(toplevels[i])
        if (!info || !info.address || !info.appId) continue
        var addr = info.address
        var appId = info.appId

        if (nextKnown[addr]) continue

        if (Model.isAppAllowed(appId, opts)) {
          nextKnown[addr] = true
          knownDirty = true
          continue
        }

        // Newly opened unsupported window detected after focus started
        var closeAt = Number(root._closingAddresses[addr] || 0)
        if (closeAt === 0) {
          _blockNewlyOpenedWindow(addr, appId)
        } else if (nowMs - closeAt >= 1500) {
          // App ignored WM_DELETE_WINDOW; fall back to minimizing & shielding
          nextKnown[addr] = true
          knownDirty = true
          var wsId = info.workspaceId
          var target = "window = \"address:" + addr + "\""
          if (wsId >= 1) {
            Hyprland.dispatch("hl.dsp.window.tag({ tag = \"+omarchy-minimized-from-" + wsId + "\", " + target + " })")
          }
          Hyprland.dispatch("hl.dsp.window.move({ workspace = \"special:minimized\", follow = false, " + target + " })")
        }
      }

      if (knownDirty) root._knownWindowAddresses = nextKnown

      // If keyboard focus currently rests on a restricted window, ask the focused monitor's shield to prime focus
      if (activeAppId && !Model.isAppAllowed(activeAppId, opts)) {
        root.shieldFocusPrimeTick++
      }
    }

    root.hyprRevision++
  }

  Connections {
    target: ToplevelManager
    function onActiveToplevelChanged() {
      var activeWl = ToplevelManager.activeToplevel
      var activeAppId = activeWl ? String(activeWl.appId || "").trim() : ""
      if (activeAppId && !Model.isAlwaysAllowedAppId(activeAppId)) {
        root.lastFrontmost = activeAppId
      }
      if (root.isFocusing && !root.paused && root.blockDistractions) {
        if (activeAppId && !Model.isAppAllowed(activeAppId, root._currentAllowOpts())) {
          root.shieldFocusPrimeTick++
        }
        root.hyprRevision++
        hyprRefresh.restart()
      }
    }
  }

  Connections {
    target: Hyprland
    function onRawEvent(event) {
      var name = event ? String(event.name || "") : ""
      if (name === "openwindow") {
        if (root.isFocusing && !root.paused && root.blockDistractions) {
          var parsed = Model.parseOpenWindowEvent(event.data)
          if (parsed && parsed.address) {
            if (parsed.appClass) {
              if (Model.isAppAllowed(parsed.appClass, root._currentAllowOpts())) {
                var nextKnown = Object.assign({}, root._knownWindowAddresses)
                nextKnown[parsed.address] = true
                root._knownWindowAddresses = nextKnown
              } else if (!root._knownWindowAddresses[parsed.address]) {
                root._blockNewlyOpenedWindow(parsed.address, parsed.appClass)
              }
            }
          }
        }
        root.hyprRevision++
        hyprRefresh.restart()
      } else if (name === "closewindow") {
        var closedAddr = Model.normalizeHexAddress(event.data)
        if (closedAddr && root._knownWindowAddresses[closedAddr]) {
          var nk = Object.assign({}, root._knownWindowAddresses)
          delete nk[closedAddr]
          root._knownWindowAddresses = nk
        }
        if (closedAddr && root._closingAddresses[closedAddr]) {
          var nc = Object.assign({}, root._closingAddresses)
          delete nc[closedAddr]
          root._closingAddresses = nc
        }
        root.hyprRevision++
        hyprRefresh.restart()
      } else if (
        name === "fullscreen" || name === "movewindow" || name === "movewindowv2"
        || name === "activewindow" || name === "activewindowv2"
        || name === "workspace" || name === "workspacev2"
        || name === "focusedmon" || name === "focusedmonv2"
        || name === "changefloatingmode"
        || name === "activespecial" || name === "activespecialv2"
        || name === "moveworkspace" || name === "moveworkspacev2"
        || name === "monitoradded" || name === "monitoraddedv2"
        || name === "monitorremoved" || name === "monitorremovedv2"
      ) {
        root.hyprRevision++
        hyprRefresh.restart()
      }
    }
  }

  Timer {
    id: hyprRefresh
    interval: 30
    repeat: false
    onTriggered: {
      Hyprland.refreshMonitors()
      Hyprland.refreshWorkspaces()
      Hyprland.refreshToplevels()
      hyprSettle.restart()
    }
  }

  Timer {
    id: hyprSettle
    interval: 110
    repeat: false
    onTriggered: root._evaluateToplevels()
  }

  // Runs ONLY while focusing (not paused) or while on a break.
  Timer {
    id: sessionTickTimer
    interval: 1000
    repeat: true
    running: (root.isFocusing && !root.paused) || root.isOnBreak
    onTriggered: {
      var now = Math.floor(Date.now() / 1000)
      root.nowSecs = now

      if (root.isFocusing && !root.paused) {
        // Expire temporary passes and re-evaluate monitor shields
        var expired = false
        var activeTemp = ({})
        for (var k in root.tempAllows) {
          if (Number(root.tempAllows[k] || 0) > now) activeTemp[k] = root.tempAllows[k]
          else expired = true
        }
        if (expired) {
          root.tempAllows = activeTemp
        }
        root._evaluateToplevels()
        root._trackActiveAppUsage()

        var elapsed = Math.max(0, now - root.focusStartedAt)
        if (root.focusTargetMinutes > 0 && elapsed >= root.focusTargetSecs) {
          root._completeFocusTarget(now)
          return
        }
        if (root.focusGoalMinutes > 0) {
          var goalSecs = root.focusGoalMinutes * 60
          if (elapsed >= goalSecs * (root.remindersFired + 1)) {
            root.remindersFired += 1
            root.breakReminderFiredMinutes = root.focusGoalMinutes * root.remindersFired
            root.breakReminderVisible = true
            root._persistSessionState()
            if (root.soundAlerts) root.playAlertSound()
            root.sendNotification(
              strings.t("reminder.title"),
              strings.t("notify.reminderBody").arg(Commons.I18n.formatNumber(root.breakReminderFiredMinutes)),
              "",
              false,
              "normal"
            )
            if (root.shell) root.shell.summon("io.github.cretu.focus-must", "{}")
          }
        }
      } else if (root.isOnBreak && now >= root.freeActivityEndAt) {
        root._finalizeBreakSession(now)
        root._persistSessionState()
        if (root.soundAlerts) root.playAlertSound()
        root.sendNotification(
          strings.t("notify.breakOverTitle"),
          strings.t("notify.breakOverBody"),
          "",
          false,
          "normal"
        )
        if (root.shell) root.shell.summon("io.github.cretu.focus-must", "{}")
      }
    }
  }

  // ---- Multi-Monitor Layer Shield Overlays --------------------------------
  Variants {
    model: Quickshell.screens

    delegate: PanelWindow {
      id: shieldWin
      required property var modelData

      readonly property string screenName: modelData && modelData.name ? String(modelData.name) : ""
      readonly property var blockedItems: root.blockedAppsOnScreen(screenName, root.hyprRevision)
      readonly property bool panelOpenHere: !!(root.shell && root.shell.isPluginOpen("io.github.cretu.focus-must"))
      // The display Hyprland currently focuses; the service's cached name is the
      // fallback for the moment before the first toplevel evaluation.
      readonly property string focusedScreenName: {
        var mon = Hyprland.focusedMonitor
        var live = mon && mon.name ? String(mon.name) : ""
        return live !== "" ? live : root.activeMonitorName
      }
      // A shield that covers the focused display owns the keyboard for as long as
      // it is up, so the blocked app underneath can never be typed into. Shields on
      // other displays stay keyboard-less so they cannot pull focus across screens.
      readonly property bool ownsKeyboard: !panelOpenHere && screenName !== "" && screenName === focusedScreenName
      property bool focusPrimed: false

      Timer {
        id: shieldFocusPrimeTimer
        interval: 60
        repeat: false
        onTriggered: shieldWin.focusPrimed = false
      }

      function primeShieldFocus() {
        if (!visible || panelOpenHere) return
        if (screenName !== focusedScreenName) return
        shieldWin.focusPrimed = true
        shieldFocusPrimeTimer.restart()
      }

      onVisibleChanged: {
        if (visible) Qt.callLater(primeShieldFocus)
        else {
          shieldFocusPrimeTimer.stop()
          focusPrimed = false
        }
      }

      Connections {
        target: root
        function onShieldFocusPrimeTickChanged() {
          if (shieldWin.visible && !shieldWin.panelOpenHere) {
            shieldWin.primeShieldFocus()
          }
        }
      }

      screen: modelData
      visible: root.isFocusing
        && !root.paused
        && root.blockDistractions
        && blockedItems.length > 0
        && screenName !== ""
        && screenName !== "FALLBACK"

      color: "transparent"
      exclusionMode: ExclusionMode.Normal
      WlrLayershell.namespace: "focus-must-shield"
      WlrLayershell.layer: panelOpenHere ? WlrLayer.Top : WlrLayer.Overlay
      WlrLayershell.keyboardFocus: panelOpenHere
        ? WlrKeyboardFocus.None
        : ((ownsKeyboard || focusPrimed) ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None)

      anchors {
        top: true
        bottom: true
        left: true
        right: true
      }

      Binding {
        target: shieldWin.contentItem
        property: "LayoutMirroring.enabled"
        value: Commons.I18n.rightToLeft
      }
      Binding {
        target: shieldWin.contentItem
        property: "LayoutMirroring.childrenInherit"
        value: true
      }

      Rectangle {
        anchors.fill: parent
        color: Util.alpha(Commons.Color.background, 0.96)

        // Capture all pointer events so nothing underneath can be clicked or scrolled.
        MouseArea {
          anchors.fill: parent
          acceptedButtons: Qt.AllButtons
          hoverEnabled: true
          preventStealing: true
          onPressed: function(mouse) { mouse.accepted = true }
          onWheel: function(wheel) { wheel.accepted = true }
        }

        BorderSurface {
          id: shieldCard
          width: Math.min(parent.width - Style.space(48), Style.space(460))
          height: shieldCol.implicitHeight + Style.space(40)
          anchors.centerIn: parent
          radius: Style.cornerRadius
          color: Commons.Color.popups.background
          borderSpec: Border.surfaceSpec("popups", "border", Commons.Color.popups.border, Math.max(1, Style.space(2)))

          Column {
            id: shieldCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.margins: Style.space(20)
            spacing: Style.space(14)

            Text {
              textFormat: Text.PlainText
              anchors.horizontalCenter: parent.horizontalCenter
              text: "󰕥"
              color: Commons.Color.accent
              font.family: Style.font.family
              font.pixelSize: Math.round(Style.font.display * 1.5)
            }

            Column {
              width: parent.width
              spacing: Style.space(4)

              Text {
                textFormat: Text.PlainText
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: strings.t("shield.title")
                color: Commons.Color.popups.text
                font.family: Style.font.family
                font.pixelSize: Style.font.title
                font.bold: true
                wrapMode: Text.WordWrap
              }

              Text {
                textFormat: Text.PlainText
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: strings.t("shield.subtitle")
                color: Qt.darker(Commons.Color.popups.text, 1.45)
                font.family: Style.font.family
                font.pixelSize: Style.font.bodySmall
                wrapMode: Text.WordWrap
              }
            }

            // Active focus summary inside the shield
            BorderSurface {
              width: parent.width
              implicitHeight: focusInfoCol.implicitHeight + Style.space(16)
              radius: Style.cornerRadius
              color: Style.normalFillFor(Commons.Color.popups.text, Commons.Color.accent)
              borderSpec: Border.controlSpec("normal", Commons.Color.popups.text, Commons.Color.accent)

              Column {
                id: focusInfoCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.margins: Style.space(10)
                spacing: Style.space(4)

                Text {
                  textFormat: Text.PlainText
                  width: parent.width
                  horizontalAlignment: Text.AlignHCenter
                  text: Model.formatDurationClock(root.elapsedSecs)
                  color: Commons.Color.accent
                  font.family: Style.font.family
                  font.pixelSize: Style.font.display
                  font.bold: true
                }

                Text {
                  textFormat: Text.PlainText
                  width: parent.width
                  horizontalAlignment: Text.AlignHCenter
                  text: root.taskDescription || strings.t("focus.taskFallback")
                  color: Commons.Color.popups.text
                  font.family: Style.font.family
                  font.pixelSize: Style.font.bodySmall
                  wrapMode: Text.WordWrap
                }
              }
            }

            // Offending foreground apps on this display
            Flow {
              width: parent.width
              spacing: Style.space(6)

              Repeater {
                model: shieldWin.blockedItems

                BorderSurface {
                  required property var modelData
                  implicitWidth: Math.min(shieldCol.width, appBadgeRow.implicitWidth + Style.space(14))
                  implicitHeight: appBadgeRow.implicitHeight + Style.space(8)
                  radius: Style.cornerRadius
                  color: Util.alpha(Commons.Color.urgent, 0.16)
                  borderSpec: Border.flat(Commons.Color.urgent, Math.max(1, Style.normalBorderWidth))

                  Row {
                    id: appBadgeRow
                    anchors.centerIn: parent
                    spacing: Style.space(6)

                    Image {
                      visible: status === Image.Ready && String(source) !== ""
                      width: Style.space(14)
                      height: Style.space(14)
                      sourceSize.width: Style.space(14)
                      sourceSize.height: Style.space(14)
                      source: modelData.icon || ""
                      anchors.verticalCenter: parent.verticalCenter
                      asynchronous: true
                    }

                    Text {
                      textFormat: Text.PlainText
                      anchors.verticalCenter: parent.verticalCenter
                      text: modelData.name !== modelData.appId
                        ? (modelData.name + " (" + modelData.appId + ")")
                        : modelData.appId
                      color: Commons.Color.popups.text
                      font.family: Style.font.family
                      font.pixelSize: Style.font.caption
                      elide: Text.ElideRight
                    }
                  }
                }
              }
            }

            // Shield Actions
            Row {
              width: parent.width
              spacing: Style.space(8)

              readonly property int btnCount: 1 + (root.allowPause ? 1 : 0) + (root.allowTempPass ? 1 : 0)
              readonly property real btnWidth: (width - spacing * (btnCount - 1)) / btnCount

              Button {
                width: parent.btnWidth
                iconText: "󰈈"
                text: strings.t("shield.hideApps")
                foreground: Commons.Color.popups.text
                fontFamily: Style.font.family
                fontSize: Style.font.bodySmall
                selected: true
                onClicked: root.minimizeBlockedOnScreen(shieldWin.screenName)
              }

              Button {
                visible: root.allowPause
                width: parent.btnWidth
                iconText: "󰏤"
                text: strings.t("shield.pauseFocus")
                foreground: Commons.Color.popups.text
                fontFamily: Style.font.family
                fontSize: Style.font.bodySmall
                bordered: true
                onClicked: root.pauseFocus()
              }

              Button {
                visible: root.allowTempPass
                width: parent.btnWidth
                iconText: "󰔛"
                text: strings.t("shield.allowTemp")
                foreground: Commons.Color.popups.text
                fontFamily: Style.font.family
                fontSize: Style.font.bodySmall
                bordered: true
                onClicked: root.tempAllowBlockedOnScreen(shieldWin.screenName)
              }
            }
          }
        }
      }
    }
  }

  // ---- Storage Processes --------------------------------------------------
  Process {
    id: loadProcess
    running: false
    command: []
    stdout: StdioCollector { id: loadStdout; waitForEnd: true; onStreamFinished: root._loadStdout = text }
    stderr: StdioCollector { id: loadStderr; waitForEnd: true; onStreamFinished: root._loadStderr = text }
    onExited: function(exitCode) {
      if (exitCode !== 0) {
        // Nothing was restored, so nothing may be written over the saved session.
        root.sessionRestoreBlocked = true
        root.lastError = String(loadStderr.text || root._loadStderr || "Failed to load storage").trim()
        root.loaded = true
        return
      }
      try {
        var data = JSON.parse(String(loadStdout.text || root._loadStdout || "{}"))
        var loadErrors = data.errors || ({})
        // A session that could not be read stays untouched until storage is fixed.
        root.sessionRestoreBlocked = !!loadErrors.session
        if (data.settings) {
          root.defaultWhitelist = Array.isArray(data.settings.default_whitelist) ? data.settings.default_whitelist : []
          root.focusGoalMinutes = Number(data.settings.break_reminder_minutes || 0)
          root.soundAlerts = data.settings.sound_alerts !== false
          root.blockDistractions = data.settings.block_distractions !== false
          root.allowTempPass = data.settings.allow_temp_pass !== false
          root.allowPause = data.settings.allow_pause !== false
          root.allowEarlyEnd = data.settings.allow_early_end !== false
          root.focusDurationMinutes = Model.clampFocusMinutes(data.settings.focus_duration_minutes)
        }
        if (data.session) {
          root.focusStartedAt = Number(data.session.focus_started_at || 0)
          root.paused = !!data.session.paused && root.focusStartedAt > 0
          root.pausedAt = root.paused ? Number(data.session.paused_at || 0) : 0
          root.freeActivityStartedAt = Number(data.session.free_activity_started_at || 0)
          root.freeActivityEndAt = Number(data.session.free_activity_end_at || 0)
          root.taskDescription = String(data.session.task_description || "")
          root.sessionWhitelist = Array.isArray(data.session.session_whitelist) ? data.session.session_whitelist : []
          root.remindersFired = Number(data.session.reminders_fired || 0)
          root.focusTargetMinutes = root.focusStartedAt > 0
            ? Model.clampFocusMinutes(data.session.focus_target_minutes)
            : 0
        }
        if (data.history) {
          root.historyItems = Array.isArray(data.history.items) ? data.history.items : []
          root.historyHasMore = !!data.history.has_more
        }
        if (data.analytics) {
          root.analyticsData = data.analytics
        }
        var messages = []
        for (var key in loadErrors) {
          if (loadErrors[key]) messages.push(key + ": " + String(loadErrors[key]))
        }
        root.lastError = messages.length > 0 ? messages.join("; ") : ""
      } catch (e) {
        root.sessionRestoreBlocked = true
        root.lastError = String(e)
      }
      root.loaded = true
      root.nowSecs = Math.floor(Date.now() / 1000)
      if (root.isFocusing) {
        root.snapshotKnownWindows()
        hyprRefresh.restart()
      }
    }
  }

  Process {
    id: writeProcess
    running: false
    command: []
    stdout: StdioCollector { id: writeStdout; waitForEnd: true; onStreamFinished: root._activeWriteStdout = text }
    stderr: StdioCollector { id: writeStderr; waitForEnd: true; onStreamFinished: root._activeWriteStderr = text }
    onExited: function(exitCode) {
      if (exitCode === 0 && root._activeWriteCmd === "append-session") {
        try {
          var data = JSON.parse(String(writeStdout.text || root._activeWriteStdout || "{}"))
          if (data.history) {
            root.historyItems = Array.isArray(data.history.items) ? data.history.items : root.historyItems
            root.historyHasMore = !!data.history.has_more
          }
          if (data.analytics) {
            root.analyticsData = data.analytics
          }
        } catch (e) {
          root.lastError = String(e)
        }
      } else if (exitCode === 0 && root._activeWriteCmd === "append-usage") {
        // The ranking changes as soon as a session's app usage lands.
        try {
          var usage = JSON.parse(String(writeStdout.text || root._activeWriteStdout || "{}"))
          if (usage.app_ranking) {
            var nextAnalytics = Object.assign({}, root.analyticsData)
            nextAnalytics.app_ranking = usage.app_ranking
            root.analyticsData = nextAnalytics
          }
        } catch (e) {
          root.lastError = String(e)
        }
      } else if (exitCode !== 0) {
        root.lastError = String(writeStderr.text || root._activeWriteStderr || "Storage write failed").trim()
      }
      root._pumpWriteQueue()
    }
  }

  Process {
    id: pageProcess
    running: false
    command: []
    stdout: StdioCollector { id: pageStdout; waitForEnd: true; onStreamFinished: root._pageStdout = text }
    stderr: StdioCollector { id: pageStderr; waitForEnd: true; onStreamFinished: root._pageStderr = text }
    onExited: function(exitCode) {
      root.historyLoading = false
      if (exitCode !== 0) return
      try {
        var page = JSON.parse(String(pageStdout.text || root._pageStdout || "{}"))
        if (Array.isArray(page.items)) {
          root.historyItems = root.historyItems.concat(page.items)
        }
        root.historyHasMore = !!page.has_more
      } catch (e) {
        root.lastError = String(e)
      }
    }
  }

  Component.onCompleted: {
    loadInitial()
  }
}
