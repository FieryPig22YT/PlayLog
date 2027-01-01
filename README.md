# Playlog

Playlog is a **local Windows desktop app** that tracks game playtime on the PC it runs on. Tracking stays on-device at `127.0.0.1`. Optional **Online** cloud features (account, friends, library sync) talk to a separate hosted API when you sign in.

## Quick start (Windows)

1. Open [https://playlog-online.vercel.app](https://playlog-online.vercel.app) and download **Playlog-Setup.exe**. Run it. The installer puts Playlog in `%LOCALAPPDATA%\Playlog`, adds a Start menu shortcut, and can add a desktop shortcut. Uninstall from the Start menu. The same installer is also on the [latest GitHub Release](https://github.com/FieryPig22YT/PlayLog/releases/latest) while the repository stays public.
2. Playlog updates itself from inside the app. If an update does not finish, download **Playlog-Setup.exe** from the same page and run it again. It installs over the existing copy and leaves the library in `data/` alone. **Playlog.exe** is only the desktop host, for an install that already has the rest of the files. The repository source zip is not the installer.
3. Playlog opens in its own window. The window loads the UI from the local tracker at `http://127.0.0.1:48123/`. If that window fails to start, Playlog restarts itself once, then asks whether to restart again. It does not open Edge or a browser.
4. Closing the window leaves Playlog in the **system tray** so time keeps counting. While a game is running, hover over the tray icon or open its menu to see the current session time. The hidden or minimized window lets the page release memory, and extra work such as cover lookups waits until the window is open again. Quit from the tray to stop tracking.

## Using the app

The sidebar opens Library, Board, Activity, Online, Add game, Settings, and Feedback. In a narrow window the sidebar becomes a top bar, and its menu button opens the rest: totals, themes, tracking and Discord status, backup tools, language, and version. A language menu in the sidebar, and again in Settings, sets the app language. Each choice shows its flag. The choice is saved on this PC. With no saved choice, Playlog stays in English. Arabic, Hebrew, Persian, and Urdu lay out right to left.

- **Library** lists your games, hours, and covers. Sort by last played, most played (hours), name, rating, or recently added; pinned games stay at the top. Playlog shows a warning if an automatic tracking session remains open after the game's process closes. Games marked **Playing** whose sessions ended normally show no warning. The **Playing** status and the 30-day rule that moves inactive games to Backlog are unchanged. Filters cover status, favorites, and games that are not installed. The shelf keeps every game card visible while scrolling and loads or unloads covers near the current scroll position.
- **Search for missing games** rescans Steam, Epic, GOG, Riot, Xbox, and the other launchers Playlog already knows, then adds installed games that are not in the library yet. The button says **Searching…** while that runs. Games you removed stay out. Owned games that are not installed are left for the normal scan and wishlist path. Every installed title, including tools such as Source SDK Base 2007, is added, scanned, and given playtime the same way as other games.
- **Search for missing covers** looks up art for games that do not have a cover yet. Lookup uses Steam, Epic, GOG, and the web, including Riot, Xbox, and other launchers that have no store art of their own. A started lookup finishes instead of stopping after the first store. Missing covers are filled in small parallel batches. Games that already have a saved cover are skipped. Timeouts are retried. Titles with no art, including tools, stay blank after a bounded search. The button says **Searching…** while that runs. Open a game to search for a new cover or pick a file.
- **Add game** can scan this PC, find a title by name or Steam App ID, or add an exe or shortcut yourself.
- **Board** holds records, achievements, goals, missions, and counters. **Activity** lists recent sessions and a recap for the current calendar year, with total hours and the five most played games. The recap uses tracked and manually logged sessions and excludes imported launcher history.
- **Settings** can change the app language, turn Discord presence on or off, search for missing covers or missing games, fix duplicate library rows, and clear the local library. Legal notices are linked there too. The legal pages themselves stay in English.
- **Feedback** takes a bug report, a suggestion, or a contact message and opens it as a prefilled email to gaspermavretic@gmail.com in your own email app. The app version, Windows version, browser engine, and app language are added and shown on the tab first. Playlog sends nothing itself. A message too long for an email link is copied so you can paste it.
- The version row can check for updates, show the latest changes, refresh the page, or restart Playlog. The installed version sits beside the main heading. Latest changes lists the notes only.
- **No internet:** tracking continues and hours are saved on this PC. Playlog shows a notice at the top and a dot on **Online**. The Online tab shows the last saved data, and actions that need a connection are dimmed. To tell whether there is a connection, the open window requests a small icon from the Playlog site and from Steam about every 25 seconds, or every 3 seconds while offline. After reconnecting, covers, achievement pictures, Online, and the update check load again on their own.

PowerShell path (STA): `Start-Playlog.ps1`. Useful flags:

- `-server` — start the loopback tracker only (no full tray window flow)
- `-quick` — skip some library repair/index work on boot (warmup still runs after the first tracking pass)

Personal data lives in `data/` (gitignored): library, cover cache, window profile, Discord settings, install paths. Do not commit that folder.

Legal notices live in `legal/`: privacy, terms, licenses, data handling, and account deletion. In the desktop app, Settings links to `/legal/privacy`, `/legal/terms`, `/legal/licenses`, `/legal/data`, and `/legal/deletion`. The same notices are public on Online at [privacy](https://playlog-online.vercel.app/privacy), [terms](https://playlog-online.vercel.app/terms), [licenses](https://playlog-online.vercel.app/licenses), [data handling](https://playlog-online.vercel.app/data), and [account deletion](https://playlog-online.vercel.app/account-deletion).

## How it fits together

```
Playlog.exe (WinForms + WebView2)
        │  starts / shows
        ▼
Start-Playlog.ps1  →  src/*.ps1 tracker
        │
        ▼
Loopback HTTP  127.0.0.1:48123
        │  serves web/ + /api/*
        ▼
Static UI (web/index.html, app.js, i18n.js, styles.css)
```

| Piece | Role |
| --- | --- |
| **Desktop shell** | `Playlog.exe` — C# WinForms host with WebView2 (`src/PlaylogApp/Program.cs`). Ships with WebView2 DLLs at the repo root. Single-instance tray app; second launch focuses the existing window. Optional Windows startup (`--background`) opens quietly in the tray. |
| **Launch** | `Playlog.exe` is the desktop window. If the UI fails to start, Playlog restarts itself once, then asks whether to restart again. It does not open Edge or a browser. |
| **Loopback server** | `src/Server.ps1` listens only on `127.0.0.1:48123` (TcpListener). Serves the static UI and JSON APIs for library, snapshots, updates, Discord config, etc. Nothing binds to the LAN. Required for Windows process/library tracking — Online (`playlog-online.vercel.app`) does not replace it. Quiet `/api/snapshot` polls use ETag/304. |
| **Store & scan** | `src/Store.ps1` persists JSON under `data/`. `src/Scan.ps1` discovers Steam, Epic, GOG, Riot, Xbox, Minecraft, Roblox, FiveM, and related titles; Epic hours come from the launcher playtime API when signed in. Covers try Steam, then Epic/GOG, then web thumbnails (`src/Covers.ps1`). Minecraft has no Steam page, so it uses its Microsoft Store art and falls back to the bundled `web/cover-minecraft.png` when that cannot be downloaded. Roblox uses its logo and falls back to the bundled `web/cover-roblox.png`. Friends and Discord presence publish those public logo URLs, because a local `/covers/` file cannot be shown on another PC. A started lookup finishes the later sources instead of stopping on a short budget. Missing covers are filled a few at a time. Games that already have a cached cover are left alone. A timeout is retried; a finished search with no art is skipped until you search again. |
| **Tracker** | `src/Tracker.ps1` watches matching game processes and credits time while they are alive — including when unfocused/tabbed out. The scan lists process names, caches path and start time, and reads a command line only for Java. While a game is open, Playlog checks that the matched process is still running and does a full process scan less often. Sessions under ~20 seconds are dropped. Launcher totals seed the baseline; local auto sessions accumulate on top. Mid-session attach seeds the live clock from the Windows process start time. Launcher walks, cover lookups, and Epic sync wait until tracking has looked once, and they pause while a game is open or the window is in the tray. |
| **UI** | Static files in `web/`, painted by the host. Library, Activity, Board, Online, Settings. `web/i18n.js` holds the language packs. |

## Playtime tracking

While Playlog is running it:

1. Detects installed and owned games from local launcher caches and auto-adds them. Dismissed games stay out. **Search for missing games** runs that installed-game add again on demand.
2. Matches running processes to library entries. The scan lists process names without asking every process for its command line. Each process is checked once, then compared with the library, and the local page is answered between those checks. While a game is open, Playlog mostly checks that the matched process is still running, and it looks through the full process list less often. Minecraft Java (`javaw.exe`) counts only when the process is actually Minecraft. A Minecraft Launcher shortcut or process is saved as Minecraft, and the launcher window does not count as play. Minecraft Dungeons stays a separate library game with its own hours. Roblox counts the player client. Its **Launch** button works out the target each time: Bloxstrap when it is installed, then the normal player, then the Microsoft Store version. Other launcher windows do not count as play.
3. Keeps an **open auto session** while the process lives (focus is not required).
4. Shows a 1-second live clock in the UI for the active game.
5. On stop, ends the session (short ones are discarded) and folds time into the game total. When a launcher total later covers that session, the lifetime hours are not counted twice, and Activity, streaks, weekly hours, achievements, and the yearly recap still use the full session length. Play past midnight counts for both days.

Steam games show Steam's lifetime `Playtime` minutes from the signed-in account's local Steam cache on this PC. Playlog still stores its own sessions, and those sessions stay on the game page. If that Steam cache has no playtime for a game, Playlog does not invent a Steam number. Epic and other platforms keep the Playlog total: launcher import, plus time Playlog tracked, plus manual entries. The sidebar **logged** figure uses those same displayed hours.

## Online (optional)

Signed-in Online features use `https://playlog-online.vercel.app` from the desktop UI (`web/app.js`). Local tracking never depends on Online. If auto sign-in is on, Playlog keeps the session and loads the profile after sign-in.

What Online can do:

- Account and profile, including a default avatar that appears immediately when none is set, plus Discord and Steam links
- Friends, friend requests, whether a friend is idle or in a game, when they were last seen, and the Playlog version they last used. Add friend searches people by display name or username, including partial names, and each match has an Add button
- Feed and leaderboards, using stored Playlog hours. The local library shows Steam cache hours for Steam games, so Online hours can differ from the library for those games
- Live “playing now” heartbeats, including readable War Thunder battle status when that game reports it
- Cloud library push/pull (and autosync while signed in with sync enabled)

What stays local:

- Install paths
- Discord application ID / IPC details
- Tracking itself (still loopback-only)

Cloud library sync may include games, hours, sessions, tags, private notes, favorites, and board settings for the signed-in account only. Conflicts use revision last-write-wins; autosync pauses until you Pull cloud or Keep this PC.

API package: `apps/api/` (see that folder’s README).

## Updates

In-app updates read the public download site:

1. UI calls local `/api/update` (`src/Update.ps1`).
2. Playlog compares local `version.json` to [https://playlog-online.vercel.app/version.json](https://playlog-online.vercel.app/version.json).
3. Applying an update downloads `https://playlog-online.vercel.app/downloads/Playlog-windows.zip`. The download page does not link to that file, but it has to stay at that address. Playlog checks the version inside the zip, copies files over the install (skips `data/` and `.git`), including `Playlog.exe`, stamps `version.json`, and restarts. If the installed host is behind `version.json`, Apply-Update downloads the same zip again to recover the host.

### Shipping a release

Source of truth is **`version.json`**. Pushing a new `.version` to `main` runs `.github/workflows/release.yml`, which creates a GitHub Release whose tag and title are that version and whose changelog body lists `.notes`.

Keep these in sync every release:

| File | What |
| --- | --- |
| `version.json` | `.version` + `.notes` (changelog bullets) |
| `web/index.html` | `#app-version`, `#heading-version`, `#changes-notes` |
| `.github/workflows/release.yml` | Leave as-is — it reads `version.json` |
| `Playlog.exe` | Rebuild on Windows with `src/PlaylogApp/Build-Playlog.ps1` (or the `Build Playlog.exe` workflow). That workflow also builds `Playlog-Setup.exe` with Inno Setup (`src/PlaylogApp/Build-Installer.ps1`) and attaches `Playlog-Setup.exe`, `Playlog.exe`, and `Playlog-windows.zip` to the GitHub Release. Commit the rebuilt host when you can so the tag zip is not stuck on an older binary. |

For each release, publish the matching `apps/api/release.json` and **Playlog-windows.zip** in `apps/api/public/downloads/` and `apps/api/downloads/` so installed apps receive the update. GitHub Releases remain available as an additional download.

## Discord Rich Presence

Optional presence while a game is playing (`src/Discord.ps1`):

- Toggle in the sidebar / Settings; Discord must be running.
- Shows the game name, the War Thunder live line when that game reports one, otherwise lifetime hours (or “Just started”), and Steam library art when an App ID is known. Minecraft and Roblox use their public logos. The live line uses ` | ` between parts.
- While Discord presence is on, Playlog answers Discord keepalive pings, reconnects if the pipe drops, and resends the current activity so Playlog stays the shown status during a tracked game or while the app is idle. A War Thunder or status-line change only updates that text. It does not clear presence.
- Elapsed time uses the open auto session `startedAt` — the same clock as the in-app live session (including mid-session process-start seeding). If that start is corrected after attach, presence refreshes so Discord stays aligned.

## Repo layout

```
/
  Playlog.exe, WebView2*.dll, playlog.ico   # desktop host + runtime deps
  installer/Playlog.iss                     # Windows installer script
  Start-Playlog.{ps1,bat,vbs}               # launchers
  version.json                              # app version + release notes
  README.md                                 # this file
  WORK-REPORT.md                            # product status / roadmap notes
  web/                                      # UI
  src/
    PlaylogApp/                             # WinForms + WebView2 host source
    Server.ps1, Store.ps1, Scan.ps1, Tracker.ps1, …
    Discord.ps1, Update.ps1, Host.ps1, …
  apps/api/                                 # Online backend (Vercel)
  .github/workflows/release.yml             # publish GitHub Release on version bump
  data/                                     # local only — gitignored
```

## Platform note

Playlog targets **Windows** (WinForms, WebView2, PowerShell tracker, Win32 process metadata). Linux/macOS environments can edit docs, UI static files, and the Online API, but cannot run the full desktop tracker end-to-end.
