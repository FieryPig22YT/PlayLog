import { and, desc, eq, inArray, or, sql } from "drizzle-orm";
import { db } from "@/lib/db";
import {
  listAcceptedFriendIds,
  ofFriendsSuggestions,
  privacyByUserIds,
  profilesByUserIds,
} from "@/lib/friends";
import { error, json, options } from "@/lib/http";
import { syncMetaFromState } from "@/lib/library-sync";
import { liveByUserIds } from "@/lib/live";
import { playtimeTotalsByUserIds } from "@/lib/playtime-stats";
import { ownerProfileFields } from "@/lib/presence";
import {
  activityEvents,
  friendships,
  playtimeAggregates,
  preferences,
  privacySettings,
  profiles,
  syncState,
} from "@/lib/schema";
import { requireSession } from "@/lib/session";

function parseParts(request: Request) {
  const url = new URL(request.url);
  const raw = (url.searchParams.get("parts") || "").trim();
  if (!raw || raw === "all") {
    return new Set([
      "profile",
      "privacy",
      "preferences",
      "friends",
      "ofFriends",
      "leaderboard",
      "feed",
      "sync",
      "live",
    ]);
  }
  return new Set(
    raw
      .split(",")
      .map((part) => part.trim())
      .filter(Boolean),
  );
}

async function loadFriendsBundle(userId: string) {
  const rows = await db
    .select()
    .from(friendships)
    .where(
      or(
        eq(friendships.requesterId, userId),
        eq(friendships.addresseeId, userId),
      ),
    );

  const otherIds = rows.map((row) =>
    row.requesterId === userId ? row.addresseeId : row.requesterId,
  );
  const acceptedIds = rows
    .filter((row) => row.status === "accepted")
    .map((row) =>
      row.requesterId === userId ? row.addresseeId : row.requesterId,
    );
  const [profileMap, liveMap, privacyMap, playtimeMap] = await Promise.all([
    profilesByUserIds(otherIds),
    liveByUserIds(acceptedIds),
    privacyByUserIds(acceptedIds),
    playtimeTotalsByUserIds(userId, acceptedIds),
  ]);

  const enriched = rows.map((row) => {
    const otherId =
      row.requesterId === userId ? row.addresseeId : row.requesterId;
    const profile = profileMap.get(otherId);
    const privacy = privacyMap.get(otherId);
    const canShowLive = !privacy || privacy.showActivity !== false;
    const live =
      row.status === "accepted" && canShowLive
        ? liveMap.get(otherId) || null
        : null;
    const playtime =
      row.status === "accepted" ? playtimeMap.get(otherId) || null : null;
    return {
      id: row.id,
      status: row.status,
      direction: row.requesterId === userId ? "outgoing" : "incoming",
      createdAt: row.createdAt,
      live,
      playtime,
      user: profile
        ? {
            userId: profile.userId,
            username: profile.username,
            displayName: profile.displayName,
            avatarUrl: profile.avatarUrl,
          }
        : null,
    };
  });

  return {
    friends: enriched.filter((f) => f.status === "accepted"),
    pending: enriched.filter((f) => f.status === "pending"),
  };
}

async function loadLeaderboard(userId: string, scope: string, limit: number) {
  let userFilter: string[] | null = null;
  if (scope === "friends") {
    const friends = await listAcceptedFriendIds(userId);
    userFilter = [...friends, userId];
    if (userFilter.length === 0) return [];
  }

  const privacyOk = or(
    eq(playtimeAggregates.userId, userId),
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
  const board = [];
  let rank = 0;
  for (const row of totals) {
    const profile = profileMap.get(row.userId);
    if (!profile) continue;
    rank += 1;
    board.push({
      rank,
      userId: row.userId,
      username: profile.username,
      displayName: profile.displayName,
      avatarUrl: profile.avatarUrl,
      totalSeconds: Number(row.totalSeconds),
      gameCount: Number(row.gameCount),
      isSelf: row.userId === userId,
    });
  }
  return board;
}

async function loadFeed(userId: string) {
  const friends = await listAcceptedFriendIds(userId);
  const userIds = [...friends, userId];
  if (userIds.length === 0) return [];

  const events = await db
    .select()
    .from(activityEvents)
    .where(inArray(activityEvents.userId, userIds))
    .orderBy(desc(activityEvents.createdAt))
    .limit(50);

  const actorIds = Array.from(new Set(events.map((event) => event.userId)));
  const [profileMap, privacyMap] = await Promise.all([
    profilesByUserIds(actorIds),
    privacyByUserIds(actorIds),
  ]);

  const feed = [];
  for (const event of events) {
    if (event.userId !== userId) {
      const privacy = privacyMap.get(event.userId);
      if (privacy && !privacy.showActivity) continue;
    }
    const profile = profileMap.get(event.userId);
    feed.push({
      id: event.id,
      type: event.type,
      payload: event.payload,
      createdAt: event.createdAt,
      user: profile
        ? {
            userId: profile.userId,
            username: profile.username,
            displayName: profile.displayName,
            avatarUrl: profile.avatarUrl,
          }
        : null,
    });
  }
  return feed;
}

async function loadLiveStrip(userId: string) {
  const friends = await listAcceptedFriendIds(userId);
  const userIds = [...friends, userId];
  const [liveMap, profileMap, privacyMap] = await Promise.all([
    liveByUserIds(userIds),
    profilesByUserIds(userIds),
    privacyByUserIds(userIds),
  ]);

  const live = [];
  for (const id of userIds) {
    const row = liveMap.get(id);
    if (!row) continue;
    if (id !== userId) {
      const privacy = privacyMap.get(id);
      if (privacy && !privacy.showActivity) continue;
    }
    const profile = profileMap.get(id);
    live.push({
      ...row,
      isSelf: id === userId,
      user: profile
        ? {
            userId: profile.userId,
            username: profile.username,
            displayName: profile.displayName,
            avatarUrl: profile.avatarUrl,
          }
        : null,
    });
  }
  live.sort(
    (a, b) =>
      new Date(b.updatedAt).getTime() - new Date(a.updatedAt).getTime(),
  );
  return live;
}

export async function GET(request: Request) {
  const session = await requireSession(request);
  if (!session) return error("Unauthorized", 401, request);

  const parts = parseParts(request);
  const url = new URL(request.url);
  const scope =
    url.searchParams.get("scope") === "friends" ? "friends" : "global";
  const limit = Math.min(Number(url.searchParams.get("limit") || 50), 100);

  const out: Record<string, unknown> = {};
  const tasks: Array<Promise<void>> = [];

  if (parts.has("profile")) {
    tasks.push(
      (async () => {
        const profile = await db.query.profiles.findFirst({
          where: eq(profiles.userId, session.user.id),
        });
        out.user = session.user;
        out.profile = profile ? ownerProfileFields(profile) : null;
      })(),
    );
  }

  if (parts.has("privacy")) {
    tasks.push(
      (async () => {
        out.privacy =
          (
            await db.query.privacySettings.findFirst({
              where: eq(privacySettings.userId, session.user.id),
            })
          ) || null;
      })(),
    );
  }

  if (parts.has("preferences")) {
    tasks.push(
      (async () => {
        out.preferences =
          (
            await db.query.preferences.findFirst({
              where: eq(preferences.userId, session.user.id),
            })
          ) || null;
      })(),
    );
  }

  if (parts.has("sync")) {
    tasks.push(
      (async () => {
        const sync = await db.query.syncState.findFirst({
          where: eq(syncState.userId, session.user.id),
        });
        out.sync = sync ? syncMetaFromState(sync) : null;
      })(),
    );
  }

  if (parts.has("friends")) {
    tasks.push(
      (async () => {
        const friends = await loadFriendsBundle(session.user.id);
        out.friends = friends.friends;
        out.pending = friends.pending;
      })(),
    );
  }

  if (parts.has("ofFriends")) {
    tasks.push(
      (async () => {
        out.ofFriends = await ofFriendsSuggestions(session.user.id, 50);
      })(),
    );
  }

  if (parts.has("leaderboard")) {
    tasks.push(
      (async () => {
        out.leaderboard = await loadLeaderboard(session.user.id, scope, limit);
        out.scope = scope;
      })(),
    );
  }

  if (parts.has("feed")) {
    tasks.push(
      (async () => {
        out.feed = await loadFeed(session.user.id);
      })(),
    );
  }

  if (parts.has("live")) {
    tasks.push(
      (async () => {
        out.live = await loadLiveStrip(session.user.id);
      })(),
    );
  }

  await Promise.all(tasks);
  return json(out, {}, request);
}

export async function OPTIONS(request: Request) {
  return options(request);
}
