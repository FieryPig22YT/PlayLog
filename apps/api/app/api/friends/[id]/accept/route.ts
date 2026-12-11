import { and, eq } from "drizzle-orm";
import { db } from "@/lib/db";
import { invalidateAcceptedFriendIds } from "@/lib/friends";
import { error, json, newId, options } from "@/lib/http";
import { activityEvents, friendships } from "@/lib/schema";
import { requireSession } from "@/lib/session";

type Params = { params: Promise<{ id: string }> };

export async function POST(request: Request, { params }: Params) {
  const session = await requireSession(request);
  if (!session) return error("Unauthorized", 401, request);

  const { id } = await params;
  const friendship = await db.query.friendships.findFirst({
    where: and(
      eq(friendships.id, id),
      eq(friendships.addresseeId, session.user.id),
      eq(friendships.status, "pending"),
    ),
  });
  if (!friendship) return error("Friend request not found", 404, request);

  await db
    .update(friendships)
    .set({ status: "accepted" })
    .where(eq(friendships.id, id));

  invalidateAcceptedFriendIds(session.user.id);
  invalidateAcceptedFriendIds(friendship.requesterId);

  await db.insert(activityEvents).values({
    id: newId("act_"),
    userId: session.user.id,
    type: "friend_accepted",
    payload: { friendshipId: id, requesterId: friendship.requesterId },
  });

  return json({ ok: true, friendshipId: id, status: "accepted" }, {}, request);
}

export async function OPTIONS(request: Request) {
  return options(request);
}
