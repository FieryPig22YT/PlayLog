import { and, eq, inArray, or } from "drizzle-orm";
import { db } from "./db";
import { friendships, privacySettings, profiles } from "./schema";

export async function listAcceptedFriendIds(userId: string) {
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

  return rows.map((row) =>
    row.requesterId === userId ? row.addresseeId : row.requesterId,
  );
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

export async function profilesByUserIds(userIds: string[]) {
  const unique = Array.from(new Set(userIds.filter(Boolean)));
  if (unique.length === 0) return new Map<string, typeof profiles.$inferSelect>();
  const rows = await db
    .select()
    .from(profiles)
    .where(inArray(profiles.userId, unique));
  return new Map(rows.map((row) => [row.userId, row]));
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
