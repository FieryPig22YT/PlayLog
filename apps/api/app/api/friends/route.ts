import { eq, or } from "drizzle-orm";
import { db } from "@/lib/db";
import {
  friendAppVersion,
  friendLastSeenAt,
  privacyByUserIds,
  profilesByUserIds,
} from "@/lib/friends";
import { error, json, options } from "@/lib/http";
import { liveByUserIds } from "@/lib/live";
import { playtimeTotalsByUserIds } from "@/lib/playtime-stats";
import { friendships } from "@/lib/schema";
import { requireSession } from "@/lib/session";

export async function GET(request: Request) {
  const session = await requireSession(request);
  if (!session) return error("Unauthorized", 401, request);

  const rows = await db
    .select()
    .from(friendships)
    .where(
      or(
        eq(friendships.requesterId, session.user.id),
        eq(friendships.addresseeId, session.user.id),
      ),
    );

  const otherIds = rows.map((row) =>
    row.requesterId === session.user.id ? row.addresseeId : row.requesterId,
  );
  const acceptedIds = rows
    .filter((row) => row.status === "accepted")
    .map((row) =>
      row.requesterId === session.user.id ? row.addresseeId : row.requesterId,
    );
  const [profileMap, liveMap, privacyMap, playtimeMap] = await Promise.all([
    profilesByUserIds(otherIds),
    liveByUserIds(acceptedIds),
    privacyByUserIds(acceptedIds),
    playtimeTotalsByUserIds(session.user.id, acceptedIds),
  ]);

  const enriched = rows.map((row) => {
    const otherId =
      row.requesterId === session.user.id ? row.addresseeId : row.requesterId;
    const profile = profileMap.get(otherId);
    const privacy = privacyMap.get(otherId);
    const canShowLive = !privacy || privacy.showActivity !== false;
    return {
      id: row.id,
      status: row.status,
      direction: row.requesterId === session.user.id ? "outgoing" : "incoming",
      createdAt: row.createdAt,
      live:
        row.status === "accepted" && canShowLive
          ? liveMap.get(otherId) || null
          : null,
      playtime:
        row.status === "accepted" ? playtimeMap.get(otherId) || null : null,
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

  return json(
    {
      friends: enriched.filter((f) => f.status === "accepted"),
      pending: enriched.filter((f) => f.status === "pending"),
    },
    {},
    request,
  );
}

export async function OPTIONS(request: Request) {
  return options(request);
}
