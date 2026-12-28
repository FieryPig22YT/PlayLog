import { and, asc, eq, ilike, inArray, ne, or } from "drizzle-orm";
import { db } from "./db";
import { friendships, privacySettings, profiles, steamLinks } from "./schema";

/** Warm-instance cache so bundle friends/live/feed share one friendship query. */
const friendIdCache = new Map<string, { at: number; ids: string[] }>();
const FRIEND_ID_CACHE_MS = 15_000;

export async function listAcceptedFriendIds(userId: string) {
  const cached = friendIdCache.get(userId);
  if (cached && Date.now() - cached.at < FRIEND_ID_CACHE_MS) {
    return cached.ids.slice();
  }

  const rows = await db
    .select({
      requesterId: friendships.requesterId,
      addresseeId: friendships.addresseeId,
    })
    .from(friendships)
    .where(
      and(
        eq(friendships.status, "accepted"),
        or(
          eq(friendships.requesterId, userId),
          eq(friendships.addresseeId, userId),
        ),
      ),
    );

  const ids = rows.map((row) =>
    row.requesterId === userId ? row.addresseeId : row.requesterId,
  );
  friendIdCache.set(userId, { at: Date.now(), ids });
  return ids.slice();
}

export function invalidateAcceptedFriendIds(userId: string) {
  friendIdCache.delete(userId);
}

/** Accepted friendships that touch any of the given user ids (one round-trip). */
export async function listAcceptedFriendshipsAmong(userIds: string[]) {
  if (userIds.length === 0) return [];
  return db
    .select({
      requesterId: friendships.requesterId,
      addresseeId: friendships.addresseeId,
    })
    .from(friendships)
    .where(
      and(
        eq(friendships.status, "accepted"),
        or(
          inArray(friendships.requesterId, userIds),
          inArray(friendships.addresseeId, userIds),
        ),
      ),
    );
}

export async function findFriendshipBetween(a: string, b: string) {
  const rows = await db
    .select()
    .from(friendships)
    .where(
      or(
        and(eq(friendships.requesterId, a), eq(friendships.addresseeId, b)),
        and(eq(friendships.requesterId, b), eq(friendships.addresseeId, a)),
      ),
    )
    .limit(1);
  return rows[0] ?? null;
}

export async function profileByUserId(userId: string) {
  return db.query.profiles.findFirst({
    where: eq(profiles.userId, userId),
  });
}

/** Lean public profile fields — skips private last-seen IP/geo columns. */
export type PublicProfileRow = {
  userId: string;
  username: string;
  displayName: string;
  avatarUrl: string | null;
  bio: string;
  lastSeenAt: Date | null;
  appVersion: string | null;
};

export async function profilesByUserIds(userIds: string[]) {
  const unique = Array.from(new Set(userIds.filter(Boolean)));
  if (unique.length === 0) return new Map<string, PublicProfileRow>();
  const rows = await db
    .select({
      userId: profiles.userId,
      username: profiles.username,
      displayName: profiles.displayName,
      avatarUrl: profiles.avatarUrl,
      bio: profiles.bio,
      lastSeenAt: profiles.lastSeenAt,
      appVersion: profiles.appVersion,
    })
    .from(profiles)
    .where(inArray(profiles.userId, unique));
  return new Map(rows.map((row) => [row.userId, row]));
}

/** Last-seen time for an accepted friend. Hidden when that friend turned activity off. */
export function friendLastSeenAt(
  profile: PublicProfileRow | undefined,
  privacy: { showActivity?: boolean | null } | undefined,
  accepted: boolean,
) {
  if (!accepted || !profile) return null;
  if (privacy && privacy.showActivity === false) return null;
  return profile.lastSeenAt ?? null;
}

/** Last PlayLog version an accepted friend reported. Follows the same rule as last seen. */
export function friendAppVersion(
  profile: PublicProfileRow | undefined,
  privacy: { showActivity?: boolean | null } | undefined,
  accepted: boolean,
) {
  if (!accepted || !profile) return null;
  if (privacy && privacy.showActivity === false) return null;
  return profile.appVersion ?? null;
}

export async function privacyByUserIds(userIds: string[]) {
  const unique = Array.from(new Set(userIds.filter(Boolean)));
  if (unique.length === 0) {
    return new Map<string, typeof privacySettings.$inferSelect>();
  }
  const rows = await db
    .select()
    .from(privacySettings)
    .where(inArray(privacySettings.userId, unique));
  return new Map(rows.map((row) => [row.userId, row]));
}

/** Second-degree suggestions without per-friend round-trips. */
export async function ofFriendsSuggestions(userId: string, limit = 50) {
  const direct = await listAcceptedFriendIds(userId);
  if (direct.length === 0) return [];

  const directSet = new Set(direct);
  directSet.add(userId);

  const edges = await listAcceptedFriendshipsAmong(direct);
  const secondDegree = new Map<string, { via: string[] }>();

  for (const edge of edges) {
    const ends = [edge.requesterId, edge.addresseeId];
    for (let i = 0; i < 2; i += 1) {
      const friendId = ends[i];
      const candidate = ends[1 - i];
      if (!directSet.has(friendId) || directSet.has(candidate)) continue;
      const entry = secondDegree.get(candidate) ?? { via: [] };
      if (!entry.via.includes(friendId)) entry.via.push(friendId);
      secondDegree.set(candidate, entry);
    }
  }

  const ranked = Array.from(secondDegree.entries())
    .sort((a, b) => b[1].via.length - a[1].via.length)
    .slice(0, limit);

  const profileMap = await profilesByUserIds(ranked.map(([id]) => id));
  const results = [];
  for (const [candidateId, meta] of ranked) {
    const profile = profileMap.get(candidateId);
    if (!profile) continue;
    results.push({
      userId: candidateId,
      username: profile.username,
      displayName: profile.displayName,
      avatarUrl: profile.avatarUrl,
      mutualFriendCount: meta.via.length,
    });
  }
  return results;
}

function normalizeSteamId(value: string) {
  const id = String(value || "").trim();
  return /^7656119\d{10}$/.test(id) ? id : "";
}

/** PlayLog users whose linked Steam ID is in the caller's Steam friends list. */
export async function steamKnownSuggestions(
  userId: string,
  friendSteamIds: string[],
  limit = 40,
) {
  const ids = Array.from(
    new Set(friendSteamIds.map(normalizeSteamId).filter(Boolean)),
  ).slice(0, 2000);
  if (ids.length === 0) return [];

  const links = await db
    .select({
      userId: steamLinks.userId,
      steamId: steamLinks.steamId,
    })
    .from(steamLinks)
    .where(inArray(steamLinks.steamId, ids));

  const candidateIds = links
    .map((row) => row.userId)
    .filter((id) => id && id !== userId);
  if (candidateIds.length === 0) return [];

  const related = await db
    .select({
      requesterId: friendships.requesterId,
      addresseeId: friendships.addresseeId,
    })
    .from(friendships)
    .where(
      or(
        eq(friendships.requesterId, userId),
        eq(friendships.addresseeId, userId),
      ),
    );
  const blocked = new Set<string>([userId]);
  for (const row of related) {
    blocked.add(row.requesterId === userId ? row.addresseeId : row.requesterId);
  }

  const openIds = candidateIds.filter((id) => !blocked.has(id)).slice(0, limit);
  if (openIds.length === 0) return [];

  const [profileMap, privacyMap] = await Promise.all([
    profilesByUserIds(openIds),
    privacyByUserIds(openIds),
  ]);
  const steamByUser = new Map(links.map((row) => [row.userId, row.steamId]));
  const results = [];
  for (const id of openIds) {
    const privacy = privacyMap.get(id);
    if (privacy && privacy.allowFriendRequests === false) continue;
    const profile = profileMap.get(id);
    if (!profile) continue;
    results.push({
      userId: profile.userId,
      username: profile.username,
      displayName: profile.displayName,
      avatarUrl: profile.avatarUrl,
      steamId: steamByUser.get(id) || "",
    });
  }
  return results;
}

const USER_SEARCH_LIMIT = 25;
const USER_SEARCH_MAX_QUERY = 48;

/** Escape LIKE wildcards so a typed `%` or `_` is matched as text. */
function likeContains(value: string) {
  return `%${value.replace(/\\/g, "\\\\").replace(/%/g, "\\%").replace(/_/g, "\\_")}%`;
}

export type UserSearchHit = {
  userId: string;
  username: string;
  displayName: string;
  avatarUrl: string | null;
  relation: "friend" | "pending" | "other";
};

/**
 * Signed-in people search. Matches display name or username, case-insensitive,
 * partial. The signed-in account is omitted. Friendship status is included so
 * the client can keep existing Add / pending / already-friends rules.
 */
export async function searchUsersByName(
  userId: string,
  rawQuery: string,
  limit = USER_SEARCH_LIMIT,
): Promise<UserSearchHit[]> {
  const query = rawQuery.trim().slice(0, USER_SEARCH_MAX_QUERY);
  if (!query) return [];

  const pattern = likeContains(query);
  const rows = await db
    .select({
      userId: profiles.userId,
      username: profiles.username,
      displayName: profiles.displayName,
      avatarUrl: profiles.avatarUrl,
    })
    .from(profiles)
    .where(
      and(
        ne(profiles.userId, userId),
        or(
          ilike(profiles.username, pattern),
          ilike(profiles.displayName, pattern),
        ),
      ),
    )
    .orderBy(asc(profiles.displayName), asc(profiles.username))
    .limit(Math.min(Math.max(limit, 1), USER_SEARCH_LIMIT));

  if (rows.length === 0) return [];

  const related = await db
    .select({
      requesterId: friendships.requesterId,
      addresseeId: friendships.addresseeId,
      status: friendships.status,
    })
    .from(friendships)
    .where(
      or(eq(friendships.requesterId, userId), eq(friendships.addresseeId, userId)),
    );

  const relationByUser = new Map<string, "friend" | "pending">();
  for (const row of related) {
    const other = row.requesterId === userId ? row.addresseeId : row.requesterId;
    if (row.status === "accepted") relationByUser.set(other, "friend");
    else if (row.status === "pending" && !relationByUser.has(other)) {
      relationByUser.set(other, "pending");
    }
  }

  return rows.map((row) => ({
    userId: row.userId,
    username: row.username,
    displayName: row.displayName,
    avatarUrl: row.avatarUrl,
    relation: relationByUser.get(row.userId) || "other",
  }));
}

export { normalizeSteamId };
