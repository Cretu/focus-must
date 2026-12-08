# Focus Must for Omarchy

An intentional focus timer, app whitelist blocker, multi-monitor shield, break timer, session history, and analytics plugin for the **Omarchy Shell** (`Quickshell` + `Hyprland`).

Part of the [Focus Must](https://github.com/Cretu/focus-must) project ([Product Page](https://cretu.github.io/focus-must/omarchy.html)).

- **Plugin ID**: `io.github.cretu.focus-must`
- **Kinds**: `service`, `bar-widget`
- **License**: [MIT](./LICENSE)

![Focus Must shielding a display that shows a non-whitelisted app](./preview.png)

| Plan | Focus | Analytics |
|---|---|---|
| ![Planning view](./screenshots/planning.png) | ![Focusing view](./screenshots/focusing.png) | ![Analytics with app ranking](./screenshots/analytics.png) |

## Features

- **Plan First, Then Focus**: Require a clear task description before starting a focus session; quick-fill from recent tasks.
- **App Whitelist Control**: Pick allowed apps from currently running Hyprland windows (with search and default whitelist presets).
- **Multi-Monitor Layer Shield**: Independently checks each display's active workspace (including special workspaces such as `special:minimized` when they are shown). When a pre-existing non-whitelisted app is visible in the foreground of any display, that display is covered with a full-screen `WlrLayer.Overlay` shield that captures all pointer input (nothing underneath can be clicked or scrolled). The shield on the focused display also holds `WlrKeyboardFocus.Exclusive`, so the blocked app underneath can never be typed into; shields on other displays stay keyboard-less so they cannot pull focus across screens. The shield shows the live timer, task, offending app(s), and quick actions (`Got it` — tucks the app into the minimized dock, `Pause Focus`, and optionally `Allow 2m`).
- **System-Level New Launch Blocking**: Intercepts `openwindow` events during focus and immediately closes newly launched non-whitelisted windows via Hyprland (`hl.dsp.window.close`), showing a desktop notification and optional alert sound.
- **Configurable Temporary Pass**: Users control whether the **Allow temporary pass (2m)** option appears on shield overlays, notification actions, and IPC (`allow_temp_pass`).
- **Pause & Resume**: Pause distraction blocking at any time, adjust the session whitelist, and resume without counting paused time toward elapsed focus duration.
- **Session Rules You Control**: Per-user settings decide whether pausing is allowed, whether a session may end before its target length, and the default focus length (`0` = open-ended). A session that reaches its target length ends itself, records itself, and notifies you.
- **Bar Position**: Move the widget between bar sections (`left`, `centerBegin`, `center`, `centerEnd`, `right`, `tray`) from Settings — it uses Omarchy's own `omarchy bar move`.
- **Breaks & Reminders**: Preset (`5m`, `10m`, `15m`, `30m`, `45m`) and custom break timers (`1–480m`), plus periodic break reminders (`25m`, `45m`, `60m`, `90m`).
- **History & Analytics**: Day-grouped session history (`All` / `Focus` / `Break` filters, pagination) and analytics (total focus/break time, session count, 30-day trend, 24-hour distribution).
- **App Usage Ranking**: Foreground time per app is recorded during focus and shown as a ranked list with shares, so you can see what actually filled your sessions.
- **Live Bilingual UI**: Follows Omarchy's language setting live (`en`, `zh-CN`) and adapts to the active Omarchy theme and bar orientation (`horizontal` / `vertical`).
- **Local-First Storage**: Shares `~/.focusmust/history.db` (SQLite) with the Focus Must desktop app; plugin settings and active session state live in `~/.focusmust/omarchy-settings.json` and `~/.focusmust/omarchy-session.json`. Per-app focus usage lives in the plugin's own `~/.focusmust/omarchy-usage.db`, so the shared history schema is never touched.
- **Private On-Disk Data**: The plugin keeps `~/.focusmust/` at mode `0700` and its data files (including SQLite `-wal` / `-shm` / `-journal` sidecars) at mode `0600`, tightening pre-existing files on every run. JSON writes are atomic and go through unique `0600` temporary files, and the helper process runs with `umask 077`. Storage **fails closed**: before any read or write the helper verifies that the data directory and data files are real (not symlinks), owned by the current user, and private; if that boundary cannot be established it refuses to touch session data and returns a `storage_unavailable` error instead of writing through an unsafe path.
- **Session Safety**: Settings and the saved session are restored independently of the usage and history databases, so an unreadable auxiliary file never hides a running session. If the session or settings file exists but cannot be read or parsed, it is reported as an error instead of being treated as empty: the service blocks every session write (`storage_blocked`) and storage refuses to replace the damaged file, so nothing is overwritten. Run `reloadStorage` (or restart the shell) after repairing storage.

## Why Focus Must

Most bar timers only count down. Focus Must enforces the plan you wrote:

| | Plain Pomodoro timers | Focus Must |
|---|---|---|
| Distracting app already on screen | Ignored | The whole display is covered by a layer shield; pointer and keyboard stop at the shield |
| Distracting app launched mid-session | Ignored | Closed at the compositor level, with a notification |
| Multiple displays | — | Every display is checked independently; only screens showing blocked apps are shielded |
| Whitelist | — | Picked from your running windows, per session, with an optional 2-minute pass |
| Session rules | Fixed | You decide whether pausing is allowed, the session length, and whether it may end early |
| What you actually used | — | Per-app foreground time is recorded and ranked in Analytics |
| Your data | App-specific | Shares `~/.focusmust/history.db` with the Focus Must desktop app; files stay `0700` / `0600` |

## Dependencies

- **Omarchy Shell** (`Quickshell` + `Hyprland`)
- **Python 3** (`python3`, standard library `sqlite3` / `json` — no third-party pip packages required)
- **Omarchy notification CLI**: `omarchy-notification-send` (ships with Omarchy)
- **Optional audio playback**: `paplay` (`libpulse` / `pulseaudio-utils`) or `pw-play` (`pipewire`) for sound alerts using standard FreeDesktop stereo sound files (`/usr/share/sounds/freedesktop/stereo/*.oga`)

## Installation

Install directly from GitHub with the Omarchy CLI:

```bash
omarchy plugin add https://github.com/Cretu/omarchy-focus-must.git --enable
```

Or install without enabling immediately, then place it on a specific bar section:

```bash
omarchy plugin add https://github.com/Cretu/omarchy-focus-must.git
omarchy plugin enable io.github.cretu.focus-must --section right
```

## Removal

Disable and remove the plugin cleanly with:

```bash
omarchy plugin disable io.github.cretu.focus-must
omarchy plugin remove io.github.cretu.focus-must --yes
```

Local history and settings in `~/.focusmust/` are preserved on removal; delete `~/.focusmust/omarchy-settings.json` and `~/.focusmust/omarchy-session.json` (or `~/.focusmust/`) if you also want to remove local data.

## Usage & Shell IPC

- **Left-click bar widget**: Open/close the Focus Must panel (`Focus` / `History` / `Analytics` / `Settings`).
- **Right-click bar widget**: Quick pause/resume during focus, or end break during a break.
- **IPC commands** (usable from keybindings or scripts):

```bash
omarchy-shell shell toggle io.github.cretu.focus-must
omarchy-shell io.github.cretu.focus-must status
omarchy-shell io.github.cretu.focus-must start "Write release notes" "foot,code"
omarchy-shell io.github.cretu.focus-must startTimed "Write release notes" "foot,code" 45
omarchy-shell io.github.cretu.focus-must pause
omarchy-shell io.github.cretu.focus-must resume
omarchy-shell io.github.cretu.focus-must stop
omarchy-shell io.github.cretu.focus-must startBreak 5
omarchy-shell io.github.cretu.focus-must endBreak
omarchy-shell io.github.cretu.focus-must reloadStorage
```

`start` uses the saved default length; `startTimed` takes the length in minutes as a third argument (`0` uses the saved default). `pause` answers `pause_disabled` when pausing is turned off, and `stop` answers `early_end_locked` while early ending is disabled and the target length has not been reached.

`reloadStorage` retries storage after it was repaired and clears the blocked state on success.

Diagnostics (read-only): `omarchy-shell io.github.cretu.focus-must debug` prints what the shield would currently cover per display — screens, active/special workspaces, blocked apps, whitelist state, and every parsed toplevel.

## Development & Tests

Run the unit and validation checks locally:

```bash
node tests/test_model.mjs
python3 -m unittest discover -s tests -v
omarchy plugin validate .
```

## Marketplace sync

The marketplace never promotes a new commit on its own, so releases are promoted by workflow:

- `.github/workflows/marketplace-verification.yml` runs when a **release is published**, when a **`v*` tag is pushed**, and on **manual dispatch**. It resolves the exact HEAD and opens a *Verify and publish a newer upstream commit* request.
- The bot then runs compatibility validation and the automated security baseline for that commit; a marketplace maintainer applies `approved-and-verified`, and publication replaces the verified snapshot. Until then the listing shows *Update unverified*.
- One repository secret is required: `MARKETPLACE_TOKEN`, a token that may open issues on `omacom/omarchy-plugin-marketplace`. Without it the workflow fails and opens a reminder issue in this repository.
- The same request can be made locally with `scripts/request-marketplace-verification.sh` (`--dry-run` prints exactly what would be sent).

## License

Released under the [MIT License](./LICENSE).
