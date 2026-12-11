import { and, desc, eq, inArray, or, sql } from "drizzle-orm";
import { db } from "@/lib/db";
import { listAcceptedFriendIds, profilesByUserIds } from "@/lib/friends";
import { error, json, options } from "@/lib/http";
import { playtimeAggregates, privacySettings } from "@/lib/schema";
import { requireSession } from "@/lib/session";

export async function GET(request: Request) {
  const session = await requireSession(request);
  if (!session) return error("Unauthorized", 401, request);

  const url = new URL(request.url);
  const scope = url.searchParams.get("scope") === "friends" ? "friends" : "global";
  const limit = Math.min(Number(url.searchParams.get("limit") || 50), 100);
  const selfId = session.user.id;

  let userFilter: string[] | null = null;
  if (scope === "friends") {
    const friends = await listAcceptedFriendIds(selfId);
    userFilter = [...friends, selfId];
  }

  if (userFilter && userFilter.length === 0) {
    return json({ scope, leaderboard: [] }, {}, request);
  }

  // Join privacy once so opted-out users never enter an N+1 loop.
  // Self always stays eligible even if show_on_leaderboards is false.
  const privacyOk = or(
    eq(playtimeAggregates.userId, selfId),
    eq(privacySettings.showOnLeaderboards, true),
    sql`${privacySettings.userId} is null`,
  );

  const base = db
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
    .$dynamic();

  const totals = userFilter
    ? await base
        .where(and(inArray(playtimeAggregates.userId, userFilter), privacyOk))
        .groupBy(playtimeAggregates.userId)
        .orderBy(desc(sql`total_seconds`))
        .limit(limit)
    : await base
        .where(privacyOk)
        .groupBy(playtimeAggregates.userId)
        .orderBy(desc(sql`total_seconds`))
        .limit(limit);

  const profileMap = await profilesByUserIds(totals.map((row) => row.userId));
  const ranked = [];
  let rank = 0;
  for (const row of totals) {
    const profile = profileMap.get(row.userId);
    if (!profile) continue;
    rank += 1;
    ranked.push({
      rank,
      userId: row.userId,
      username: profile.username,
      displayName: profile.displayName,
      avatarUrl: profile.avatarUrl,
      totalSeconds: Number(row.totalSeconds),
      gameCount: Number(row.gameCount),
      isSelf: row.userId === selfId,
    });
  }

  return json({ scope, leaderboard: ranked }, {}, request);
}

export async function OPTIONS(request: Request) {
  return options(request);
}
