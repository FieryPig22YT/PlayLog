import { and, eq, or } from "drizzle-orm";
import { db } from "@/lib/db";
import { invalidateAcceptedFriendIds } from "@/lib/friends";
import { error, json, options } from "@/lib/http";
import { friendships } from "@/lib/schema";
import { requireSession } from "@/lib/session";

type Params = { params: Promise<{ id: string }> };

export async function POST(request: Request, { params }: Params) {
  const session = await requireSession(request);
  if (!session) return error("Unauthorized", 401, request);

  const { id } = await params;
  const friendship = await db.query.friendships.findFirst({
    where: and(
      eq(friendships.id, id),
      or(
        eq(friendships.requesterId, session.user.id),
        eq(friendships.addresseeId, session.user.id),
      ),
    ),
  });
  if (!friendship) return error("Friendship not found", 404, request);

  await db.delete(friendships).where(eq(friendships.id, id));
  invalidateAcceptedFriendIds(friendship.requesterId);
  invalidateAcceptedFriendIds(friendship.addresseeId);
  return json({ ok: true, removed: id }, {}, request);
}

export async function OPTIONS(request: Request) {
  return options(request);
}
