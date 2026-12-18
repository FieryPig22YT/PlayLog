import { eq } from "drizzle-orm";
import { db } from "@/lib/db";
import { error, json, options } from "@/lib/http";
import { profiles, user } from "@/lib/schema";
import { requireSession } from "@/lib/session";

export async function DELETE(request: Request) {
  const session = await requireSession(request, { skipPresence: true });
  if (!session) return error("Unauthorized", 401, request);

  const profile = await db.query.profiles.findFirst({
    where: eq(profiles.userId, session.user.id),
  });
  const avatarUrl = profile?.avatarUrl || "";
  if (avatarUrl.startsWith("https://") && process.env.BLOB_READ_WRITE_TOKEN) {
    try {
      const { del } = await import("@vercel/blob");
      await del(avatarUrl, { token: process.env.BLOB_READ_WRITE_TOKEN });
    } catch {
      // Account rows still delete if the blob is already gone.
    }
  }

  await db.delete(user).where(eq(user.id, session.user.id));
  return json({ ok: true }, {}, request);
}

export async function OPTIONS(request: Request) {
  return options(request);
}
