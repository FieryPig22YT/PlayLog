# PlayLog Online API

Vercel-hosted backend for PlayLog accounts, playtime aggregates, friends, and leaderboards.

The Windows desktop app (`Playlog.exe`) is unchanged and keeps tracking on loopback. This package is additive under `apps/api`.

## Stack

- Next.js App Router (API routes)
- Better Auth (email/password + bearer sessions for desktop)
- Drizzle ORM + Neon Postgres
- Optional Vercel Blob for profile photos

## Privacy (short)

- **Username** is unique on `profiles` and visible to signed-in users. Signed-in search (`GET /api/users/search?q=`) matches display name or username, case-insensitive and partial.
- **Last-seen IP + coarse city/country** are stored on `profiles` from request / Vercel geo headers for account security. They are returned only on `GET /api/me/profile` — never on public profiles, friends, feed, or leaderboards. No GPS.
- **Last-seen time** (`profiles.last_seen_at`) is the last authenticated Online activity or desktop heartbeat. Accepted friends receive it when `showActivity` is on. IP and location stay owner-only.
- **PlayLog version** (`profiles.app_version`) is the last version sent as `appVersion` on `PUT /api/me/live`. Accepted friends receive it under the same rule as last-seen time. It stays null until a version that sends it signs in.
- **Avatars** are a public URL (or compact inline image). Blank means the client should paint the humanoid default immediately; the file remains at `/avatar-default.svg`.
- Do not store install paths, Discord application IDs, or other local secrets in the online DB.

## Local

```bash
cp .env.example .env.local
# fill DATABASE_URL and BETTER_AUTH_SECRET
npm install
npm run db:push
npm run dev
```

## Scripts

- `npm run dev` — local server
- `npm run build` — production build
- `npm run db:push` — apply Drizzle schema to Postgres
- `npm run db:generate` — generate SQL migrations

See Project docs: `docs/playlog-online-backend.md`.
