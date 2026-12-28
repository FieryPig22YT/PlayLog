import { desc, eq, inArray, or } from "drizzle-orm";
import { db } from "@/lib/db";
import {
  friendAppVersion,
  friendLastSeenAt,
  listAcceptedFriendIds,
  ofFriendsSuggestions,
  privacyByUserIds,
  profilesByUserIds,
} from "@/lib/friends";
import { error, json, options, privateCacheHeaders } from "@/lib/http";
import { loadLeaderboard, loadLeaderboardBundle } from "@/lib/leaderboards";
import { syncMetaFromState } from "@/lib/library-sync";
import { liveByUserIds } from "@/lib/live";
import { playtimeTotalsByUserIds } from "@/lib/playtime-stats";
import { ownerProfileFields } from "@/lib/presence";
import {
  activityEvents,
  friendships,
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
      "leaderboards",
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

async function loadFriendsBundle(userId: string, opts?: { playtime?: boolean }) {
  const withPlaytime = !opts || opts.playtime !== false;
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
    withPlaytime
      ? playtimeTotalsByUserIds(userId, acceptedIds)
      : Promise.resolve(new Map()),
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
      lastSeenAt: friendLastSeenAt(profile, privacy, row.status === "accepted"),
      appVersion: friendAppVersion(profile, privacy, row.status === "accepted"),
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
    acceptedIds,
  };
}

async function loadFeed(userId: string, friendIds?: string[]) {
  const friends = friendIds || (await listAcceptedFriendIds(userId));
  const userIds = [...friends, userId];
  if (userIds.length === 0) return [];

  const events = await db
    .select()
    .from(activityEvents)
    .where(inArray(activityEvents.userId, userIds))
    .orderBy(desc(activityEvents.createdAt))
    .limit(40);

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

async function loadLiveStrip(userId: string, friendIds?: string[]) {
  const friends = friendIds || (await listAcceptedFriendIds(userId));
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
    if (row.status === "idle" || row.gameKey === "playlog:idle") continue;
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
  const fastFriends = url.searchParams.get("fast") === "1";

  const out: Record<string, unknown> = {};
  const tasks: Array<Promise<void>> = [];
  const selfId = session.user.id;

  // Share one friendship lookup across friends / feed / live when several are asked.
  let sharedFriendIds: string[] | null = null;
  const needFriendIds =
    parts.has("friends") || parts.has("feed") || parts.has("live");
  if (needFriendIds && !parts.has("friends")) {
    tasks.push(
      (async () => {
        sharedFriendIds = await listAcceptedFriendIds(selfId);
      })(),
    );
  }

  if (parts.has("profile")) {
    tasks.push(
      (async () => {
        const profile = await db.query.profiles.findFirst({
          where: eq(profiles.userId, selfId),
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
              where: eq(privacySettings.userId, selfId),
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
              where: eq(preferences.userId, selfId),
            })
          ) || null;
      })(),
    );
  }

  if (parts.has("sync")) {
    tasks.push(
      (async () => {
        // Lean select — never pull library_snapshot JSON just for Account meta.
        const sync = await db
          .select({
            libraryRevision: syncState.libraryRevision,
            lastSyncedAt: syncState.lastSyncedAt,
            deviceLabel: syncState.deviceLabel,
            contentHash: syncState.contentHash,
            gameCount: syncState.gameCount,
            sessionCount: syncState.sessionCount,
            schemaVersion: syncState.schemaVersion,
            updatedAt: syncState.updatedAt,
          })
          .from(syncState)
          .where(eq(syncState.userId, selfId))
          .limit(1);
        const row = sync[0];
        out.sync = row
          ? syncMetaFromState({
              ...row,
              hasLibrary: !!(row.contentHash || (row.gameCount || 0) > 0),
            })
          : null;
      })(),
    );
  }

  if (parts.has("friends")) {
    tasks.push(
      (async () => {
        const friends = await loadFriendsBundle(selfId, { playtime: !fastFriends });
        out.friends = friends.friends;
        out.pending = friends.pending;
        out.fastFriends = fastFriends;
        sharedFriendIds = friends.acceptedIds;
      })(),
    );
  }

  if (parts.has("ofFriends")) {
    tasks.push(
      (async () => {
        out.ofFriends = await ofFriendsSuggestions(selfId, 40);
      })(),
    );
  }

  if (parts.has("leaderboard") || parts.has("leaderboards")) {
    tasks.push(
      (async () => {
        const kind = url.searchParams.get("kind") || "hours";
        const rawKinds = (url.searchParams.get("kinds") || "").trim();
        if (parts.has("leaderboards") || rawKinds) {
          const kinds = rawKinds
            ? rawKinds.split(",").map((part) => part.trim()).filter(Boolean)
            : undefined;
          const bundle = await loadLeaderboardBundle(selfId, {
            scope,
            limit,
            kinds,
          });
          out.leaderboards = bundle.boards;
          out.leaderboardKinds = bundle.kinds;
          out.leaderboard = bundle.leaderboard;
          out.scope = scope;
          out.kind = kind;
        } else {
          const board = await loadLeaderboard(selfId, {
            kind,
            scope,
            limit,
          });
          out.leaderboard = board.leaderboard;
          out.scope = board.scope;
          out.kind = board.kind;
        }
      })(),
    );
  }

  await Promise.all(tasks);

  // Feed/live after friend ids resolve so they reuse the shared list.
  const late: Array<Promise<void>> = [];
  if (parts.has("feed")) {
    late.push(
      (async () => {
        out.feed = await loadFeed(selfId, sharedFriendIds || undefined);
      })(),
    );
  }
  if (parts.has("live")) {
    late.push(
      (async () => {
        out.live = await loadLiveStrip(selfId, sharedFriendIds || undefined);
      })(),
    );
  }
  if (late.length) await Promise.all(late);

  return json(out, { headers: privateCacheHeaders(12) }, request);
}

export async function OPTIONS(request: Request) {
  return options(request);
}
