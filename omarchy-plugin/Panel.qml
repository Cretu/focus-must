import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Hyprland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

Panel {
  id: root
  moduleName: "io.github.cretu.focus-must"
  ipcTarget: "io.github.cretu.focus-must"
  manageIpc: false

  readonly property bool vertical: bar ? bar.vertical : false
  readonly property color foreground: bar ? bar.foreground : Commons.Color.foreground
  readonly property color urgent: bar ? bar.urgent : Commons.Color.urgent
  readonly property color accent: Commons.Color.accent
  readonly property color dim: Qt.darker(foreground, 1.5)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  // Singleton service injected via PluginShellApi.serviceFor
  readonly property var focusService: bar && bar.shell ? bar.shell.serviceFor("io.github.cretu.focus-must") : null

  // Preview overrides for `omarchy agent look plugin --set ...`
  property string previewMode: ""
  property int previewSeconds: 0

  readonly property bool isFocusing: previewMode !== ""
    ? (previewMode === "focusing" || previewMode === "paused")
    : (focusService ? focusService.isFocusing : false)
  readonly property bool isPaused: previewMode !== ""
    ? (previewMode === "paused")
    : (focusService ? focusService.isPaused : false)
  readonly property bool isOnBreak: previewMode !== ""
    ? (previewMode === "break")
    : (focusService ? focusService.isOnBreak : false)
  readonly property int elapsedSecs: previewMode !== ""
    ? previewSeconds
    : (focusService ? focusService.elapsedSecs : 0)
  readonly property int breakRemainingSecs: previewMode !== ""
    ? previewSeconds
    : (focusService ? focusService.breakRemainingSecs : 0)

  readonly property string activeMode: isPaused ? "paused"
    : (isFocusing ? "focusing" : (isOnBreak ? "break" : "planning"))

  readonly property string barGlyph: isPaused ? "󰏤"
    : (isOnBreak ? "󰅶" : "󰓾")
  readonly property string barTimeLabel: isFocusing
    ? Model.formatDurationClock(elapsedSecs)
    : (isOnBreak ? Model.formatDurationClock(breakRemainingSecs) : "")

  readonly property string barLabelText: {
    if (vertical) return barGlyph
    if (barTimeLabel !== "") return barGlyph + " " + barTimeLabel
    return barGlyph
  }

  readonly property string barTooltipText: {
    if (activeMode === "focusing") {
      var task = focusService ? Model.sanitizePlainText(focusService.taskDescription || strings.t("focus.taskFallback"), 60) : ""
      return Model.sanitizePlainText(strings.t("bar.tooltipFocusing").arg(Model.formatDurationClock(elapsedSecs)).arg(task), 140)
    }
    if (activeMode === "paused") {
      var pTask = focusService ? Model.sanitizePlainText(focusService.taskDescription || strings.t("focus.taskFallback"), 60) : ""
      return Model.sanitizePlainText(strings.t("bar.tooltipPaused").arg(Model.formatDurationClock(elapsedSecs)).arg(pTask), 140)
    }
    if (activeMode === "break") {
      return Model.sanitizePlainText(strings.t("bar.tooltipBreak").arg(Model.formatDurationClock(breakRemainingSecs)), 140)
    }
    return strings.t("bar.tooltipIdle")
  }

  // ---- Local UI draft state (kept at root so reopening preserves drafts) --
  property string activeTab: "focus"
  property string taskDraft: ""
  property bool taskRequiredError: false
  property string appSearchQuery: ""
  property string customBreakDraft: ""
  property var planningWhitelist: []
  property var pausedWhitelist: []
  property bool planningWhitelistSeeded: false

  property string historyFilter: "all"

  property var settingsWhitelistDraft: []
  property int settingsGoalDraft: 0
  property bool settingsSoundDraft: true
  property bool settingsBlockDraft: true
  property bool settingsAllowTempDraft: true
  property bool settingsAllowPauseDraft: true
  property bool settingsAllowEarlyEndDraft: true
  property int settingsFocusDurationDraft: 0
  // Length for the session about to start; seeded from the saved default.
  property int planningDurationDraft: 0
  property bool planningDurationSeeded: false

  readonly property bool storageBlocked: focusService ? focusService.sessionRestoreBlocked : false
  readonly property bool canPauseNow: focusService ? focusService.canPause : false
  readonly property bool earlyEndLocked: focusService ? focusService.earlyEndLocked : false
  readonly property int focusTargetMinutes: focusService ? focusService.focusTargetMinutes : 0
  readonly property int focusRemainingSecs: focusService ? focusService.focusRemainingSecs : 0

  property bool confirmEndOpen: false

  readonly property var labelLocale: Qt.locale(Commons.I18n.formatLocale)

  // Lazy content refs inside KeyboardPanel
  readonly property Item panelFlick: panel.loadedContent ? panel.loadedContent.panelFlick : null
  readonly property Item keyCatcher: panel.loadedContent ? panel.loadedContent.keyCatcher : null
  readonly property Item taskField: panel.loadedContent ? panel.loadedContent.taskField : null
  readonly property Item appSearchField: panel.loadedContent ? panel.loadedContent.appSearchField : null
  readonly property Item customBreakField: panel.loadedContent ? panel.loadedContent.customBreakField : null
  readonly property Item pausedSearchField: panel.loadedContent ? panel.loadedContent.pausedSearchField : null
  readonly property Item settingsSearchField: panel.loadedContent ? panel.loadedContent.settingsSearchField : null
  readonly property bool anyInputFocused: (taskField && taskField.activeFocus)
    || (appSearchField && appSearchField.activeFocus)
    || (customBreakField && customBreakField.activeFocus)
    || (pausedSearchField && pausedSearchField.activeFocus)
    || (settingsSearchField && settingsSearchField.activeFocus)

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  function seedPlanningWhitelist(force) {
    if (!focusService) return
    if (force || !planningWhitelistSeeded) {
      planningWhitelist = focusService.defaultWhitelist.slice()
      planningWhitelistSeeded = true
    }
    if (force || !planningDurationSeeded) {
      planningDurationDraft = focusService.focusDurationMinutes
      planningDurationSeeded = true
    }
  }

  function seedSettingsDrafts() {
    if (!focusService) return
    settingsWhitelistDraft = focusService.defaultWhitelist.slice()
    settingsGoalDraft = focusService.focusGoalMinutes
    settingsSoundDraft = focusService.soundAlerts
    settingsBlockDraft = focusService.blockDistractions
    settingsAllowTempDraft = focusService.allowTempPass
    settingsAllowPauseDraft = focusService.allowPause
    settingsAllowEarlyEndDraft = focusService.allowEarlyEnd
    settingsFocusDurationDraft = focusService.focusDurationMinutes
  }

  function combinedAppList(selectedIds, queryText) {
    var running = focusService ? focusService.runningApps : []
    var byKey = {}
    var items = []
    for (var i = 0; i < running.length; i++) {
      var r = running[i]
      var rk = Model.normalizeAppId(r.appId)
      if (!rk || byKey[rk]) continue
      byKey[rk] = true
      items.push(r)
    }
    var sel = Array.isArray(selectedIds) ? selectedIds : []
    for (var j = 0; j < sel.length; j++) {
      var sk = Model.normalizeAppId(sel[j])
      if (!sk || byKey[sk]) continue
      byKey[sk] = true
      if (focusService) items.push(focusService.resolveAppInfo(sel[j]))
    }
    var q = String(queryText || "").trim().toLowerCase()
    if (!q) return items
    return items.filter(function(item) {
      return String(item.name || "").toLowerCase().indexOf(q) >= 0
        || String(item.appId || "").toLowerCase().indexOf(q) >= 0
    })
  }

  function togglePlanningApp(appId) {
    planningWhitelist = Model.toggleArrayItem(planningWhitelist, appId)
  }

  function togglePausedApp(appId) {
    pausedWhitelist = Model.toggleArrayItem(pausedWhitelist, appId)
  }

  function toggleSettingsApp(appId) {
    settingsWhitelistDraft = Model.toggleArrayItem(settingsWhitelistDraft, appId)
  }

  function startWithLength(task, whitelistCsv, minutes) {
    if (!focusService) return "unavailable"
    var list = String(whitelistCsv || "").trim()
      ? String(whitelistCsv).split(",").map(function(s) { return s.trim() }).filter(function(s) { return s.length > 0 })
      : focusService.defaultWhitelist.slice()
    var target = Number(minutes) > 0 ? Number(minutes) : focusService.focusDurationMinutes
    return focusService.startFocus(task, list, target) ? "ok" : "invalid_task"
  }

  function submitStartFocus() {
    if (!focusService) return
    var clean = Model.sanitizePlainText(taskDraft, 300)
    if (!clean) {
      taskRequiredError = true
      return
    }
    taskRequiredError = false
    if (focusService.startFocus(clean, planningWhitelist, root.planningDurationDraft)) {
      taskDraft = ""
      appSearchQuery = ""
    }
  }

  function submitCustomBreak() {
    if (!focusService) return
    var mins = Model.parseMinutesInput(customBreakDraft, Model.MAX_BREAK_MINUTES)
    if (mins > 0) {
      customBreakDraft = ""
      focusService.startBreak(mins)
    }
  }

  function submitPauseFocus() {
    if (!focusService) return
    pausedWhitelist = focusService.sessionWhitelist.slice()
    focusService.pauseFocus()
    focusService.refreshRunningApps()
  }

  function submitResumeFocus() {
    if (!focusService) return
    focusService.resumeFocus(pausedWhitelist)
  }

  function submitEndFocus() {
    confirmEndOpen = false
    if (!focusService) return
    focusService.endFocus()
    focusService.refreshRunningApps()
    seedPlanningWhitelist(true)
  }

  function submitSaveSettings() {
    if (!focusService) return
    focusService.saveSettings({
      defaultWhitelist: settingsWhitelistDraft,
      breakReminderMinutes: settingsGoalDraft,
      soundAlerts: settingsSoundDraft,
      blockDistractions: settingsBlockDraft,
      allowTempPass: settingsAllowTempDraft,
      allowPause: settingsAllowPauseDraft,
      allowEarlyEnd: settingsAllowEarlyEndDraft,
      focusDurationMinutes: settingsFocusDurationDraft
    })
    seedPlanningWhitelist(true)
    activeTab = "focus"
  }

  function formatCompactDuration(totalSecs) {
    var total = Math.max(0, Math.floor(Number(totalSecs) || 0))
    var hours = Math.floor(total / 3600)
    var mins = Math.floor((total % 3600) / 60)
    var secs = total % 60
    if (hours > 0) {
      return strings.t("duration.hm")
        .arg(Commons.I18n.formatNumber(hours))
        .arg(Commons.I18n.formatNumber(mins))
    }
    if (mins > 0) {
      return strings.t("duration.m").arg(Commons.I18n.formatNumber(mins))
    }
    return strings.t("duration.s").arg(Commons.I18n.formatNumber(secs))
  }

  function scrollBy(dy) {
    if (!panelFlick) return
    Util.clampContentY(panelFlick, panelFlick.contentY + dy)
  }

  onOpenedChanged: {
    if (opened) {
      confirmEndOpen = false
      taskRequiredError = false
      if (panelFlick) panelFlick.contentY = 0
      if (focusService) {
        focusService.refreshRunningApps()
        seedPlanningWhitelist(false)
        if (focusService.isPaused) {
          pausedWhitelist = focusService.sessionWhitelist.slice()
        }
        if (activeTab === "settings") seedSettingsDrafts()
      }
      Qt.callLater(function() {
        if (panel.loadedContent) panel.loadedContent.forceActiveFocus()
      })
    } else {
      confirmEndOpen = false
    }
  }

  onActiveTabChanged: {
    if (panelFlick) panelFlick.contentY = 0
    if (activeTab === "settings") {
      seedSettingsDrafts()
      if (focusService) focusService.refreshRunningApps()
    } else if (activeTab === "focus" && focusService) {
      focusService.refreshRunningApps()
    }
  }

  Connections {
    target: root.focusService
    function onLoadedChanged() {
      if (root.focusService && root.focusService.loaded) {
        root.seedPlanningWhitelist(true)
        if (root.focusService.isPaused) {
          root.pausedWhitelist = root.focusService.sessionWhitelist.slice()
        }
      }
    }
    function onIsPausedChanged() {
      if (root.focusService && root.focusService.isPaused) {
        root.pausedWhitelist = root.focusService.sessionWhitelist.slice()
      }
    }
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  ShellIpc {
    target: root.ipcTarget

    function open(): void { root.open() }

    // Opens the panel straight on a tab, so a keybinding can jump to it.
    function openTab(tab: string): string {
      var allowed = ["focus", "history", "analytics", "settings"]
      var target = String(tab || "")
      if (allowed.indexOf(target) === -1) return "invalid_tab"
      root.activeTab = target
      root.open()
      return "ok"
    }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.toggle() }

    // Two arguments keep working: the saved default length applies.
    function start(task: string, whitelistCsv: string): string {
      if (root.storageBlocked) return "storage_blocked"
      return root.startWithLength(task, whitelistCsv, 0)
    }

    // Explicit session length in minutes; 0 falls back to the saved default.
    function startTimed(task: string, whitelistCsv: string, minutes: int): string {
      if (root.storageBlocked) return "storage_blocked"
      return root.startWithLength(task, whitelistCsv, minutes)
    }

    // Retries storage after it was repaired; clears the blocked state on success.
    function reloadStorage(): string {
      if (!root.focusService) return "unavailable"
      root.focusService.loadInitial()
      return "ok"
    }

    function pause(): string {
      if (root.storageBlocked) return "storage_blocked"
      if (!root.focusService) return "unavailable"
      if (!root.focusService.allowPause) return "pause_disabled"
      return root.focusService.pauseFocus() ? "ok" : "not_focusing"
    }

    function resume(): string {
      if (!root.focusService) return "unavailable"
      return root.focusService.resumeFocus() ? "ok" : "not_paused"
    }

    function stop(): string {
      if (root.storageBlocked) return "storage_blocked"
      if (!root.focusService) return "unavailable"
      if (root.focusService.earlyEndLocked) return "early_end_locked"
      return root.focusService.endFocus() ? "ok" : "not_focusing"
    }

    function startBreak(minutes: int): string {
      if (root.storageBlocked) return "storage_blocked"
      if (!root.focusService) return "unavailable"
      return root.focusService.startBreak(minutes) ? "ok" : "invalid_minutes"
    }

    function endBreak(): string {
      if (root.storageBlocked) return "storage_blocked"
      if (!root.focusService) return "unavailable"
      return root.focusService.endBreak() ? "ok" : "not_on_break"
    }

    function tempAllow(appId: string): string {
      if (!root.focusService) return "unavailable"
      return root.focusService.tempAllowApp(appId, Model.TEMP_ALLOW_SECONDS) ? "ok" : "invalid_app"
    }

    function status(): string {
      return JSON.stringify({
        mode: root.activeMode,
        elapsedSecs: root.elapsedSecs,
        breakRemainingSecs: root.breakRemainingSecs,
        task: root.focusService ? root.focusService.taskDescription : ""
      })
    }

    function debug(): string {
      if (!root.focusService) return JSON.stringify({ error: "service unavailable" })
      return JSON.stringify(root.focusService.debugState())
    }

  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.barLabelText
    active: root.isFocusing && !root.isPaused
    dimmed: root.isPaused
    tooltipText: root.barTooltipText

    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton && root.focusService) {
        if (root.isPaused) root.submitResumeFocus()
        else if (root.isFocusing) root.submitPauseFocus()
        else if (root.isOnBreak) root.focusService.endBreak()
        else root.toggle()
      } else {
        root.toggle()
      }
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    centerOnBar: false
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(420))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight, Style.space(620))

    content: PanelKeyCatcher {
      id: keyCatcher
      property alias panelFlick: panelFlick
      property alias keyCatcher: keyCatcher
      property alias taskField: taskField
      property alias appSearchField: appSearchField
      property alias customBreakField: customBreakField
      property alias pausedSearchField: pausedSearchField
      property alias settingsSearchField: settingsSearchField

      implicitHeight: Math.max(column.implicitHeight, root.confirmEndOpen ? Style.space(220) : 0)
      anchors.fill: parent
      blocked: root.confirmEndOpen || root.anyInputFocused

      Keys.onPressed: function(event) {
        if (root.confirmEndOpen && confirmDialog.handleKey(event)) {
          event.accepted = true
        }
      }

      onMoveRequested: function(dx, dy) {
        if (dy !== 0) root.scrollBy(dy * Style.space(48))
      }
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onTextKey: function(t) {
        if (t === "1") root.activeTab = "focus"
        else if (t === "2") root.activeTab = "history"
        else if (t === "3") root.activeTab = "analytics"
        else if (t === "4") root.activeTab = "settings"
        else if ((t === "r" || t === "R") && root.focusService) root.focusService.refreshRunningApps()
      }

      Flickable {
        id: panelFlick
        anchors.fill: parent
        contentWidth: width
        contentHeight: column.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.VerticalFlick
        interactive: contentHeight > height
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        Column {
          id: column
          width: panelFlick.width
          spacing: Style.space(12)

          // ---- Hero Header ------------------------------------------------
          PanelHero {
            width: parent.width
            title: strings.t("plugin.title")
            meta: {
              if (root.activeMode === "focusing")
                return strings.t("state.focusing") + " · " + Model.formatDurationClock(root.elapsedSecs)
              if (root.activeMode === "paused")
                return strings.t("state.paused") + " · " + Model.formatDurationClock(root.elapsedSecs)
              if (root.activeMode === "break")
                return strings.t("state.onBreak") + " · " + Model.formatDurationClock(root.breakRemainingSecs)
              return strings.t("state.planning")
            }
            foreground: root.foreground
            fontFamily: root.fontFamily
            iconComponent: Component {
              Text {
                textFormat: Text.PlainText
                text: root.barGlyph
                color: root.isFocusing && !root.isPaused ? root.accent : root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.display
              }
            }
          }

          // ---- Navigation Tabs --------------------------------------------
          Row {
            id: navRow
            width: parent.width
            spacing: Style.space(6)

            Repeater {
              model: [
                { id: "focus", icon: "󰓾", label: strings.t("nav.focus") },
                { id: "history", icon: "󰃭", label: strings.t("nav.history") },
                { id: "analytics", icon: "󰄨", label: strings.t("nav.analytics") },
                { id: "settings", icon: "󰒓", label: strings.t("nav.settings") }
              ]

              Button {
                required property var modelData
                width: (navRow.width - navRow.spacing * 3) / 4
                iconText: modelData.icon
                text: modelData.label
                fontFamily: root.fontFamily
                fontSize: Style.font.caption
                iconSize: Style.font.body
                foreground: root.foreground
                selected: root.activeTab === modelData.id
                bordered: root.activeTab !== modelData.id
                onClicked: root.activeTab = modelData.id
              }
            }
          }

          // ---- Break Reminder Banner --------------------------------------
          BorderSurface {
            visible: !!root.focusService && root.focusService.breakReminderVisible && root.isFocusing
            width: parent.width
            implicitHeight: reminderCol.implicitHeight + Style.space(20)
            radius: Style.cornerRadius
            color: Style.selectedFillFor(root.foreground, root.accent)
            borderSpec: Border.controlSpec("selected", root.foreground, root.accent)

            Column {
              id: reminderCol
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              anchors.margins: Style.space(10)
              spacing: Style.space(8)

              Text {
                textFormat: Text.PlainText
                width: parent.width
                text: strings.t("reminder.title")
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.subtitle
                font.bold: true
                wrapMode: Text.WordWrap
              }

              Text {
                textFormat: Text.PlainText
                width: parent.width
                text: strings.t("reminder.desc").arg(
                  Commons.I18n.formatNumber(root.focusService ? root.focusService.breakReminderFiredMinutes : 0)
                )
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
                wrapMode: Text.WordWrap
              }

              Row {
                width: parent.width
                spacing: Style.space(8)

                Button {
                  width: (parent.width - parent.spacing) / 2
                  text: strings.t("focus.continueFocus")
                  iconText: "󰐊"
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  bordered: true
                  onClicked: if (root.focusService) root.focusService.dismissBreakReminder()
                }

                Button {
                  width: (parent.width - parent.spacing) / 2
                  text: strings.t("reminder.breakNow").arg(Commons.I18n.formatNumber(5))
                  iconText: "󰅶"
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  selected: true
                  onClicked: if (root.focusService) root.focusService.startBreak(5)
                }
              }
            }
          }

          PanelSeparator { foreground: root.foreground }

          // =================================================================
          // TAB 1: FOCUS (Planning / Focusing / Paused)
          // =================================================================
          Column {
            visible: root.activeTab === "focus"
            width: parent.width
            spacing: Style.space(12)

            // ---- A) PAUSED VIEW -------------------------------------------
            Column {
              visible: root.isPaused
              width: parent.width
              spacing: Style.space(10)

              BorderSurface {
                width: parent.width
                implicitHeight: pausedHintText.implicitHeight + Style.space(16)
                radius: Style.cornerRadius
                color: Style.normalFillFor(root.foreground, root.accent)
                borderSpec: Border.controlSpec("normal", root.foreground, root.accent)

                Text {
                  id: pausedHintText
                  textFormat: Text.PlainText
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  anchors.margins: Style.space(10)
                  text: strings.t("paused.hint")
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                  wrapMode: Text.WordWrap
                }
              }

              Row {
                width: parent.width
                spacing: Style.space(8)

                PanelSectionHeader {
                  text: strings.t("planning.appsNeeded")
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  width: parent.width - pausedRefreshBtn.width - parent.spacing
                  anchors.verticalCenter: parent.verticalCenter
                }

                Button {
                  id: pausedRefreshBtn
                  iconText: "󰑐"
                  text: strings.t("planning.refresh")
                  fontFamily: root.fontFamily
                  fontSize: Style.font.caption
                  iconSize: Style.font.body
                  foreground: root.foreground
                  bordered: true
                  onClicked: if (root.focusService) root.focusService.refreshRunningApps()
                }
              }

              TextField {
                id: pausedSearchField
                width: parent.width
                foreground: root.foreground
                placeholderText: strings.t("planning.searchApps")
                Keys.onEscapePressed: keyCatcher.forceActiveFocus()
              }

              Column {
                width: parent.width
                spacing: Style.space(4)

                readonly property var appsModel: root.combinedAppList(root.pausedWhitelist, pausedSearchField.text)

                Text {
                  textFormat: Text.PlainText
                  visible: parent.appsModel.length === 0
                  width: parent.width
                  text: pausedSearchField.text.trim() !== ""
                    ? strings.t("planning.noMatchedApps")
                    : strings.t("planning.noRunningApps")
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                  horizontalAlignment: Text.AlignHCenter
                  topPadding: Style.space(10)
                  bottomPadding: Style.space(10)
                }

                Repeater {
                  model: parent.appsModel

                  AppCheckRow {
                    required property var modelData
                    width: parent.width
                    appItem: modelData
                    checked: Model.listContainsAppId(root.pausedWhitelist, modelData.appId)
                    foreground: root.foreground
                    accent: root.accent
                    fontFamily: root.fontFamily
                    onToggled: root.togglePausedApp(modelData.appId)
                  }
                }
              }

              Row {
                width: parent.width
                spacing: Style.space(8)

                Button {
                  width: Style.space(120)
                  iconText: "󰓛"
                  text: strings.t("focus.endFocus")
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  bordered: true
                  onClicked: root.confirmEndOpen = true
                }

                Button {
                  width: parent.width - Style.space(120) - parent.spacing
                  iconText: "󰐊"
                  text: strings.t("paused.resumeFocus")
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  selected: true
                  onClicked: root.submitResumeFocus()
                }
              }
            }

            // ---- B) ACTIVE FOCUSING VIEW ----------------------------------
            Column {
              visible: root.isFocusing && !root.isPaused
              width: parent.width
              spacing: Style.space(12)

              Text {
                textFormat: Text.PlainText
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                text: Model.formatDurationClock(root.elapsedSecs)
                color: root.accent
                font.family: root.fontFamily
                font.pixelSize: Math.round(Style.font.display * 1.45)
                font.bold: true
              }

              BorderSurface {
                width: parent.width
                implicitHeight: activeTaskText.implicitHeight + Style.space(18)
                radius: Style.cornerRadius
                color: Style.normalFillFor(root.foreground, root.accent)
                borderSpec: Border.controlSpec("normal", root.foreground, root.accent)

                Text {
                  id: activeTaskText
                  textFormat: Text.PlainText
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  anchors.margins: Style.space(10)
                  text: root.focusService && root.focusService.taskDescription
                    ? root.focusService.taskDescription
                    : strings.t("focus.taskFallback")
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.body
                  horizontalAlignment: Text.AlignHCenter
                  wrapMode: Text.WordWrap
                }
              }

              Column {
                width: parent.width
                spacing: Style.space(6)

                PanelSectionHeader {
                  text: strings.t("focus.allowedApps")
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                }

                Text {
                  textFormat: Text.PlainText
                  visible: !root.focusService || root.focusService.sessionWhitelist.length === 0
                  width: parent.width
                  text: strings.t("focus.noWhitelistHint")
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                }

                Flow {
                  visible: !!root.focusService && root.focusService.sessionWhitelist.length > 0
                  width: parent.width
                  spacing: Style.space(6)

                  Repeater {
                    model: root.focusService ? root.focusService.sessionWhitelist : []

                    BorderSurface {
                      required property string modelData
                      readonly property var info: root.focusService ? root.focusService.resolveAppInfo(modelData) : ({ name: modelData })
                      implicitWidth: chipLabel.implicitWidth + Style.space(14)
                      implicitHeight: chipLabel.implicitHeight + Style.space(8)
                      radius: Style.cornerRadius
                      color: Style.selectedFillFor(root.foreground, root.accent)
                      borderSpec: Border.controlSpec("selected", root.foreground, root.accent)

                      Text {
                        id: chipLabel
                        textFormat: Text.PlainText
                        anchors.centerIn: parent
                        text: info.name
                        color: root.foreground
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.caption
                      }
                    }
                  }
                }
              }

              Text {
                textFormat: Text.PlainText
                width: parent.width
                text: strings.t("focus.distractionHint")
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
              }

              Row {
                width: parent.width
                spacing: Style.space(6)

                Button {
                  width: (parent.width - parent.spacing * 2) * 0.42
                  iconText: "󰐊"
                  text: strings.t("focus.continueFocus")
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  fontSize: Style.font.bodySmall
                  selected: true
                  onClicked: root.close()
                }

                Button {
                  visible: root.canPauseNow
                  width: (parent.width - parent.spacing * 2) * 0.27
                  iconText: "󰏤"
                  text: strings.t("focus.pauseFocus")
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  fontSize: Style.font.bodySmall
                  bordered: true
                  onClicked: root.submitPauseFocus()
                }

                Button {
                  visible: !root.earlyEndLocked
                  width: (parent.width - parent.spacing * 2) * 0.31
                  iconText: "󰓛"
                  text: strings.t("focus.endFocus")
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  fontSize: Style.font.bodySmall
                  bordered: true
                  onClicked: root.confirmEndOpen = true
                }
              }

              Text {
                visible: root.focusTargetMinutes > 0 || root.earlyEndLocked
                textFormat: Text.PlainText
                width: parent.width
                text: root.earlyEndLocked
                  ? strings.t("focus.earlyEndLocked").arg(root.formatCompactDuration(root.focusRemainingSecs))
                  : strings.t("focus.targetRemaining").arg(root.formatCompactDuration(root.focusRemainingSecs))
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
              }
            }

            // ---- C) PLANNING VIEW -----------------------------------------
            Column {
              visible: !root.isFocusing
              width: parent.width
              spacing: Style.space(10)

              // Active break banner if currently on break
              BorderSurface {
                visible: root.isOnBreak
                width: parent.width
                implicitHeight: breakRow.implicitHeight + Style.space(14)
                radius: Style.cornerRadius
                color: Style.selectedFillFor(root.foreground, root.accent)
                borderSpec: Border.controlSpec("selected", root.foreground, root.accent)

                Row {
                  id: breakRow
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  anchors.margins: Style.space(8)
                  spacing: Style.space(8)

                  Text {
                    textFormat: Text.PlainText
                    width: parent.width - endBreakBtn.width - parent.spacing
                    anchors.verticalCenter: parent.verticalCenter
                    text: strings.t("planning.breakInProgress").arg(Model.formatDurationClock(root.breakRemainingSecs))
                    color: root.foreground
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.bodySmall
                    font.bold: true
                    elide: Text.ElideRight
                  }

                  Button {
                    id: endBreakBtn
                    text: strings.t("planning.endBreak")
                    fontFamily: root.fontFamily
                    fontSize: Style.font.caption
                    foreground: root.foreground
                    bordered: true
                    onClicked: if (root.focusService) root.focusService.endBreak()
                  }
                }
              }

              PanelSectionHeader {
                text: strings.t("planning.nextTask")
                foreground: root.foreground
                fontFamily: root.fontFamily
              }

              TextField {
                id: taskField
                width: parent.width
                foreground: root.foreground
                accent: root.taskRequiredError ? root.urgent : root.accent
                placeholderText: strings.t("planning.taskPlaceholder")
                text: root.taskDraft
                onTextChanged: {
                  root.taskDraft = text
                  if (text.trim().length > 0) root.taskRequiredError = false
                }
                onAccepted: root.submitStartFocus()
                Keys.onEscapePressed: keyCatcher.forceActiveFocus()
              }

              Text {
                textFormat: Text.PlainText
                visible: root.taskRequiredError
                width: parent.width
                text: strings.t("planning.taskRequired")
                color: root.urgent
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                wrapMode: Text.WordWrap
              }

              // Recent task suggestions
              Column {
                visible: !!root.focusService && root.focusService.recentTasks.length > 0
                width: parent.width
                spacing: Style.space(6)

                Text {
                  textFormat: Text.PlainText
                  text: strings.t("planning.recentTasks")
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                }

                Flow {
                  width: parent.width
                  spacing: Style.space(6)

                  Repeater {
                    model: root.focusService ? root.focusService.recentTasks.slice(0, 4) : []

                    Button {
                      required property string modelData
                      text: Model.sanitizePlainText(modelData, 36)
                      fontFamily: root.fontFamily
                      fontSize: Style.font.caption
                      horizontalPadding: Style.space(8)
                      verticalPadding: Style.space(4)
                      foreground: root.foreground
                      bordered: true
                      onClicked: {
                        root.taskDraft = modelData
                        root.taskRequiredError = false
                      }
                    }
                  }
                }
              }

              // Apps needed header + search + list
              Row {
                width: parent.width
                spacing: Style.space(8)

                Column {
                  width: parent.width - planRefreshBtn.width - parent.spacing
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(2)

                  Row {
                    spacing: Style.space(6)
                    PanelSectionHeader {
                      text: strings.t("planning.appsNeeded")
                      foreground: root.foreground
                      fontFamily: root.fontFamily
                    }
                    Text {
                      textFormat: Text.PlainText
                      visible: root.planningWhitelist.length > 0
                      text: strings.tn("planning.selectedCount", root.planningWhitelist.length)
                        .arg(Commons.I18n.formatNumber(root.planningWhitelist.length))
                      color: root.accent
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                    }
                  }

                  Text {
                    textFormat: Text.PlainText
                    width: parent.width
                    text: strings.t("planning.appsHint")
                    color: root.dim
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    elide: Text.ElideRight
                  }
                }

                Button {
                  id: planRefreshBtn
                  iconText: "󰑐"
                  text: strings.t("planning.refresh")
                  fontFamily: root.fontFamily
                  fontSize: Style.font.caption
                  iconSize: Style.font.body
                  foreground: root.foreground
                  bordered: true
                  onClicked: if (root.focusService) root.focusService.refreshRunningApps()
                }
              }

              TextField {
                id: appSearchField
                width: parent.width
                foreground: root.foreground
                placeholderText: strings.t("planning.searchApps")
                text: root.appSearchQuery
                onTextChanged: root.appSearchQuery = text
                Keys.onEscapePressed: keyCatcher.forceActiveFocus()
              }

              Column {
                width: parent.width
                spacing: Style.space(4)

                readonly property var appsModel: root.combinedAppList(root.planningWhitelist, root.appSearchQuery)

                Text {
                  textFormat: Text.PlainText
                  visible: parent.appsModel.length === 0
                  width: parent.width
                  text: root.appSearchQuery.trim() !== ""
                    ? strings.t("planning.noMatchedApps")
                    : strings.t("planning.noRunningApps")
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                  horizontalAlignment: Text.AlignHCenter
                  topPadding: Style.space(8)
                  bottomPadding: Style.space(8)
                }

                Repeater {
                  model: parent.appsModel

                  AppCheckRow {
                    required property var modelData
                    width: parent.width
                    appItem: modelData
                    checked: Model.listContainsAppId(root.planningWhitelist, modelData.appId)
                    foreground: root.foreground
                    accent: root.accent
                    fontFamily: root.fontFamily
                    onToggled: root.togglePlanningApp(modelData.appId)
                  }
                }
              }

              PanelSeparator { foreground: root.foreground }

              // Take a break presets
              Column {
                visible: !root.isOnBreak
                width: parent.width
                spacing: Style.space(6)

                PanelSectionHeader {
                  text: strings.t("planning.takeBreak")
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                }

                Row {
                  width: parent.width
                  spacing: Style.space(4)

                  Repeater {
                    model: [5, 10, 15, 30, 45]

                    Button {
                      required property int modelData
                      width: (parent.width - customBreakBox.width - parent.spacing * 5) / 5
                      text: strings.t("duration.minutesShort").arg(Commons.I18n.formatNumber(modelData))
                      fontFamily: root.fontFamily
                      fontSize: Style.font.caption
                      horizontalPadding: Style.space(4)
                      foreground: root.foreground
                      bordered: true
                      onClicked: if (root.focusService) root.focusService.startBreak(modelData)
                    }
                  }

                  Row {
                    id: customBreakBox
                    width: Style.space(98)
                    spacing: Style.space(4)

                    TextField {
                      id: customBreakField
                      width: Style.space(60)
                      foreground: root.foreground
                      placeholderText: strings.t("planning.customMinutes")
                      inputMethodHints: Qt.ImhDigitsOnly
                      text: root.customBreakDraft
                      onTextChanged: root.customBreakDraft = text
                      onAccepted: root.submitCustomBreak()
                      Keys.onEscapePressed: keyCatcher.forceActiveFocus()
                    }

                    Button {
                      width: Style.space(34)
                      iconText: "󰐊"
                      tooltipText: strings.t("planning.startBreak")
                      foreground: root.foreground
                      fontFamily: root.fontFamily
                      bordered: true
                      onClicked: root.submitCustomBreak()
                    }
                  }
                }
              }

              // Session length: 0 keeps the session open-ended
              Column {
                width: parent.width
                spacing: Style.space(6)

                Text {
                  textFormat: Text.PlainText
                  width: parent.width
                  text: strings.t("planning.duration")
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                }

                Row {
                  width: parent.width
                  spacing: Style.space(6)

                  Repeater {
                    model: [
                      { minutes: 0, label: strings.t("planning.durationOpen") },
                      { minutes: 25, label: strings.t("duration.minutesShort").arg(Commons.I18n.formatNumber(25)) },
                      { minutes: 45, label: strings.t("duration.minutesShort").arg(Commons.I18n.formatNumber(45)) },
                      { minutes: 60, label: strings.t("duration.minutesShort").arg(Commons.I18n.formatNumber(60)) },
                      { minutes: 90, label: strings.t("duration.minutesShort").arg(Commons.I18n.formatNumber(90)) }
                    ]

                    Button {
                      required property var modelData
                      width: (parent.width - parent.spacing * 4) / 5
                      text: modelData.label
                      fontFamily: root.fontFamily
                      fontSize: Style.font.caption
                      horizontalPadding: Style.space(4)
                      foreground: root.foreground
                      bordered: true
                      selected: root.planningDurationDraft === modelData.minutes
                      onClicked: root.planningDurationDraft = modelData.minutes
                    }
                  }
                }
              }

              // Storage could not be read: the saved session is preserved, so no new session may start.
              Text {
                visible: root.storageBlocked
                textFormat: Text.PlainText
                width: parent.width
                text: strings.t("planning.storageBlocked")
                color: root.urgent
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                wrapMode: Text.WordWrap
              }

              // Primary CTA: Start Focus
              Button {
                width: parent.width
                iconText: "󰓾"
                text: strings.t("planning.startFocus")
                fontFamily: root.fontFamily
                fontSize: Style.font.subtitle
                foreground: root.foreground
                selected: true
                onClicked: root.submitStartFocus()
              }
            }
          }

          // =================================================================
          // TAB 2: HISTORY
          // =================================================================
          Column {
            id: historyTab
            visible: root.activeTab === "history"
            width: parent.width
            spacing: Style.space(10)

            Row {
              width: parent.width
              spacing: Style.space(6)

              Repeater {
                model: [
                  { id: "all", label: strings.t("history.all") },
                  { id: "focus", label: strings.t("history.focus") },
                  { id: "break", label: strings.t("history.break") }
                ]

                Button {
                  required property var modelData
                  width: (parent.width - parent.spacing * 2) / 3
                  text: modelData.label
                  fontFamily: root.fontFamily
                  fontSize: Style.font.caption
                  foreground: root.foreground
                  selected: root.historyFilter === modelData.id
                  bordered: root.historyFilter !== modelData.id
                  onClicked: root.historyFilter = modelData.id
                }
              }
            }

            readonly property var filteredSessions: Model.filterHistory(
              root.focusService ? root.focusService.historyItems : [],
              root.historyFilter
            )
            readonly property var dayGroups: Model.groupHistoryByDay(
              historyTab.filteredSessions,
              strings.t("history.today"),
              strings.t("history.yesterday"),
              root.labelLocale
            )

            Text {
              textFormat: Text.PlainText
              visible: historyTab.dayGroups.length === 0
              width: parent.width
              text: strings.t("history.empty")
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
              horizontalAlignment: Text.AlignHCenter
              topPadding: Style.space(18)
              bottomPadding: Style.space(18)
            }

            Repeater {
              model: historyTab.dayGroups

              Column {
                required property var modelData
                width: parent.width
                spacing: Style.space(6)

                PanelSectionHeader {
                  text: modelData.label
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                }

                Repeater {
                  model: modelData.items

                  BorderSurface {
                    required property var modelData
                    readonly property var session: modelData
                    readonly property bool isFocusItem: session.session_type === "focus"

                    width: parent.width
                    implicitHeight: histRowCol.implicitHeight + Style.space(14)
                    radius: Style.cornerRadius
                    color: Style.normalFillFor(root.foreground, root.accent)
                    borderSpec: Border.controlSpec("normal", root.foreground, root.accent)

                    Column {
                      id: histRowCol
                      anchors.left: parent.left
                      anchors.right: parent.right
                      anchors.verticalCenter: parent.verticalCenter
                      anchors.margins: Style.space(8)
                      spacing: Style.space(4)

                      Row {
                        width: parent.width
                        spacing: Style.space(6)

                        Text {
                          textFormat: Text.PlainText
                          text: isFocusItem ? "󰓾" : "󰅶"
                          color: isFocusItem ? root.accent : root.dim
                          font.family: root.fontFamily
                          font.pixelSize: Style.font.body
                          anchors.verticalCenter: parent.verticalCenter
                        }

                        Text {
                          textFormat: Text.PlainText
                          text: Model.formatTimeOfDay(session.started_at, root.labelLocale) + " - " + Model.formatTimeOfDay(session.ended_at, root.labelLocale)
                          color: root.dim
                          font.family: root.fontFamily
                          font.pixelSize: Style.font.caption
                          anchors.verticalCenter: parent.verticalCenter
                          width: parent.width - durLabel.implicitWidth - Style.space(28)
                          elide: Text.ElideRight
                        }

                        Text {
                          id: durLabel
                          textFormat: Text.PlainText
                          text: root.formatCompactDuration(session.duration_secs)
                          color: root.foreground
                          font.family: root.fontFamily
                          font.pixelSize: Style.font.caption
                          font.bold: true
                          anchors.verticalCenter: parent.verticalCenter
                        }
                      }

                      Text {
                        textFormat: Text.PlainText
                        visible: isFocusItem && String(session.task || "").trim() !== ""
                        width: parent.width
                        text: String(session.task || "")
                        color: root.foreground
                        font.family: root.fontFamily
                        font.pixelSize: Style.font.bodySmall
                        elide: Text.ElideRight
                      }
                    }
                  }
                }
              }
            }

            Button {
              visible: !!root.focusService && root.focusService.historyHasMore
              width: parent.width
              text: root.focusService && root.focusService.historyLoading
                ? strings.t("history.loading")
                : strings.t("history.loadMore")
              fontFamily: root.fontFamily
              foreground: root.foreground
              bordered: true
              onClicked: if (root.focusService) root.focusService.loadMoreHistory()
            }
          }

          // =================================================================
          // TAB 3: ANALYTICS
          // =================================================================
          Column {
            id: analyticsTab
            visible: root.activeTab === "analytics"
            width: parent.width
            spacing: Style.space(12)

            readonly property var analytics: root.focusService ? root.focusService.analyticsData : null
            readonly property var summary: analytics && analytics.summary ? analytics.summary : ({
              total_focus_secs: 0,
              total_break_secs: 0,
              total_sessions: 0
            })
            readonly property var trendPoints: analytics && Array.isArray(analytics.daily_trend) ? analytics.daily_trend : []
            readonly property var hourBuckets: {
              var all = analytics && Array.isArray(analytics.focus_hour_distribution) ? analytics.focus_hour_distribution : []
              return all.filter(function(b) { return Number(b.focus_secs || 0) > 0 })
            }
            readonly property var appRanking: {
              var raw = analytics && analytics.app_ranking ? analytics.app_ranking : null
              var rows = raw && Array.isArray(raw.items) ? raw.items : []
              var ranked = Model.rankAppUsage(rows, 8)
              return ranked.items.map(function(item) {
                var info = root.focusService ? root.focusService.resolveAppInfo(item.appId) : ({ name: item.appId, icon: "" })
                return {
                  appId: item.appId,
                  name: info.name || item.appId,
                  icon: info.icon || "",
                  seconds: item.seconds,
                  share: item.share
                }
              })
            }
            readonly property real appRankingMaxShare: {
              var max = 0
              for (var i = 0; i < analyticsTab.appRanking.length; i++) {
                max = Math.max(max, Number(analyticsTab.appRanking[i].share || 0))
              }
              return max > 0 ? max : 1
            }
            readonly property int maxTrendFocus: {
              var m = 1
              for (var i = 0; i < analyticsTab.trendPoints.length; i++) {
                var v = Number(analyticsTab.trendPoints[i].focus_secs || 0)
                if (v > m) m = v
              }
              return m
            }
            readonly property int maxHourFocus: {
              var m = 1
              for (var i = 0; i < analyticsTab.hourBuckets.length; i++) {
                var v = Number(analyticsTab.hourBuckets[i].focus_secs || 0)
                if (v > m) m = v
              }
              return m
            }

            Row {
              width: parent.width
              spacing: Style.space(6)

              Repeater {
                model: [
                  { label: strings.t("analytics.totalFocus"), value: root.formatCompactDuration(analyticsTab.summary.total_focus_secs) },
                  { label: strings.t("analytics.totalBreak"), value: root.formatCompactDuration(analyticsTab.summary.total_break_secs) },
                  { label: strings.t("analytics.totalSessions"), value: Commons.I18n.formatNumber(Number(analyticsTab.summary.total_sessions || 0)) }
                ]

                BorderSurface {
                  required property var modelData
                  width: (parent.width - parent.spacing * 2) / 3
                  implicitHeight: metricCol.implicitHeight + Style.space(14)
                  radius: Style.cornerRadius
                  color: Style.normalFillFor(root.foreground, root.accent)
                  borderSpec: Border.controlSpec("normal", root.foreground, root.accent)

                  Column {
                    id: metricCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.margins: Style.space(8)
                    spacing: Style.space(4)

                    Text {
                      textFormat: Text.PlainText
                      width: parent.width
                      text: modelData.label
                      color: root.dim
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      elide: Text.ElideRight
                    }

                    Text {
                      textFormat: Text.PlainText
                      width: parent.width
                      text: modelData.value
                      color: root.foreground
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.subtitle
                      font.bold: true
                      elide: Text.ElideRight
                    }
                  }
                }
              }
            }

            // 30-day trend bar chart
            Column {
              id: trendSection
              width: parent.width
              spacing: Style.space(6)
              property int hoveredIndex: -1

              Row {
                width: parent.width
                spacing: Style.space(6)

                PanelSectionHeader {
                  text: strings.t("analytics.dailyTrend")
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                  width: parent.width - trendHoverLabel.implicitWidth - parent.spacing
                }

                Text {
                  id: trendHoverLabel
                  textFormat: Text.PlainText
                  readonly property var pt: (trendSection.hoveredIndex >= 0 && trendSection.hoveredIndex < analyticsTab.trendPoints.length)
                    ? analyticsTab.trendPoints[trendSection.hoveredIndex]
                    : (analyticsTab.trendPoints.length > 0 ? analyticsTab.trendPoints[analyticsTab.trendPoints.length - 1] : null)
                  text: pt ? (pt.day + " · " + root.formatCompactDuration(pt.focus_secs)) : ""
                  color: root.accent
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                }
              }

              BorderSurface {
                width: parent.width
                implicitHeight: Style.space(104)
                radius: Style.cornerRadius
                color: Style.normalFillFor(root.foreground, root.accent)
                borderSpec: Border.controlSpec("normal", root.foreground, root.accent)

                Text {
                  textFormat: Text.PlainText
                  visible: analyticsTab.trendPoints.length === 0
                  anchors.centerIn: parent
                  text: strings.t("analytics.noData")
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                }

                Row {
                  visible: analyticsTab.trendPoints.length > 0
                  anchors.fill: parent
                  anchors.margins: Style.space(10)
                  spacing: Style.space(3)

                  Repeater {
                    model: analyticsTab.trendPoints

                    Item {
                      required property var modelData
                      required property int index
                      width: Math.max(4, (parent.width - parent.spacing * Math.max(0, analyticsTab.trendPoints.length - 1)) / Math.max(1, analyticsTab.trendPoints.length))
                      height: parent.height

                      readonly property real ratio: Math.max(0.06, Math.min(1, Number(modelData.focus_secs || 0) / analyticsTab.maxTrendFocus))

                      Rectangle {
                        anchors.bottom: parent.bottom
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: Math.max(3, parent.width)
                        height: Math.round(parent.height * ratio)
                        radius: Style.cornerRadius > 0 ? Math.min(Style.cornerRadius, Math.round(width / 2)) : 0
                        color: trendSection.hoveredIndex === index ? root.accent : Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.72)

                        Behavior on height { NumberAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic } }
                      }

                      MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        onEntered: trendSection.hoveredIndex = index
                        onExited: if (trendSection.hoveredIndex === index) trendSection.hoveredIndex = -1
                      }
                    }
                  }
                }
              }
            }

            // Hour distribution
            Column {
              width: parent.width
              spacing: Style.space(6)

              PanelSectionHeader {
                text: strings.t("analytics.hourDistribution")
                foreground: root.foreground
                fontFamily: root.fontFamily
              }

              Text {
                textFormat: Text.PlainText
                visible: analyticsTab.hourBuckets.length === 0
                width: parent.width
                text: strings.t("analytics.noData")
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
              }

              Repeater {
                model: analyticsTab.hourBuckets

                Row {
                  required property var modelData
                  width: parent.width
                  spacing: Style.space(8)
                  height: Style.space(22)

                  Text {
                    textFormat: Text.PlainText
                    width: Style.space(92)
                    anchors.verticalCenter: parent.verticalCenter
                    text: Model.formatHourRange(modelData.hour)
                    color: root.dim
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                  }

                  Rectangle {
                    width: parent.width - Style.space(92) - hourDurText.width - parent.spacing * 2
                    height: Style.space(6)
                    anchors.verticalCenter: parent.verticalCenter
                    radius: Style.cornerRadius > 0 ? height / 2 : 0
                    color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.12)

                    Rectangle {
                      width: Math.max(4, Math.round(parent.width * Math.min(1, Number(modelData.focus_secs || 0) / analyticsTab.maxHourFocus)))
                      height: parent.height
                      radius: parent.radius
                      color: root.accent
                    }
                  }

                  Text {
                    id: hourDurText
                    textFormat: Text.PlainText
                    width: Style.space(58)
                    horizontalAlignment: Text.AlignRight
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.formatCompactDuration(modelData.focus_secs)
                    color: root.foreground
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                  }
                }
              }
            }

            // Most used apps while focusing
            Column {
              width: parent.width
              spacing: Style.space(6)

              PanelSectionHeader {
                text: strings.t("analytics.appRanking")
                foreground: root.foreground
                fontFamily: root.fontFamily
              }

              Text {
                textFormat: Text.PlainText
                visible: analyticsTab.appRanking.length === 0
                width: parent.width
                text: strings.t("analytics.appRankingEmpty")
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
                wrapMode: Text.WordWrap
              }

              Repeater {
                model: analyticsTab.appRanking

                Row {
                  required property var modelData
                  width: parent.width
                  spacing: Style.space(8)
                  height: Style.space(24)

                  Image {
                    visible: status === Image.Ready && String(source) !== ""
                    width: Style.space(18)
                    height: Style.space(18)
                    sourceSize.width: Style.space(18)
                    sourceSize.height: Style.space(18)
                    source: modelData.icon ? modelData.icon : ""
                    anchors.verticalCenter: parent.verticalCenter
                    asynchronous: true
                  }

                  Text {
                    textFormat: Text.PlainText
                    width: Style.space(110)
                    anchors.verticalCenter: parent.verticalCenter
                    text: String(modelData.name || modelData.appId)
                    color: root.foreground
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    elide: Text.ElideRight
                  }

                  Rectangle {
                    width: parent.width - Style.space(18) - Style.space(110) - appShareText.width - parent.spacing * 3
                    height: Style.space(6)
                    anchors.verticalCenter: parent.verticalCenter
                    radius: Style.cornerRadius > 0 ? height / 2 : 0
                    color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.12)

                    Rectangle {
                      width: parent.width * Math.min(1, Number(modelData.share || 0) / analyticsTab.appRankingMaxShare)
                      height: parent.height
                      radius: parent.radius
                      color: root.accent
                    }
                  }

                  Text {
                    id: appShareText
                    textFormat: Text.PlainText
                    width: Style.space(92)
                    horizontalAlignment: Text.AlignRight
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.formatCompactDuration(modelData.seconds)
                        + " · " + Math.round(Number(modelData.share || 0) * 100) + "%"
                    color: root.foreground
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                  }
                }
              }
            }
          }

          // =================================================================
          // TAB 4: SETTINGS & DIAGNOSTICS
          // =================================================================
          Column {
            visible: root.activeTab === "settings"
            width: parent.width
            spacing: Style.space(10)

            Row {
              width: parent.width
              spacing: Style.space(8)

              Column {
                width: parent.width - settingsRefreshBtn.width - parent.spacing
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(2)

                PanelSectionHeader {
                  text: strings.t("settings.defaultApps")
                  foreground: root.foreground
                  fontFamily: root.fontFamily
                }
                Text {
                  textFormat: Text.PlainText
                  width: parent.width
                  text: strings.t("settings.defaultAppsHint")
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  wrapMode: Text.WordWrap
                }
              }

              Button {
                id: settingsRefreshBtn
                iconText: "󰑐"
                text: strings.t("planning.refresh")
                fontFamily: root.fontFamily
                fontSize: Style.font.caption
                iconSize: Style.font.body
                foreground: root.foreground
                bordered: true
                onClicked: if (root.focusService) root.focusService.refreshRunningApps()
              }
            }

            TextField {
              id: settingsSearchField
              width: parent.width
              foreground: root.foreground
              placeholderText: strings.t("planning.searchApps")
              Keys.onEscapePressed: keyCatcher.forceActiveFocus()
            }

            Column {
              width: parent.width
              spacing: Style.space(4)

              readonly property var appsModel: root.combinedAppList(root.settingsWhitelistDraft, settingsSearchField.text)

              Text {
                textFormat: Text.PlainText
                visible: parent.appsModel.length === 0
                width: parent.width
                text: strings.t("planning.noRunningApps")
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
                horizontalAlignment: Text.AlignHCenter
                topPadding: Style.space(8)
                bottomPadding: Style.space(8)
              }

              Repeater {
                model: parent.appsModel

                AppCheckRow {
                  required property var modelData
                  width: parent.width
                  appItem: modelData
                  checked: Model.listContainsAppId(root.settingsWhitelistDraft, modelData.appId)
                  foreground: root.foreground
                  accent: root.accent
                  fontFamily: root.fontFamily
                  onToggled: root.toggleSettingsApp(modelData.appId)
                }
              }
            }

            PanelSeparator { foreground: root.foreground }

            // Break reminder interval
            Column {
              width: parent.width
              spacing: Style.space(6)

              PanelSectionHeader {
                text: strings.t("settings.breakReminder")
                foreground: root.foreground
                fontFamily: root.fontFamily
              }

              Row {
                width: parent.width
                spacing: Style.space(4)

                Repeater {
                  model: [0, 25, 45, 60, 90]

                  Button {
                    required property int modelData
                    width: (parent.width - parent.spacing * 4) / 5
                    text: modelData === 0
                      ? strings.t("settings.breakReminderOff")
                      : strings.t("duration.minutesShort").arg(Commons.I18n.formatNumber(modelData))
                    fontFamily: root.fontFamily
                    fontSize: Style.font.caption
                    foreground: root.foreground
                    selected: root.settingsGoalDraft === modelData
                    bordered: root.settingsGoalDraft !== modelData
                    onClicked: root.settingsGoalDraft = modelData
                  }
                }
              }
            }

            // Toggles
            Row {
              width: parent.width
              spacing: Style.space(8)

              Text {
                textFormat: Text.PlainText
                width: parent.width - soundSwitch.width - parent.spacing
                anchors.verticalCenter: parent.verticalCenter
                text: strings.t("settings.soundAlerts")
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
              }

              ToggleSwitch {
                id: soundSwitch
                checked: root.settingsSoundDraft
                foreground: root.foreground
                accent: root.accent
                onToggled: root.settingsSoundDraft = !root.settingsSoundDraft
              }
            }

            Row {
              width: parent.width
              spacing: Style.space(8)

              Text {
                textFormat: Text.PlainText
                width: parent.width - blockSwitch.width - parent.spacing
                anchors.verticalCenter: parent.verticalCenter
                text: strings.t("settings.blockDistractions")
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
              }

              ToggleSwitch {
                id: blockSwitch
                checked: root.settingsBlockDraft
                foreground: root.foreground
                accent: root.accent
                onToggled: root.settingsBlockDraft = !root.settingsBlockDraft
              }
            }

            Row {
              width: parent.width
              spacing: Style.space(8)

              Column {
                width: parent.width - allowTempSwitch.width - parent.spacing
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(2)

                Text {
                  textFormat: Text.PlainText
                  width: parent.width
                  text: strings.t("settings.allowTempPass")
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                }

                Text {
                  textFormat: Text.PlainText
                  width: parent.width
                  text: strings.t("settings.allowTempPassHint")
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  wrapMode: Text.WordWrap
                }
              }

              ToggleSwitch {
                id: allowTempSwitch
                checked: root.settingsAllowTempDraft
                foreground: root.foreground
                accent: root.accent
                onToggled: root.settingsAllowTempDraft = !root.settingsAllowTempDraft
              }
            }

            Row {
              width: parent.width
              spacing: Style.space(8)

              Column {
                width: parent.width - allowPauseSwitch.width - parent.spacing
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(2)

                Text {
                  textFormat: Text.PlainText
                  width: parent.width
                  text: strings.t("settings.allowPause")
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                }

                Text {
                  textFormat: Text.PlainText
                  width: parent.width
                  text: strings.t("settings.allowPauseHint")
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  wrapMode: Text.WordWrap
                }
              }

              ToggleSwitch {
                id: allowPauseSwitch
                checked: root.settingsAllowPauseDraft
                foreground: root.foreground
                accent: root.accent
                onToggled: root.settingsAllowPauseDraft = !root.settingsAllowPauseDraft
              }
            }

            Row {
              width: parent.width
              spacing: Style.space(8)

              Column {
                width: parent.width - allowEarlyEndSwitch.width - parent.spacing
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(2)

                Text {
                  textFormat: Text.PlainText
                  width: parent.width
                  text: strings.t("settings.allowEarlyEnd")
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                }

                Text {
                  textFormat: Text.PlainText
                  width: parent.width
                  text: strings.t("settings.allowEarlyEndHint")
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  wrapMode: Text.WordWrap
                }
              }

              ToggleSwitch {
                id: allowEarlyEndSwitch
                checked: root.settingsAllowEarlyEndDraft
                foreground: root.foreground
                accent: root.accent
                onToggled: root.settingsAllowEarlyEndDraft = !root.settingsAllowEarlyEndDraft
              }
            }

            Row {
              width: parent.width
              spacing: Style.space(8)

              Column {
                width: parent.width - focusDurationBox.width - parent.spacing
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(2)

                Text {
                  textFormat: Text.PlainText
                  width: parent.width
                  text: strings.t("settings.focusDuration")
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.bodySmall
                }

                Text {
                  textFormat: Text.PlainText
                  width: parent.width
                  text: strings.t("settings.focusDurationHint")
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  wrapMode: Text.WordWrap
                }
              }

              TextField {
                id: focusDurationBox
                width: Style.space(72)
                foreground: root.foreground
                placeholderText: strings.t("planning.customMinutes")
                inputMethodHints: Qt.ImhDigitsOnly
                text: root.settingsFocusDurationDraft > 0 ? String(root.settingsFocusDurationDraft) : ""
                onTextChanged: root.settingsFocusDurationDraft = Model.clampFocusMinutes(text)
              }
            }

            Column {
              width: parent.width
              spacing: Style.space(6)

              Text {
                textFormat: Text.PlainText
                width: parent.width
                text: strings.t("settings.barSection")
                color: root.foreground
                font.family: root.fontFamily
                font.pixelSize: Style.font.bodySmall
              }

              Text {
                textFormat: Text.PlainText
                width: parent.width
                text: strings.t("settings.barSectionHint")
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
                wrapMode: Text.WordWrap
              }

              Row {
                width: parent.width
                spacing: Style.space(4)

                Repeater {
                  model: root.focusService ? root.focusService.barSections : []

                  Button {
                    required property string modelData
                    width: (parent.width - parent.spacing * 5) / 6
                    text: strings.t("settings.section." + modelData)
                    fontFamily: root.fontFamily
                    fontSize: Style.font.caption
                    horizontalPadding: Style.space(2)
                    foreground: root.foreground
                    bordered: true
                    selected: root.focusService && root.focusService.barSection === modelData
                    onClicked: if (root.focusService) root.focusService.setBarSection(modelData)
                  }
                }
              }
            }

            Button {
              width: parent.width
              iconText: "󰄬"
              text: strings.t("settings.save")
              fontFamily: root.fontFamily
              foreground: root.foreground
              selected: true
              onClicked: root.submitSaveSettings()
            }

            PanelSeparator { foreground: root.foreground }

            // Diagnostics / Self-check
            Column {
              width: parent.width
              spacing: Style.space(6)

              PanelSectionHeader {
                text: strings.t("settings.selfCheck")
                foreground: root.foreground
                fontFamily: root.fontFamily
              }

              Row {
                width: parent.width
                spacing: Style.space(8)
                Text {
                  textFormat: Text.PlainText
                  text: strings.t("settings.monitoring")
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  width: Style.space(130)
                }
                Text {
                  textFormat: Text.PlainText
                  text: root.focusService && root.focusService.lastFrontmost
                    ? ("OK · " + Model.sanitizePlainText(root.focusService.lastFrontmost, 40))
                    : strings.t("settings.monitoringWait")
                  color: root.focusService && root.focusService.lastFrontmost ? root.accent : root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  width: parent.width - Style.space(130) - parent.spacing
                  horizontalAlignment: Text.AlignRight
                  elide: Text.ElideRight
                }
              }

              Row {
                width: parent.width
                spacing: Style.space(8)
                readonly property var monitors: Hyprland.monitors ? Hyprland.monitors.values : []
                Text {
                  textFormat: Text.PlainText
                  text: strings.t("settings.displays")
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  width: Style.space(130)
                }
                Text {
                  textFormat: Text.PlainText
                  text: strings.tn("settings.displayCount", parent.monitors.length)
                    .arg(Commons.I18n.formatNumber(parent.monitors.length))
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  width: parent.width - Style.space(130) - parent.spacing
                  horizontalAlignment: Text.AlignRight
                }
              }

              Row {
                width: parent.width
                spacing: Style.space(8)
                Text {
                  textFormat: Text.PlainText
                  text: strings.t("settings.version")
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  width: Style.space(130)
                }
                Text {
                  textFormat: Text.PlainText
                  text: "v1.0.0"
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  width: parent.width - Style.space(130) - parent.spacing
                  horizontalAlignment: Text.AlignRight
                }
              }

              Row {
                width: parent.width
                spacing: Style.space(8)

                Button {
                  width: (parent.width - parent.spacing) / 2
                  iconText: "󰕾"
                  text: strings.t("settings.testSound")
                  fontFamily: root.fontFamily
                  fontSize: Style.font.caption
                  foreground: root.foreground
                  bordered: true
                  onClicked: if (root.focusService) root.focusService.testSound()
                }

                Button {
                  width: (parent.width - parent.spacing) / 2
                  iconText: "󰂚"
                  text: strings.t("settings.testNotification")
                  fontFamily: root.fontFamily
                  fontSize: Style.font.caption
                  foreground: root.foreground
                  bordered: true
                  onClicked: if (root.focusService) root.focusService.testNotification()
                }
              }
            }
          }
        }
      }

      ConfirmDialog {
        id: confirmDialog
        anchors.fill: parent
        opened: root.confirmEndOpen
        message: strings.t("focus.confirmEnd")
        background: Commons.Color.popups.background
        foreground: root.foreground
        selectedText: root.accent
        fontFamily: root.fontFamily
        onCanceled: root.confirmEndOpen = false
        onConfirmed: root.submitEndFocus()
      }
    }
  }

  component AppCheckRow: CursorSurface {
    id: rowRoot
    property var appItem: ({ appId: "", name: "", icon: "" })
    property bool checked: false
    property string fontFamily: Style.font.family
    signal toggled()

    implicitHeight: Style.space(34)
    current: checked
    bordered: true

    Row {
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      anchors.leftMargin: Style.space(8)
      anchors.rightMargin: Style.space(8)
      spacing: Style.space(8)

      BorderSurface {
        width: Style.space(16)
        height: Style.space(16)
        anchors.verticalCenter: parent.verticalCenter
        radius: Style.cornerRadius > 0 ? Math.min(Style.cornerRadius, Style.space(4)) : 0
        color: rowRoot.checked ? Style.selectedFillFor(rowRoot.foreground, rowRoot.accent) : "transparent"
        borderSpec: Border.controlSpec(rowRoot.checked ? "selected" : "normal", rowRoot.foreground, rowRoot.accent)

        Text {
          textFormat: Text.PlainText
          visible: rowRoot.checked
          anchors.centerIn: parent
          text: "󰄬"
          color: rowRoot.accent
          font.family: rowRoot.fontFamily
          font.pixelSize: Style.font.caption
          font.bold: true
        }
      }

      Image {
        visible: status === Image.Ready && String(source) !== ""
        width: Style.space(18)
        height: Style.space(18)
        sourceSize.width: Style.space(18)
        sourceSize.height: Style.space(18)
        source: rowRoot.appItem && rowRoot.appItem.icon ? rowRoot.appItem.icon : ""
        anchors.verticalCenter: parent.verticalCenter
        asynchronous: true
      }

      Text {
        textFormat: Text.PlainText
        anchors.verticalCenter: parent.verticalCenter
        width: parent.width - Style.space(52)
        text: (rowRoot.appItem ? rowRoot.appItem.name : "") + (rowRoot.appItem && rowRoot.appItem.appId && rowRoot.appItem.name !== rowRoot.appItem.appId ? " (" + rowRoot.appItem.appId + ")" : "")
        color: rowRoot.foreground
        font.family: rowRoot.fontFamily
        font.pixelSize: Style.font.bodySmall
        elide: Text.ElideRight
      }
    }

    MouseArea {
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onEntered: rowRoot.hasCursor = true
      onExited: rowRoot.hasCursor = false
      onClicked: rowRoot.toggled()
    }
  }
}
