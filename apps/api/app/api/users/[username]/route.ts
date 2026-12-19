import { desc, eq } from "drizzle-orm";
import { db } from "@/lib/db";
import { listAcceptedFriendIds } from "@/lib/friends";
import { error, json, options } from "@/lib/http";
import { getLiveForUser } from "@/lib/live";
import { publicProfileFields } from "@/lib/presence";
import {
  playtimeAggregates,
  privacySettings,
  profiles,
} from "@/lib/schema";
import { requireSession } from "@/lib/session";

type Params = { params: Promise<{ username: string }> };

export async function GET(request: Request, { params }: Params) {
  const session = await requireSession(request);
  if (!session) return error("Unauthorized", 401, request);

  const { username } = await params;
  const profile = await db.query.profiles.findFirst({
    where: eq(profiles.username, username.toLowerCase()),
  });
  if (!profile) return error("User not found", 404, request);

  const privacy = await db.query.privacySettings.findFirst({
    where: eq(privacySettings.userId, profile.userId),
  });
  const isSelf = profile.userId === session.user.id;
  const friends = await listAcceptedFriendIds(session.user.id);
  const isFriend = friends.includes(profile.userId);

  let playtime: {
    totalSeconds: number;
    gameCount: number;
    topGames: Array<{
      gameKey: string;
      gameName: string;
      totalSeconds: number;
    }>;
  } | null = null;

  const canSeePlaytime =
    isSelf ||
    (privacy?.showPlaytime ?? true) ||
    ((privacy?.showLibrary ?? false) && isFriend);

  if (canSeePlaytime) {
    const games = await db
      .select()
      .from(playtimeAggregates)
      .where(eq(playtimeAggregates.userId, profile.userId))
      .orderBy(desc(playtimeAggregates.totalSeconds))
      .limit(10);
    playtime = {
      totalSeconds: games.reduce((sum, g) => sum + g.totalSeconds, 0),
      gameCount: games.length,
      topGames: games.map((g) => ({
        gameKey: g.gameKey,
        gameName: g.gameName,
        totalSeconds: g.totalSeconds,
      })),
    };
  }

  let live = null;
  const canSeeActivity =
    isSelf || (privacy?.showActivity ?? true);
  if (canSeeActivity) {
    live = await getLiveForUser(profile.userId);
  }

  return json(
    {
      profile: publicProfileFields(profile, {
        showLinks: isSelf || (privacy?.showLinks ?? true),
      }),
      relation: isSelf ? "self" : isFriend ? "friend" : "other",
      playtime,
      live,
      lastSeenAt:
        isSelf || (isFriend && canSeeActivity) ? profile.lastSeenAt : null,
    },
    {},
    request,
  );
}

export async function OPTIONS(request: Request) {
  return options(request);
}
