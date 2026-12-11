import { eq } from "drizzle-orm";
import { db } from "./db";
import { preferences, privacySettings, profiles, syncState } from "./schema";
import { slugifyUsername } from "./http";

export async function ensureUserDefaults(
  userId: string,
  name: string,
  email: string,
) {
  const existing = await db.query.profiles.findFirst({
    where: eq(profiles.userId, userId),
  });
  if (existing) return existing;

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

  return db.query.profiles.findFirst({
    where: eq(profiles.userId, userId),
  });
}
