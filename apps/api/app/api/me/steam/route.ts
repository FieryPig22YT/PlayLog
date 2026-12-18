import { eq } from "drizzle-orm";
import { z } from "zod";
import { db } from "@/lib/db";
import { normalizeSteamId, steamKnownSuggestions } from "@/lib/friends";
import { error, json, options } from "@/lib/http";
import { steamLinks } from "@/lib/schema";
import { requireSession } from "@/lib/session";

const bodySchema = z.object({
  steamId: z.string().max(32).nullable().optional(),
  friendSteamIds: z.array(z.string().max(32)).max(2000).optional(),
});

export async function POST(request: Request) {
  const session = await requireSession(request);
  if (!session) return error("Unauthorized", 401, request);

  let raw: unknown = {};
  try {
    raw = await request.json();
  } catch {
    raw = {};
  }
  const body = bodySchema.safeParse(raw);
  if (!body.success) return error("Invalid body", 400, request, body.error.flatten());

  const steamId = normalizeSteamId(body.data.steamId || "");
  try {
    if (steamId) {
      const taken = await db.query.steamLinks.findFirst({
        where: eq(steamLinks.steamId, steamId),
      });
      if (taken && taken.userId !== session.user.id) {
        return error("That Steam account is already linked", 409, request);
      }
      await db
        .insert(steamLinks)
        .values({
          userId: session.user.id,
          steamId,
          updatedAt: new Date(),
        })
        .onConflictDoUpdate({
          target: steamLinks.userId,
          set: { steamId, updatedAt: new Date() },
        });
    }

    const known = await steamKnownSuggestions(
      session.user.id,
      body.data.friendSteamIds || [],
    );
    return json({ linked: !!steamId, known }, {}, request);
  } catch (err) {
    const message = err instanceof Error ? err.message : "";
    if (/steam_links/i.test(message)) {
      return json({ linked: false, known: [] }, {}, request);
    }
    return error(message || "Steam match failed", 500, request);
  }
}

export async function OPTIONS(request: Request) {
  return options(request);
}
