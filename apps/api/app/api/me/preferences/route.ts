import { eq } from "drizzle-orm";
import { z } from "zod";
import { db } from "@/lib/db";
import { error, json, options } from "@/lib/http";
import { preferences } from "@/lib/schema";
import { requireSession } from "@/lib/session";

const patchSchema = z.object({
  theme: z.string().min(1).max(64).optional(),
  discordPresence: z.boolean().optional(),
  syncEnabled: z.boolean().optional(),
  extra: z.record(z.string(), z.unknown()).optional(),
});

export async function GET(request: Request) {
  const session = await requireSession(request);
  if (!session) return error("Unauthorized", 401, request);
  const prefs = await db.query.preferences.findFirst({
    where: eq(preferences.userId, session.user.id),
  });
  return json({ preferences: prefs }, {}, request);
}

export async function PATCH(request: Request) {
  const session = await requireSession(request);
  if (!session) return error("Unauthorized", 401, request);
  const body = patchSchema.safeParse(await request.json());
  if (!body.success) return error("Invalid body", 400, request, body.error.flatten());

  const current = await db.query.preferences.findFirst({
    where: eq(preferences.userId, session.user.id),
  });
  const nextExtra =
    body.data.extra && typeof body.data.extra === "object"
      ? { ...(current?.extra || {}), ...body.data.extra }
      : undefined;

  await db
    .update(preferences)
    .set({
      ...body.data,
      ...(nextExtra ? { extra: nextExtra } : {}),
    })
    .where(eq(preferences.userId, session.user.id));

  const prefs = await db.query.preferences.findFirst({
    where: eq(preferences.userId, session.user.id),
  });
  return json({ preferences: prefs }, {}, request);
}

export async function OPTIONS(request: Request) {
  return options(request);
}
