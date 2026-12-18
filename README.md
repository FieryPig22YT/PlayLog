# Playlog

Playlog is a **local Windows desktop app** that tracks game playtime on the PC it runs on. Tracking stays on-device at `127.0.0.1`. Optional **Online** cloud features (account, friends, library sync) talk to a separate hosted API when you sign in.

## Quick start (Windows)

1. From a GitHub Release, download **Playlog-Setup.exe** and run it. The installer puts Playlog in `%LOCALAPPDATA%\Playlog` and can add a Start menu shortcut. **Playlog-windows.zip** remains the package in-app updates apply. **Playlog.exe** is only the desktop host. The repository source zip is not the installer. The repository stays public.
2. The window loads the UI from the local tracker at `http://127.0.0.1:48123/`.
3. Closing the window leaves Playlog in the **system tray** so time keeps counting. Quit from the tray to stop tracking.

PowerShell path (STA): `Start-Playlog.ps1`. Useful flags:

- `-server` — start the loopback tracker only (no full tray window flow)
- `-quick` — skip some library repair/index work on boot (warmup still runs after first paint)

Personal data lives in `data/` (gitignored): library, cover cache, window profile, Discord settings, install paths. Do not commit that folder.

Legal notices live in `legal/`: privacy, terms, licenses, data handling, and account deletion. The desktop app serves them at `/legal/privacy` and the Online site serves the same notices.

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
Static UI (web/index.html, app.js, styles.css)
```

| Piece | Role |
| --- | --- |
| **Desktop shell** | `Playlog.exe` — C# WinForms host with WebView2 (`src/PlaylogApp/Program.cs`). Ships with WebView2 DLLs at the repo root. Single-instance tray app; second launch focuses the existing window. Optional Windows startup (`--background`) opens quietly in the tray. |
| **Launch** | `Playlog.exe` is the desktop window. If the UI fails to start, Playlog restarts itself once, then asks whether to restart again. It does not open Edge or a browser. |
| **Loopback server** | `src/Server.ps1` listens only on `127.0.0.1:48123` (TcpListener). Serves the static UI and JSON APIs for library, snapshots, updates, Discord config, etc. Nothing binds to the LAN. Required for Windows process/library tracking — Online (`playlog-online.vercel.app`) does not replace it. Quiet `/api/snapshot` polls use ETag/304. |
| **Store & scan** | `src/Store.ps1` persists JSON under `data/`. `src/Scan.ps1` discovers Steam, Epic, GOG, Riot, Xbox, Minecraft, FiveM, and related titles; Epic hours come from the launcher playtime API when signed in. Covers try Steam, then Epic/GOG, then web thumbnails (`src/Covers.ps1`). |
| **Tracker** | `src/Tracker.ps1` watches matching game processes and credits time while they are alive — including when unfocused/tabbed out. Sessions under ~20 seconds are dropped. Launcher totals seed the baseline; local auto sessions accumulate on top. Mid-session attach seeds the live clock from the Windows process start time. |
| **UI** | Static files in `web/`, painted by the host. Library, Activity, Board, Online, Settings. |

## Playtime tracking

While Playlog is running it:

1. Detects installed / account games from local launcher caches and auto-adds them (dismissed games stay out).
2. Matches running processes to library entries.
3. Keeps an **open auto session** while the process lives (focus is not required).
4. Shows a 1-second live clock in the UI for the active game.
5. On stop, ends the session (short ones are discarded) and folds time into the game total.

Hours shown are typically **launcher import + Playlog-tracked time**, with Steam sync folding overlap so you do not double-count.

## Online (optional)

Signed-in Online features use `https://playlog-online.vercel.app` from the desktop UI (`web/app.js`). Local tracking never depends on Online.

What Online can do:

- Account, friends, feed, leaderboards
- Live “playing now” heartbeats
- Cloud library push/pull (and autosync while signed in with sync enabled)

What stays local:

- Install paths
- Discord application ID / IPC details
- Tracking itself (still loopback-only)

Cloud library sync may include games, hours, sessions, tags, private notes, favorites, and board settings for the signed-in account only. Conflicts use revision last-write-wins; autosync pauses until you Pull or force Push.

API package: `apps/api/` (see that folder’s README).

## Updates

In-app updates read the public GitHub Releases feed for this repo:

1. UI calls local `/api/update` (`src/Update.ps1`).
2. Playlog compares local `version.json` to `releases/latest`.
3. Applying an update downloads **Playlog-windows.zip** from the GitHub Release when that asset is present, otherwise the tag source zip. It copies files over the install (skips `data/` and `.git`), overlays the release `Playlog.exe`, stamps `version.json`, and restarts. The tag source zip is not the Windows package: older tags still contained a 1.4.20 host that left WebView on the opening screen. Apply-Update fetches the release host again if the copied binary is behind `version.json`.

### Shipping a release

Source of truth is **`version.json`**. Pushing a new `.version` to `main` runs `.github/workflows/release.yml`, which creates a GitHub Release whose tag/title are that version and whose body is `.notes`.

Keep these in sync every release:

| File | What |
| --- | --- |
| `version.json` | `.version` + `.notes` (changelog bullets) |
| `web/index.html` | `#app-version`, `#changes-version`, `#changes-notes` |
| `.github/workflows/release.yml` | Leave as-is — it reads `version.json` |
| `Playlog.exe` | Rebuild on Windows with `src/PlaylogApp/Build-Playlog.ps1` (or the `Build Playlog.exe` workflow). That workflow also builds `Playlog-Setup.exe` with Inno Setup (`src/PlaylogApp/Build-Installer.ps1`) and attaches `Playlog-Setup.exe`, `Playlog.exe`, and `Playlog-windows.zip` to the GitHub Release. Commit the rebuilt host when you can so the tag zip is not stuck on an older binary. |

The repo must stay **publicly readable** so unauthenticated clients can fetch Releases and tag zips.

## Discord Rich Presence

Optional presence while a game is playing (`src/Discord.ps1`):

- Toggle in the sidebar / Settings; Discord must be running.
- Shows the game name, lifetime hours (or “Just started”), and Steam library art when an App ID is known.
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
