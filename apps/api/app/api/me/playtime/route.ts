import { desc, eq, sql } from "drizzle-orm";
import { z } from "zod";
import { db } from "@/lib/db";
import { activityEvents, playtimeAggregates } from "@/lib/schema";
import { error, json, newId, options } from "@/lib/http";
import { replaceUserPlaytime } from "@/lib/playtime-write";
import { requireSession } from "@/lib/session";

const syncItemSchema = z.object({
  gameKey: z.string().min(1).max(128),
  gameName: z.string().min(1).max(200),
  steamAppId: z.string().max(32).nullable().optional(),
  totalSeconds: z.number().int().min(0),
  sessionCount: z.number().int().min(0).optional(),
  lastPlayedAt: z.string().datetime().nullable().optional(),
});

const syncSchema = z.object({
  games: z.array(syncItemSchema).max(2000),
});

export async function GET(request: Request) {
  const session = await requireSession(request);
  if (!session) return error("Unauthorized", 401, request);

  const games = await db
    .select()
    .from(playtimeAggregates)
    .where(eq(playtimeAggregates.userId, session.user.id))
    .orderBy(desc(playtimeAggregates.totalSeconds));

  const totals = await db
    .select({
      totalSeconds: sql<number>`coalesce(sum(${playtimeAggregates.totalSeconds}), 0)`,
      gameCount: sql<number>`count(*)`,
    })
    .from(playtimeAggregates)
    .where(eq(playtimeAggregates.userId, session.user.id));

  return json(
    {
      games,
      totals: {
        totalSeconds: Number(totals[0]?.totalSeconds ?? 0),
        gameCount: Number(totals[0]?.gameCount ?? 0),
      },
    },
    {},
    request,
  );
}

export async function PUT(request: Request) {
  const session = await requireSession(request);
  if (!session) return error("Unauthorized", 401, request);

  const body = syncSchema.safeParse(await request.json());
  if (!body.success) return error("Invalid body", 400, request, body.error.flatten());

  const upserted = await replaceUserPlaytime(session.user.id, body.data.games);
  if (upserted > 0) {
    await db.insert(activityEvents).values({
      id: newId("act_"),
      userId: session.user.id,
      type: "playtime_sync",
      payload: { gameCount: upserted },
    });
  }

  return json({ ok: true, upserted }, {}, request);
}

export async function OPTIONS(request: Request) {
  return options(request);
}
