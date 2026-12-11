import { eq } from "drizzle-orm";
import { z } from "zod";
import { db } from "@/lib/db";
import { error, json, options } from "@/lib/http";
import { syncMetaFromState } from "@/lib/library-sync";
import { syncState } from "@/lib/schema";
import { requireSession } from "@/lib/session";

const patchSchema = z.object({
  libraryRevision: z.string().min(1).max(128).optional(),
  deviceLabel: z.string().max(128).nullable().optional(),
});

function toSyncPayload(state: typeof syncState.$inferSelect | undefined) {
  if (!state) return null;
  // Never return the full library blob on the light sync endpoint.
  return syncMetaFromState(state);
}

export async function GET(request: Request) {
  const session = await requireSession(request);
  if (!session) return error("Unauthorized", 401, request);
  const state = await db.query.syncState.findFirst({
    where: eq(syncState.userId, session.user.id),
  });
  return json({ sync: toSyncPayload(state) }, {}, request);
}

export async function PATCH(request: Request) {
  const session = await requireSession(request);
  if (!session) return error("Unauthorized", 401, request);
  const body = patchSchema.safeParse(await request.json());
  if (!body.success) return error("Invalid body", 400, request, body.error.flatten());

  await db
    .update(syncState)
    .set({
      ...body.data,
      lastSyncedAt: new Date(),
    })
    .where(eq(syncState.userId, session.user.id));

  const state = await db.query.syncState.findFirst({
    where: eq(syncState.userId, session.user.id),
  });
  return json({ sync: toSyncPayload(state) }, {}, request);
}

export async function OPTIONS(request: Request) {
  return options(request);
}
