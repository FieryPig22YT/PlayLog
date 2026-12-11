import { eq, or } from "drizzle-orm";
import { db } from "@/lib/db";
import { profilesByUserIds } from "@/lib/friends";
import { error, json, options } from "@/lib/http";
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
  const profileMap = await profilesByUserIds(otherIds);

  const enriched = rows.map((row) => {
    const otherId =
      row.requesterId === session.user.id ? row.addresseeId : row.requesterId;
    const profile = profileMap.get(otherId);
    return {
      id: row.id,
      status: row.status,
      direction: row.requesterId === session.user.id ? "outgoing" : "incoming",
      createdAt: row.createdAt,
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
