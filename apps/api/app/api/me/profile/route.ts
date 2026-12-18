import { eq } from "drizzle-orm";
import { z } from "zod";
import { db } from "@/lib/db";
import { error, json, options, slugifyUsername } from "@/lib/http";
import { ownerProfileFields } from "@/lib/presence";
import { normalizeDiscordUrl, normalizeSteamUrl } from "@/lib/profile-links";
import { profiles } from "@/lib/schema";
import { requireSession } from "@/lib/session";

const avatarUrlSchema = z
  .string()
  .max(400_000)
  .refine(
    (value) =>
      value.startsWith("data:image/") ||
      /^https?:\/\//i.test(value),
    "avatarUrl must be an http(s) or data:image URL",
  );

const patchSchema = z.object({
  username: z
    .string()
    .min(3)
    .max(24)
    .regex(/^[a-z0-9_]+$/i)
    .optional(),
  displayName: z.string().min(1).max(64).optional(),
  bio: z.string().max(280).optional(),
  avatarUrl: avatarUrlSchema.nullable().optional(),
  discordUrl: z.string().max(200).nullable().optional(),
  steamUrl: z.string().max(200).nullable().optional(),
});

export async function GET(request: Request) {
  const session = await requireSession(request);
  if (!session) return error("Unauthorized", 401, request);

  const profile = await db.query.profiles.findFirst({
    where: eq(profiles.userId, session.user.id),
  });
  return json(
    {
      profile: profile ? ownerProfileFields(profile) : null,
      user: session.user,
    },
    {},
    request,
  );
}

export async function PATCH(request: Request) {
  const session = await requireSession(request);
  if (!session) return error("Unauthorized", 401, request);

  const body = patchSchema.safeParse(await request.json());
  if (!body.success) return error("Invalid body", 400, request, body.error.flatten());

  const updates: Partial<typeof profiles.$inferInsert> = {};
  if (body.data.displayName !== undefined) updates.displayName = body.data.displayName;
  if (body.data.bio !== undefined) updates.bio = body.data.bio;
  if (body.data.avatarUrl !== undefined) updates.avatarUrl = body.data.avatarUrl;
  if (body.data.discordUrl !== undefined) {
    if (body.data.discordUrl == null || body.data.discordUrl.trim() === "") {
      updates.discordUrl = null;
    } else {
      const discordUrl = normalizeDiscordUrl(body.data.discordUrl);
      if (!discordUrl) {
        return error("Discord link must be a discord.com/users/id URL or numeric user id", 400, request);
      }
      updates.discordUrl = discordUrl;
    }
  }
  if (body.data.steamUrl !== undefined) {
    if (body.data.steamUrl == null || body.data.steamUrl.trim() === "") {
      updates.steamUrl = null;
    } else {
      const steamUrl = normalizeSteamUrl(body.data.steamUrl);
      if (!steamUrl) {
        return error("Steam link must be a SteamID64 or steamcommunity.com profile URL", 400, request);
      }
      updates.steamUrl = steamUrl;
    }
  }
  if (body.data.username !== undefined) {
    const username = slugifyUsername(body.data.username);
    const clash = await db.query.profiles.findFirst({
      where: eq(profiles.username, username),
    });
    if (clash && clash.userId !== session.user.id) {
      return error("Username taken", 409, request);
    }
    updates.username = username;
  }

  if (Object.keys(updates).length === 0) {
    return error("No changes", 400, request);
  }

  await db
    .update(profiles)
    .set(updates)
    .where(eq(profiles.userId, session.user.id));

  const profile = await db.query.profiles.findFirst({
    where: eq(profiles.userId, session.user.id),
  });
  return json(
    { profile: profile ? ownerProfileFields(profile) : null },
    {},
    request,
  );
}

export async function OPTIONS(request: Request) {
  return options(request);
}
