import { eq } from "drizzle-orm";
import { z } from "zod";
import { db } from "@/lib/db";
import { findFriendshipBetween } from "@/lib/friends";
import { error, json, newId, options } from "@/lib/http";
import {
  activityEvents,
  friendships,
  privacySettings,
  profiles,
} from "@/lib/schema";
import { requireSession } from "@/lib/session";

const bodySchema = z.object({
  username: z.string().min(3).max(24),
});

export async function POST(request: Request) {
  const session = await requireSession(request);
  if (!session) return error("Unauthorized", 401, request);

  const body = bodySchema.safeParse(await request.json());
  if (!body.success) return error("Invalid body", 400, request, body.error.flatten());

  const target = await db.query.profiles.findFirst({
    where: eq(profiles.username, body.data.username.toLowerCase()),
  });
  if (!target) return error("User not found", 404, request);
  if (target.userId === session.user.id) {
    return error("Cannot friend yourself", 400, request);
  }

  const privacy = await db.query.privacySettings.findFirst({
    where: eq(privacySettings.userId, target.userId),
  });
  if (privacy && !privacy.allowFriendRequests) {
    return error("User is not accepting friend requests", 403, request);
  }

  const existing = await findFriendshipBetween(session.user.id, target.userId);
  if (existing) {
    return error("Friendship already exists", 409, request, {
      friendship: existing,
    });
  }

  const id = newId("fr_");
  await db.insert(friendships).values({
    id,
    requesterId: session.user.id,
    addresseeId: target.userId,
    status: "pending",
  });

  await db.insert(activityEvents).values({
    id: newId("act_"),
    userId: session.user.id,
    type: "friend_request_sent",
    payload: { toUserId: target.userId, username: target.username },
  });

  return json(
    {
      friendship: {
        id,
        status: "pending",
        user: {
          userId: target.userId,
          username: target.username,
          displayName: target.displayName,
        },
      },
    },
    { status: 201 },
    request,
  );
}

export async function OPTIONS(request: Request) {
  return options(request);
}
