import { desc, eq, inArray } from "drizzle-orm";
import { db } from "@/lib/db";
import { listAcceptedFriendIds } from "@/lib/friends";
import { error, json, options } from "@/lib/http";
import { activityEvents, privacySettings, profiles } from "@/lib/schema";
import { requireSession } from "@/lib/session";

export async function GET(request: Request) {
  const session = await requireSession(request);
  if (!session) return error("Unauthorized", 401, request);

  const friends = await listAcceptedFriendIds(session.user.id);
  const userIds = [...friends, session.user.id];
  if (userIds.length === 0) {
    return json({ feed: [] }, {}, request);
  }

  const events = await db
    .select()
    .from(activityEvents)
    .where(inArray(activityEvents.userId, userIds))
    .orderBy(desc(activityEvents.createdAt))
    .limit(50);

  const feed = [];
  for (const event of events) {
    if (event.userId !== session.user.id) {
      const privacy = await db.query.privacySettings.findFirst({
        where: eq(privacySettings.userId, event.userId),
      });
      if (privacy && !privacy.showActivity) continue;
    }
    const profile = await db.query.profiles.findFirst({
      where: eq(profiles.userId, event.userId),
    });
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

  return json({ feed }, {}, request);
}

export async function OPTIONS(request: Request) {
  return options(request);
}
