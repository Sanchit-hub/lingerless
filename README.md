<p align="center"><img src="docs/icon.png" width="128" alt="Lingerless icon"></p>

# Lingerless

[![CI](https://github.com/Sanchit-hub/lingerless/actions/workflows/ci.yml/badge.svg)](https://github.com/Sanchit-hub/lingerless/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

**Quit the Mac apps that Force Quit can't see.**

The Force Quit window (⌘⌥⎋) only lists apps with a Dock icon. It leaves out menu-bar apps such as Cloudflare WARP, along with background helpers, widgets, and agents that launchd restarts. To quit those today you either hunt for each app's own Quit menu, or dig through Activity Monitor's 400+ processes.

Lingerless is a small native menu-bar app plus a CLI. It:

- **lists only what you care about**, grouped as *Menu-bar apps* and *Background helpers*, with icons and readable names. Dock apps and macOS system processes are hidden unless you ask for them.
- **quits gracefully first.** It sends the same Quit request as the app's own Quit menu (`NSRunningApplication.terminate()`). If the app is still running after a few seconds, it offers **Force Quit**.
- **has multi-select and "Quit all menu-bar apps"**. Your **keep list** is skipped (for example, keep WARP and quit everything else).
- **won't quit what it shouldn't.** A built-in protected list covers Finder, Dock, WindowServer, loginwindow, Control Centre, every macOS process, common security and device-management agents (CrowdStrike, SentinelOne, Jamf, Kandji and more), and **helpers of apps that are still running**. For example, it says "Part of Google Chrome. Quit Google Chrome instead" rather than killing Chrome's helper.
- **tells you when an app comes back.** After each quit it watches for a couple of seconds. If launchd (or a watchdog) restarts the app, you see "came back by itself", not a false "quit".
- **explains why something is running** (`lingerless why <app>`). It shows the LaunchAgents, LaunchDaemons, embedded login items and loaded launchd jobs tied to the app, and marks which ones restart it (`KeepAlive`).
- **stops relaunching, reversibly.** For your own `~/Library/LaunchAgents` jobs it can run `launchctl disable` and `bootout`, and it prints the undo command. For anything that needs admin rights, it prints the `sudo` commands for you to run. It never runs sudo itself.

![Lingerless panel](docs/screenshot.png)

## How it compares (honestly)

| Tool | Shows menu-bar / background apps | Graceful → force | Keep list | Protects system/security | Explains relaunch / launchd | Free & open source |
|---|---|---|---|---|---|---|
| Force Quit window (⌘⌥⎋) | ✗ | force only | ✗ | n/a | ✗ | built in |
| Activity Monitor | ✓ (everything, noisy) | ✓ | ✗ | ✗ | ✗ | built in |
| `killall` / `pkill` | ✓ if you know the name | SIGTERM/SIGKILL | ✗ | ✗ | ✗ | built in |
| QuitAll (Setapp) | ✓ visible + background | ✓ | ✓ | some | ✗ | paid subscription |
| "Quit All Apps" / OneClick QuitAll (App Store) | mostly Dock apps | – | exclude list | – | ✗ | varies |
| Raycast "Quit Application" | Dock apps (extensions vary) | – | – | – | ✗ | free, closed source |
| System Settings › Login Items | ✗ (only what starts at login) | ✗ | – | – | partly | built in |
| **Lingerless** | ✓ grouped, system hidden | ✓ | ✓ | ✓ | ✓ | ✓ MIT |

QuitAll is the closest match. If you already pay for Setapp, it covers most of the quitting part. What Lingerless adds is the *why*: it tells you which launchd job restarts an app, catches the restart when it happens, and turns that job off reversibly. It also has a scriptable CLI and refuses to touch helpers of running apps or security agents.

## Install

**Download:** grab `Lingerless-<version>.zip` from [Releases](https://github.com/Sanchit-hub/lingerless/releases), unzip it, and drag **Lingerless.app** into **Applications**. It runs on macOS 14 or later, on both Apple silicon and Intel.

**First launch:** Lingerless is open source and not notarized by Apple yet, so macOS will say it "can't verify" the app. To open it once:

1. Double-click Lingerless.app and close the warning.
2. Open **System Settings › Privacy & Security**, scroll down, and click **Open Anyway** next to Lingerless.

If you'd rather use Terminal, run this once after moving the app:

```bash
xattr -dr com.apple.quarantine /Applications/Lingerless.app
```

After that, a moon icon appears in the menu bar. The ⚙︎ menu has:

- **Open at login**
- **Copy command-line install command**, which gives you a `sudo ln -s …` line to paste in Terminal so `lingerless` works everywhere. Lingerless never runs sudo itself.

### Build from source

Needs macOS 14+ and Xcode 16 or later (Swift 6 toolchain).

```bash
git clone https://github.com/Sanchit-hub/lingerless.git && cd lingerless
swift test                      # unit tests
./Scripts/make-app.sh           # universal build/Lingerless.app + build/Lingerless-<version>.zip
open build/Lingerless.app
```

`ARCH=native ./Scripts/make-app.sh` builds faster for this Mac only. Set `SIGN_ID="Developer ID Application: …"` to sign with a real certificate.

To run it straight from source, use `swift run LingerlessApp`; add `--window` to open the panel as a normal window. To run the CLI from source, use `swift run lingerless …`.

## CLI

```text
lingerless list [--all] [--json]
lingerless quit <name|bundle id|pid>... [--force]
lingerless quit-background [--except a,b] [--include-helpers] [--force] [--dry-run] [--yes]
lingerless why <app>
lingerless disable-relaunch <app> [--apply]
lingerless keep [add|remove] [<app>]
```

Example on a real Mac:

```text
$ lingerless list
Menu-bar apps (3)
    1507  Cloudflare WARP  com.cloudflare.1dot1dot1dot1.macos
   27640  Kivi  ai.sarvam.Kivi
    2455  Vorssaint  com.vorssaint.utils

Background helpers (7)
    2152  Google Chrome Helper (Aperitif)  com.google.Chrome.helper  [🔒 Part of Google Chrome. Quit Google Chrome instead]
    ...

$ lingerless why warp
Cloudflare WARP  pid 1507  com.cloudflare.1dot1dot1dot1.macos
Group: Menu-bar apps
• LaunchDaemon (root): com.cloudflare.1dot1dot1dot1.macos.warp.daemon — runs a companion program from the same app
    runs /Applications/Cloudflare WARP.app/Contents/Resources/CloudflareWARP
```

That last line matters. Quitting the WARP menu-bar app does **not** stop the WARP VPN daemon, which runs as root under launchd. Lingerless shows you this instead of pretending.

## In the menu-bar app

- Tick rows, then **Quit selected**. You can also press **Quit** on a single row.
- A row that didn't quit in time gets a red **Force Quit** button.
- An orange ↻ means launchd will restart the app after you quit it.
- Right-click a row for **Add to keep list**, **Force Quit**, **Stop it relaunching…**, **Show in Finder**, or **Copy bundle id**.
- **Quit all menu-bar apps** quits everything in *Menu-bar apps* except protected apps and your keep list. The keep list is shared with the CLI and stored in `~/Library/Application Support/Lingerless/keep-list.json`.

## Honest limits

- **It sees apps, not every process.** The list comes from `NSWorkspace.runningApplications`. Pure command-line daemons (for example the root `CloudflareWARP` daemon, `node` servers, or Docker's VM) are not listed. Use `ps` or Activity Monitor for those.
- **"Menu-bar app" is a best guess.** macOS does not tell other apps whether an app owns a status item. Lingerless calls any top-level `LSUIElement` (accessory) app a menu-bar app. A few of those have no icon at all.
- **Root processes can't be quit without admin.** Lingerless runs as you. It never asks for your password and never runs `sudo`.
- **Login items are only partly visible.** Lingerless reads LaunchAgent/LaunchDaemon plists, agents embedded in app bundles, and `launchctl list`. It cannot read the full Background Task Management database (`sfltool dumpbtm` needs root). Apps launched at login by the system (labelled `application.*` in launchd) are not counted as "relaunching". For those, "Stop it relaunching…" opens *System Settings › General › Login Items & Extensions*.
- **The relaunch check is a short watch.** It looks for about 2–3 seconds after a quit. An app restarted later by its own watchdog will not be caught.
- **The protected list is a fixed list.** It covers the common security vendors, not all of them. If your company's agent isn't on it, add it to your keep list. Better still, open an issue.
- **Graceful quit can be ignored.** Some background-only apps ignore the Quit Apple Event. Lingerless then sends `SIGTERM`, and if the app still runs after the timeout it asks you before force quitting.
- **Not notarized (yet).** Release builds are signed ad hoc, so macOS asks you to approve the first launch (see Install). Notarizing needs a paid Apple Developer ID.
- Tested on macOS 27 (Apple silicon) only.

## How it was checked

- `swift test` runs 32 tests covering classification (menu-bar vs helper vs system vs visible, nested helpers, app extensions), the protected list (core processes, security vendors, case-insensitive matching, helpers of running apps vs orphaned helpers, self), batch selection with the keep list, keep-list storage, readable names for look-alike helpers (two Sparkle "Updater" apps), launchd plist parsing, `launchctl list` parsing, and relaunch-disable plans.
- On a real Mac with Cloudflare WARP running:
  - `./Scripts/make-fixtures.sh` builds two throwaway `LSUIElement` apps. **FakeTray** showed up under *Menu-bar apps* next to WARP, and both `lingerless quit FakeTray` and the app's *Quit selected* button quit it gracefully.
  - **FakeSticky**, run from a temporary `KeepAlive` LaunchAgent, was marked ↻. `lingerless quit` reported "came back by itself (new pid …)". After `lingerless disable-relaunch FakeSticky --apply` it stayed gone. The temporary agent was then removed.

## Contributing

Issues and pull requests are welcome, especially:

- security or MDM agents missing from the protected list (see `Sources/LingerlessCore/Protection.swift`)
- apps that Lingerless puts in the wrong group

Please run `swift test` before opening a PR.

## License

MIT © Sanchit Thareja
