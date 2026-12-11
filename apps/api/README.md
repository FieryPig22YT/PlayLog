# PlayLog Online API

Vercel-hosted backend for PlayLog accounts, playtime aggregates, friends, and leaderboards.

The Windows desktop app (`Playlog.exe`) is unchanged and keeps tracking on loopback. This package is additive under `apps/api`.

## Stack

- Next.js App Router (API routes)
- Better Auth (email/password + bearer sessions for desktop)
- Drizzle ORM + Neon Postgres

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
