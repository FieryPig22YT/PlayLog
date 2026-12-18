# How Playlog handles data

Effective 18 December 2026.

This is a plain description of data handling. It matches the privacy policy.

## Desktop

Playlog listens only on 127.0.0.1. The library, sessions, covers, and settings are files on this PC. Process tracking stays local.

Launcher playtime is read from local launcher files or, for Epic, from the Epic session already on this PC. Source SDK and similar Steam tools are not given launcher hours, because Steam can record FiveM or another host as Source SDK Base 2007.

## Online

Signing in sends account and, if sync is on, library data to https://playlog-online.vercel.app. The desktop app stores the session token on this PC.

Online records last-seen IP and coarse city and country for account security. Those fields are not public.

## Copies and deletion

- Export backup saves the local library from the desktop app.
- Account includes Download my Online data.
- Account includes Delete account. Deletion removes the Online user and related Online rows.
- Clear library removes local games and sessions. It does not delete the Online account.
- Uninstalling or deleting the Playlog folder removes local files after Playlog is quit.

## Requests

Until a publisher email is published, privacy and deletion questions can be filed at https://github.com/FieryPig22YT/PlayLog/issues. Account deletion inside the app does not require that.
