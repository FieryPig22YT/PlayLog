import { and, eq, notInArray, sql } from "drizzle-orm";
import { db } from "./db";
import { newId } from "./http";
import { playtimeAggregates } from "./schema";

export type PlaytimeWriteRow = {
  gameKey: string;
  gameName: string;
  steamAppId?: string | null;
  totalSeconds: number;
  sessionCount?: number;
  lastPlayedAt?: string | null;
};

const UPSERT_CHUNK = 120;

/** Collapse duplicate game keys so the stored sum matches the library total. */
export function collapsePlaytimeRows(games: PlaytimeWriteRow[]) {
  const byKey = new Map<string, PlaytimeWriteRow>();
  for (const game of games) {
    const gameKey = String(game.gameKey || "").slice(0, 128);
    if (!gameKey) continue;
    const totalSeconds = Math.max(0, Math.floor(Number(game.totalSeconds) || 0));
    const sessionCount = Math.max(0, Math.floor(Number(game.sessionCount) || 0));
    const prior = byKey.get(gameKey);
    if (!prior) {
      byKey.set(gameKey, {
        gameKey,
        gameName: String(game.gameName || "Game").slice(0, 200),
        steamAppId: game.steamAppId ? String(game.steamAppId).slice(0, 32) : null,
        totalSeconds,
        sessionCount,
        lastPlayedAt: game.lastPlayedAt || null,
      });
      continue;
    }
    prior.totalSeconds += totalSeconds;
    prior.sessionCount = (prior.sessionCount || 0) + sessionCount;
    if (!prior.steamAppId && game.steamAppId) {
      prior.steamAppId = String(game.steamAppId).slice(0, 32);
    }
    if (game.lastPlayedAt && (!prior.lastPlayedAt || game.lastPlayedAt > prior.lastPlayedAt)) {
      prior.lastPlayedAt = game.lastPlayedAt;
    }
    if (game.gameName) prior.gameName = String(game.gameName).slice(0, 200);
  }
  return Array.from(byKey.values());
}

/**
 * Replace this user's playtime rows with the current library set.
 * Rows for hidden, removed, or renamed games are deleted so ranks
 * sum to the same logged hours as the local library.
 */
export async function replaceUserPlaytime(userId: string, games: PlaytimeWriteRow[]) {
  const collapsed = collapsePlaytimeRows(games);
  const existing = await db
    .select({
      id: playtimeAggregates.id,
      gameKey: playtimeAggregates.gameKey,
      sessionCount: playtimeAggregates.sessionCount,
    })
    .from(playtimeAggregates)
    .where(eq(playtimeAggregates.userId, userId));
  const priorByKey = new Map(existing.map((row) => [row.gameKey, row]));
  const keep = collapsed.map((game) => game.gameKey);

  const rows = collapsed.map((game) => {
    const prior = priorByKey.get(game.gameKey);
    return {
      id: prior?.id || newId("pt_"),
      userId,
      gameKey: game.gameKey,
      gameName: game.gameName,
      steamAppId: game.steamAppId ?? null,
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

  if (!keep.length) {
    if (existing.length) {
      await db.delete(playtimeAggregates).where(eq(playtimeAggregates.userId, userId));
    }
  } else if (existing.some((row) => !keep.includes(row.gameKey))) {
    await db
      .delete(playtimeAggregates)
      .where(and(eq(playtimeAggregates.userId, userId), notInArray(playtimeAggregates.gameKey, keep)));
  }

  return rows.length;
}
