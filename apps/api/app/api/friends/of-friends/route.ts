import { listAcceptedFriendIds, profileByUserId } from "@/lib/friends";
import { error, json, options } from "@/lib/http";
import { requireSession } from "@/lib/session";

export async function GET(request: Request) {
  const session = await requireSession(request);
  if (!session) return error("Unauthorized", 401, request);

  const direct = await listAcceptedFriendIds(session.user.id);
  const directSet = new Set(direct);
  directSet.add(session.user.id);

  const secondDegree = new Map<string, { via: string[] }>();
  for (const friendId of direct) {
    const theirFriends = await listAcceptedFriendIds(friendId);
    for (const candidate of theirFriends) {
      if (directSet.has(candidate)) continue;
      const entry = secondDegree.get(candidate) ?? { via: [] };
      if (!entry.via.includes(friendId)) entry.via.push(friendId);
      secondDegree.set(candidate, entry);
    }
  }

  const results = [];
  for (const [userId, meta] of secondDegree) {
    const profile = await profileByUserId(userId);
    if (!profile) continue;
    results.push({
      userId,
      username: profile.username,
      displayName: profile.displayName,
      avatarUrl: profile.avatarUrl,
      mutualFriendCount: meta.via.length,
    });
  }

  results.sort((a, b) => b.mutualFriendCount - a.mutualFriendCount);
  return json({ ofFriends: results.slice(0, 50) }, {}, request);
}

export async function OPTIONS(request: Request) {
  return options(request);
}
