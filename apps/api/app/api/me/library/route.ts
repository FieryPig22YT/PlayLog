import { eq, sql } from "drizzle-orm";
import { z } from "zod";
import { db } from "@/lib/db";
import { activityEvents, playtimeAggregates, syncState } from "@/lib/schema";
import { error, json, newId, options } from "@/lib/http";
import {
  hashLibrarySnapshot,
  nextRevision,
  playtimeFromLibrary,
  sanitizeLibrarySnapshot,
  syncMetaFromState,
} from "@/lib/library-sync";
import { requireSession } from "@/lib/session";

const putSchema = z.object({
  baseRevision: z.string().min(1).max(128),
  force: z.boolean().optional(),
  deviceLabel: z.string().max(128).nullable().optional(),
  syncPlaytime: z.boolean().optional(),
  library: z.unknown(),
});

const UPSERT_CHUNK = 120;

async function loadSync(userId: string) {
  return db.query.syncState.findFirst({
    where: eq(syncState.userId, userId),
  });
}

async function upsertPlaytimeFromLibrary(
  userId: string,
  games: ReturnType<typeof playtimeFromLibrary>,
) {
  if (games.length === 0) return 0;

  const existing = await db
    .select({
      id: playtimeAggregates.id,
      gameKey: playtimeAggregates.gameKey,
      sessionCount: playtimeAggregates.sessionCount,
    })
    .from(playtimeAggregates)
    .where(eq(playtimeAggregates.userId, userId));
  const priorByKey = new Map(existing.map((row) => [row.gameKey, row]));

  const rows = games.map((game) => {
    const prior = priorByKey.get(game.gameKey);
    return {
      id: prior?.id || newId("pt_"),
      userId,
      gameKey: game.gameKey,
      gameName: game.gameName,
      steamAppId: game.steamAppId,
      totalSeconds: game.totalSeconds,
      sessionCount: game.sessionCount || prior?.sessionCount || 0,
      lastPlayedAt: game.lastPlayedAt ? new Date(game.lastPlayedAt) : null,
    };
  });

  for (let i = 0; i < rows.length; i += UPSERT_CHUNK) {
    const chunk = rows.slice(i, i + UPSERT_CHUNK);
    await db
      .insert(playtimeAggregates)
      .values(chunk)
      .onConflictDoUpdate({
        target: [playtimeAggregates.userId, playtimeAggregates.gameKey],
        set: {
          gameName: sql`excluded.game_name`,
          steamAppId: sql`excluded.steam_app_id`,
          totalSeconds: sql`excluded.total_seconds`,
          sessionCount: sql`excluded.session_count`,
          lastPlayedAt: sql`excluded.last_played_at`,
          updatedAt: sql`now()`,
        },
      });
  }

  return rows.length;
}

export async function GET(request: Request) {
  const session = await requireSession(request);
  if (!session) return error("Unauthorized", 401, request);

  const url = new URL(request.url);
  const metaOnly =
    url.searchParams.get("meta") === "1" ||
    url.searchParams.get("meta") === "true";

  const state = await loadSync(session.user.id);
  if (!state) {
    return json(
      {
        sync: {
          libraryRevision: "0",
          lastSyncedAt: null,
          deviceLabel: null,
          contentHash: null,
          gameCount: 0,
          sessionCount: 0,
          schemaVersion: 1,
          hasLibrary: false,
          updatedAt: null,
        },
        library: null,
      },
      {},
      request,
    );
  }

  const sync = syncMetaFromState(state);
  if (metaOnly) {
    return json({ sync, library: null }, {}, request);
  }
  return json({ sync, library: state.librarySnapshot ?? null }, {}, request);
}

export async function PUT(request: Request) {
  const session = await requireSession(request);
  if (!session) return error("Unauthorized", 401, request);

  let parsed: z.infer<typeof putSchema>;
  try {
    const body = putSchema.safeParse(await request.json());
    if (!body.success) {
      return error("Invalid body", 400, request, body.error.flatten());
    }
    parsed = body.data;
  } catch {
    return error("Invalid JSON body", 400, request);
  }

  let snapshot;
  try {
    snapshot = sanitizeLibrarySnapshot(parsed.library);
  } catch (err) {
    return error(err instanceof Error ? err.message : "Invalid library", 400, request);
  }

  const state = await loadSync(session.user.id);
  const currentRevision = state?.libraryRevision ?? "0";
  if (!parsed.force && parsed.baseRevision !== currentRevision) {
    return json(
      {
        error: "Revision conflict",
        conflict: true,
        sync: state
          ? syncMetaFromState(state)
          : {
              libraryRevision: "0",
              lastSyncedAt: null,
              deviceLabel: null,
              contentHash: null,
              gameCount: 0,
              sessionCount: 0,
              schemaVersion: 1,
              hasLibrary: false,
              updatedAt: null,
            },
        library: state?.librarySnapshot ?? null,
      },
      { status: 409 },
      request,
    );
  }

  const contentHash = hashLibrarySnapshot(snapshot);
  const revision = nextRevision(currentRevision);
  const deviceLabel =
    parsed.deviceLabel === undefined
      ? state?.deviceLabel ?? null
      : parsed.deviceLabel;

  await db
    .insert(syncState)
    .values({
      userId: session.user.id,
      libraryRevision: revision,
      lastSyncedAt: new Date(),
      deviceLabel,
      librarySnapshot: snapshot,
      contentHash,
      gameCount: snapshot.games.length,
      sessionCount: snapshot.sessions.length,
      schemaVersion: 1,
    })
    .onConflictDoUpdate({
      target: syncState.userId,
      set: {
        libraryRevision: revision,
        lastSyncedAt: new Date(),
        deviceLabel,
        librarySnapshot: snapshot,
        contentHash,
        gameCount: snapshot.games.length,
        sessionCount: snapshot.sessions.length,
        schemaVersion: 1,
        updatedAt: new Date(),
      },
    });

  let playtimeUpserted = 0;
  if (parsed.syncPlaytime !== false) {
    playtimeUpserted = await upsertPlaytimeFromLibrary(
      session.user.id,
      playtimeFromLibrary(snapshot),
    );
  }

  // Fire-and-forget activity row — do not block the push response on it.
  void db
    .insert(activityEvents)
    .values({
      id: newId("act_"),
      userId: session.user.id,
      type: "library_sync",
      payload: {
        gameCount: snapshot.games.length,
        sessionCount: snapshot.sessions.length,
        revision,
        playtimeUpserted,
      },
    })
    .catch(() => {});

  const now = new Date();
  return json(
    {
      ok: true,
      sync: syncMetaFromState({
        libraryRevision: revision,
        lastSyncedAt: now,
        deviceLabel,
        contentHash,
        gameCount: snapshot.games.length,
        sessionCount: snapshot.sessions.length,
        schemaVersion: 1,
        hasLibrary: snapshot.games.length > 0 || snapshot.sessions.length > 0,
        updatedAt: now,
      }),
      playtimeUpserted,
    },
    {},
    request,
  );
}

export async function OPTIONS(request: Request) {
  return options(request);
}
