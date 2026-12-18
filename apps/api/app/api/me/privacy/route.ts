import { eq } from "drizzle-orm";
import { z } from "zod";
import { db } from "@/lib/db";
import { error, json, options } from "@/lib/http";
import { privacySettings } from "@/lib/schema";
import { requireSession } from "@/lib/session";

const patchSchema = z.object({
  showPlaytime: z.boolean().optional(),
  showLibrary: z.boolean().optional(),
  showActivity: z.boolean().optional(),
  showOnLeaderboards: z.boolean().optional(),
  allowFriendRequests: z.boolean().optional(),
  showLinks: z.boolean().optional(),
});

export async function GET(request: Request) {
  const session = await requireSession(request);
  if (!session) return error("Unauthorized", 401, request);
  const privacy = await db.query.privacySettings.findFirst({
    where: eq(privacySettings.userId, session.user.id),
  });
  return json({ privacy }, {}, request);
}

export async function PATCH(request: Request) {
  const session = await requireSession(request);
  if (!session) return error("Unauthorized", 401, request);
  const body = patchSchema.safeParse(await request.json());
  if (!body.success) return error("Invalid body", 400, request, body.error.flatten());

  await db
    .update(privacySettings)
    .set(body.data)
    .where(eq(privacySettings.userId, session.user.id));

  const privacy = await db.query.privacySettings.findFirst({
    where: eq(privacySettings.userId, session.user.id),
  });
  return json({ privacy }, {}, request);
}

export async function OPTIONS(request: Request) {
  return options(request);
}
