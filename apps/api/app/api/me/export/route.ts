import { eq } from "drizzle-orm";
import { db } from "@/lib/db";
import { error, json, options } from "@/lib/http";
import {
  activityEvents,
  friendships,
  liveActivity,
  playtimeAggregates,
  preferences,
  privacySettings,
  profiles,
  steamLinks,
  syncState,
  user,
} from "@/lib/schema";
import { requireSession } from "@/lib/session";

export async function GET(request: Request) {
  const session = await requireSession(request, { skipPresence: true });
  if (!session) return error("Unauthorized", 401, request);
  const userId = session.user.id;

  const [account, profile, privacy, prefs, sync, steam, playtime, friends, activity, live] =
    await Promise.all([
      db.query.user.findFirst({ where: eq(user.id, userId) }),
      db.query.profiles.findFirst({ where: eq(profiles.userId, userId) }),
      db.query.privacySettings.findFirst({ where: eq(privacySettings.userId, userId) }),
      db.query.preferences.findFirst({ where: eq(preferences.userId, userId) }),
      db.query.syncState.findFirst({ where: eq(syncState.userId, userId) }),
      db.query.steamLinks.findFirst({ where: eq(steamLinks.userId, userId) }),
      db.query.playtimeAggregates.findMany({ where: eq(playtimeAggregates.userId, userId) }),
      db.query.friendships.findMany({
        where: eq(friendships.requesterId, userId),
      }),
      db.query.activityEvents.findMany({ where: eq(activityEvents.userId, userId) }),
      db.query.liveActivity.findFirst({ where: eq(liveActivity.userId, userId) }),
    ]);

  const incoming = await db.query.friendships.findMany({
    where: eq(friendships.addresseeId, userId),
  });

  return json(
    {
      exportedAt: new Date().toISOString(),
      account: account
        ? {
            id: account.id,
            name: account.name,
            email: account.email,
            emailVerified: account.emailVerified,
            createdAt: account.createdAt,
            updatedAt: account.updatedAt,
          }
        : null,
      profile,
      privacy,
      preferences: prefs,
      sync,
      steamLink: steam,
      playtime,
      friendships: [...friends, ...incoming],
      activity,
      live,
    },
    {},
    request,
  );
}

export async function OPTIONS(request: Request) {
  return options(request);
}
