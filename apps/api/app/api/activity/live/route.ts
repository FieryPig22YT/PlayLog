import {
  listAcceptedFriendIds,
  privacyByUserIds,
  profilesByUserIds,
} from "@/lib/friends";
import { error, json, options } from "@/lib/http";
import { liveByUserIds } from "@/lib/live";
import { requireSession } from "@/lib/session";

export async function GET(request: Request) {
  const session = await requireSession(request);
  if (!session) return error("Unauthorized", 401, request);

  const friends = await listAcceptedFriendIds(session.user.id);
  const userIds = [...friends, session.user.id];
  if (userIds.length === 0) {
    return json({ live: [] }, {}, request);
  }

  const [liveMap, profileMap, privacyMap] = await Promise.all([
    liveByUserIds(userIds),
    profilesByUserIds(userIds),
    privacyByUserIds(userIds),
  ]);

  const live = [];
  for (const userId of userIds) {
    const row = liveMap.get(userId);
    if (!row) continue;
    if (row.status === "idle" || row.gameKey === "playlog:idle") continue;
    if (userId !== session.user.id) {
      const privacy = privacyMap.get(userId);
      if (privacy && !privacy.showActivity) continue;
    }
    const profile = profileMap.get(userId);
    live.push({
      ...row,
      user: profile
        ? {
            userId: profile.userId,
            username: profile.username,
            displayName: profile.displayName,
            avatarUrl: profile.avatarUrl,
          }
        : null,
      isSelf: userId === session.user.id,
    });
  }

  live.sort(
    (a, b) =>
      new Date(b.updatedAt).getTime() - new Date(a.updatedAt).getTime(),
  );

  return json({ live }, {}, request);
}

export async function OPTIONS(request: Request) {
  return options(request);
}
