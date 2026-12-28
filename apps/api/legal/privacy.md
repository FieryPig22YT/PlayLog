# Playlog privacy policy

Effective 28 December 2026.

This page describes what Playlog stores and why. It is a product notice for the desktop app and Playlog Online. It is not a lawyer's review.

## Who this covers

Playlog is a Windows desktop app that tracks game playtime on the PC where it runs. Playlog Online is the optional account service at https://playlog-online.vercel.app. You can use the desktop app without an Online account.

The publisher contact for privacy requests is the Playlog repository: https://github.com/FieryPig22YT/PlayLog. A dedicated contact email and postal address are not published in the app yet.

## Data that stays on this PC

The desktop app keeps a local library under the Playlog `data` folder:

- Game names, platforms, store ids, install paths, executable names, covers, notes, tags, and playtime sessions
- App settings, including theme, Discord presence, and whether Playlog starts with Windows
- A WebView profile used to show the app window
- An Online session token, if you sign in and leave auto sign-in on
- Local Discord user id and display name when Discord Rich Presence is connected

Playlog reads launcher data on this PC to find installed games and launcher playtime. That includes Steam local config, and Epic account playtime when the Epic launcher session on this PC can be read. Those reads stay on the PC unless you later sync a library to Online.

Playlog watches running process names and executable paths so it can credit time while a game is open. It does not upload the process list.

Cover search can contact Steam, Epic, GOG, and other image hosts from this PC. The desktop window also loads the Outfit font from Google Fonts.

## Data Playlog Online stores

If you create an account, Online stores:

- Email address, password hash, display name, and account timestamps
- Username, bio, avatar, and optional Discord and Steam profile links you choose to save
- Session tokens, and the IP address and user agent recorded with a session
- Last-seen time, plus last-seen IP address and coarse city and country from the hosting provider. The IP and location stay private to the account. They are not shown on profiles, friends lists, or leaderboards. The last-seen time can be shown to friends when activity is visible.
- The Playlog version the desktop app last reported while signed in. It can be shown to friends when activity is visible.
- Privacy and preference settings
- Playtime totals used for profiles and leaderboards
- Friend requests, friendships, and activity events
- Current live status while the desktop app is signed in
- A compact library snapshot for restore on another PC, if library sync is on. The snapshot excludes install paths and Discord secrets. Cover images sync as remote URLs, not local files.
- A private Steam id link used only to match Steam friends to Playlog accounts

## What other people can see

Your privacy switches control playtime, library, activity, leaderboards, friend requests, and profile links. Username, display name, bio, and avatar are part of a profile other signed-in players can look up. Friends can see when you were last seen and your Playlog version if activity is on. Last seen is the last time Playlog Online recorded that the account was active, from a signed-in request or from the desktop app while it is open. It is not a precise clock, and it does not include IP address or location.

## Why the data is used

- To track playtime and show your library on this PC
- To sign you in and keep an Online session
- To sync a library you asked to sync
- To show friends, activity, and leaderboards according to your privacy switches
- To keep the account secure, including last-seen IP and coarse location

## Processors

Playlog Online runs on Vercel. Account data is stored in a Neon Postgres database. Avatars may be stored in Vercel Blob when that storage is configured. Those providers process data to host the service.

## How long data is kept

Local data stays until you delete it, clear the library, or remove the Playlog folder.

Online data stays until you delete the account. Account deletion removes the Online user and the rows that belong to that user, including profile, sessions, library snapshot, playtime, friends, and activity.

## Your choices

- Use Playlog without signing in
- Turn Online library sync off
- Change privacy switches
- Sign out
- Download a copy of your Online account data from Account
- Delete the Online account from Account
- Delete local data by clearing the library or removing the `data` folder after quitting Playlog

## Children

Playlog is not directed at children. Do not create an Online account if you are not old enough to agree to the terms where you live.

## Changes

If this notice changes, the effective date at the top changes with it.
