# Playlog work report

10 December 2026

Playlog is a local Windows app that tracks game playtime on this PC. It stays on the machine. Nothing is uploaded, and the personal library in `data/` is kept out of git.

## Done

**Library and tracking.** Games can be added by name, Steam App ID, or file, or entered by hand. While Playlog is running it watches matching game processes and credits time while they are alive, even if the game is unfocused or tabbed out (Steam-like). Short sessions under 20 seconds are dropped. On detect/session start, launcher totals (such as Steam) are matched first as the baseline; Playlog’s own session timer then accumulates on top. If Playlog starts while a game is already running, the live session clock seeds from the Windows process start time so elapsed matches the real session; lifetime hours still use the launcher baseline plus only Playlog-tracked time after attach. Live clocks in the UI tick every second. The library has grid and list views, search, filters, sort, favorites, hidden games, ratings, notes, tags, and hour goals. The UI refreshes when a filter, sort, tab, or other control changes.

**Sessions and the board.** Activity shows real sessions and a week chart. Imported launcher history stays on the game and is left out of the week chart, the streak, and the year heatmap. The board has records, achievements, goals, missions, and counters. Goals and missions fill from playtime: weekly hours, the next hour milestone, finishing a backlog game, playing more than one game, returning after a long gap, and beating last week.

**Steam and other launchers.** Installed Steam, Epic, GOG, Riot, Xbox, FiveM, and Minecraft games are detected and auto-added after boot. The Steam account library is imported as well, including games that are not installed, using the local Steam cache. Counter-Strike 2 and Source SDK Base 2007 (old FiveM) are forced into detection even when Steam labels them oddly. EA and Ubisoft titles that Epic knows about are included. Fortnite hours seed from the local Epic `SecondsPlayed` value and keep syncing. Removed games stay dismissed so a later scan does not put them back. Steam achievement names and store details come from the local Steam cache when that cache exists.

**Covers and Discord.** New games get covers auto-fetched after import; missing covers can also be filled from Steam by an exact name match, or picked one game at a time. Discord rich presence runs while a game is playing, and its elapsed timer uses the same open-session start as the in-app live clock (including mid-session process-start seeding). It uses the tall Steam library image so the art fits Discord’s square icon. A switch in the sidebar and in Settings turns presence on and off. The application ID is saved in Settings.

**Desktop app.** `Playlog.exe` opens a normal window. Double-clicking it starts tracking on its own. Closing the window leaves Playlog in the tray so time keeps counting. Quit on the tray icon stops it. Windows startup still launches it quietly in the tray. There is a desktop shortcut named Playlog. The logo is the lime mark used in the window, the tray, and the favicon.

**Library tools added later.** Games can be pinned and stay at the top. A year heatmap sits on the library and on Activity. An “Up next” card picks from the backlog, with Open, Next, and Shuffle. A game left on Playing moves back to the backlog after 30 days without play. Starting it, or setting it to Playing again, keeps it there.

**Themes.** Eighteen themes are available. Some unlock from hours, a streak, finished games, a weekly goal, or playing several games in a week. Shift and Tide fade between two colors. Swatches show each theme’s background and accent. Bars, the game drawer, goal meters, status labels, and stars follow the theme accent.

## Not in this commit

`data/` is ignored. That folder holds the library, cover cache, and the app window profile, including install paths and the Discord application ID.

## Planned

These are the next pieces, in the order they make sense:

1. A finish estimate from recent pace, so a game can show how many more sessions it would take.
2. A weekly recap: hours, games touched, and how that compares with the week before.
3. Short notes on a single session, kept on that game.
4. An ignore list that can be edited, for launchers and tools that should never count.
5. A “what should I play” pick that weighs how long it has been since a game was played, not only a shuffle of the backlog.
6. Online accounts and leaderboards, only after the local app is in the shape we want. The plan is still a separate sync service, Steam sign-in, and a database of hours and achievement progress. Install paths and private notes would stay on this PC. The tracker itself would not be exposed to the internet.

## How to run it

Open `Playlog.exe` in this folder, or the Playlog shortcut on the desktop. The window talks to the tracker inside the app at `127.0.0.1:48123`. That address is only on this PC.
