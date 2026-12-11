import { desc, eq, inArray, sql } from "drizzle-orm";
import { db } from "@/lib/db";
import { listAcceptedFriendIds } from "@/lib/friends";
import { error, json, options } from "@/lib/http";
import { playtimeAggregates, privacySettings, profiles } from "@/lib/schema";
import { requireSession } from "@/lib/session";

export async function GET(request: Request) {
  const session = await requireSession(request);
  if (!session) return error("Unauthorized", 401, request);

  const url = new URL(request.url);
  const scope = url.searchParams.get("scope") === "friends" ? "friends" : "global";
  const limit = Math.min(Number(url.searchParams.get("limit") || 50), 100);

  let userFilter: string[] | null = null;
  if (scope === "friends") {
    const friends = await listAcceptedFriendIds(session.user.id);
    userFilter = [...friends, session.user.id];
  }

  const totalsQuery = db
    .select({
      userId: playtimeAggregates.userId,
      totalSeconds: sql<number>`coalesce(sum(${playtimeAggregates.totalSeconds}), 0)`.as(
        "total_seconds",
      ),
      gameCount: sql<number>`count(*)`.as("game_count"),
    })
    .from(playtimeAggregates)
    .$dynamic();

  const totals =
    userFilter && userFilter.length > 0
      ? await totalsQuery
          .where(inArray(playtimeAggregates.userId, userFilter))
          .groupBy(playtimeAggregates.userId)
          .orderBy(desc(sql`total_seconds`))
          .limit(limit)
      : userFilter
        ? []
        : await totalsQuery
            .groupBy(playtimeAggregates.userId)
            .orderBy(desc(sql`total_seconds`))
            .limit(limit * 3);

  const ranked = [];
  let rank = 0;
  for (const row of totals) {
    const privacy = await db.query.privacySettings.findFirst({
      where: eq(privacySettings.userId, row.userId),
    });
    if (
      privacy &&
      !privacy.showOnLeaderboards &&
      row.userId !== session.user.id
    ) {
      continue;
    }
    const profile = await db.query.profiles.findFirst({
      where: eq(profiles.userId, row.userId),
    });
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
      isSelf: row.userId === session.user.id,
    });
    if (ranked.length >= limit) break;
  }

  return json({ scope, leaderboard: ranked }, {}, request);
}

export async function OPTIONS(request: Request) {
  return options(request);
}
