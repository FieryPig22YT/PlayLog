import { eq } from "drizzle-orm";
import { db } from "./db";
import { ensureOnlineSchema } from "./ensure-schema";
import { preferences, privacySettings, profiles, syncState } from "./schema";
import { slugifyUsername } from "./http";

/** Warm-instance cache so parallel Online fan-out skips repeated profile checks. */
const readyUsers = new Set<string>();
const inflight = new Map<string, Promise<typeof profiles.$inferSelect | undefined>>();

export async function ensureUserDefaults(
  userId: string,
  name: string,
  email: string,
) {
  if (readyUsers.has(userId)) {
    return undefined;
  }
  const pending = inflight.get(userId);
  if (pending) return pending;

  const work = (async () => {
    await ensureOnlineSchema();
    const existing = await db.query.profiles.findFirst({
      where: eq(profiles.userId, userId),
    });
    if (existing) {
      readyUsers.add(userId);
      return existing;
    }

    const base =
      slugifyUsername(name) ||
      slugifyUsername(email.split("@")[0] || "player") ||
      "player";
    let username = base.toLowerCase();
    for (let i = 0; i < 8; i++) {
      const clash = await db.query.profiles.findFirst({
        where: eq(profiles.username, username),
      });
      if (!clash) break;
      username = `${base}${Math.floor(Math.random() * 9000 + 1000)}`.toLowerCase();
    }

    await db.insert(profiles).values({
      userId,
      username,
      displayName: name || username,
    });
    await db.insert(preferences).values({ userId });
    await db.insert(privacySettings).values({ userId });
    await db.insert(syncState).values({ userId });

    const created = await db.query.profiles.findFirst({
      where: eq(profiles.userId, userId),
    });
    readyUsers.add(userId);
    return created;
  })();

  inflight.set(userId, work);
  try {
    return await work;
  } finally {
    inflight.delete(userId);
  }
}
