import { and, eq, inArray, or, sql } from "drizzle-orm";
import { db } from "./db";
import { playtimeAggregates, privacySettings } from "./schema";

export type PlaytimeTotals = {
  totalSeconds: number;
  gameCount: number;
};

/**
 * Aggregated playtime for many users.
 * Visible when showPlaytime (default true), or showLibrary for friends lists,
 * or always for the viewer themselves.
 */
export async function playtimeTotalsByUserIds(
  viewerId: string,
  userIds: string[],
) {
  const unique = Array.from(new Set(userIds.filter(Boolean)));
  const map = new Map<string, PlaytimeTotals>();
  if (unique.length === 0) return map;

  const privacyOk = or(
    eq(playtimeAggregates.userId, viewerId),
    eq(privacySettings.showPlaytime, true),
    eq(privacySettings.showLibrary, true),
    sql`${privacySettings.userId} is null`,
  );

  const rows = await db
    .select({
      userId: playtimeAggregates.userId,
      totalSeconds: sql<number>`coalesce(sum(${playtimeAggregates.totalSeconds}), 0)`.as(
        "total_seconds",
      ),
      gameCount: sql<number>`count(*)`.as("game_count"),
    })
    .from(playtimeAggregates)
    .leftJoin(
      privacySettings,
      eq(privacySettings.userId, playtimeAggregates.userId),
    )
    .where(and(inArray(playtimeAggregates.userId, unique), privacyOk))
    .groupBy(playtimeAggregates.userId);

  for (const row of rows) {
    map.set(row.userId, {
      totalSeconds: Number(row.totalSeconds) || 0,
      gameCount: Number(row.gameCount) || 0,
    });
  }
  return map;
}
