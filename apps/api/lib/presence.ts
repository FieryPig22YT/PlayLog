import { eq } from "drizzle-orm";
import { db } from "./db";
import { profiles } from "./schema";

const TOUCH_INTERVAL_MS = 60 * 60 * 1000;
/** Skip DB reads when this warm instance recently decided no update was needed. */
const recentTouchCheck = new Map<string, number>();
const TOUCH_CHECK_CACHE_MS = 5 * 60 * 1000;

function firstForwardedIp(value: string | null) {
  if (!value) return null;
  const first = value.split(",")[0]?.trim();
  return first || null;
}

export function readClientPresence(request?: Request) {
  const headers = request?.headers;
  const ip =
    firstForwardedIp(headers?.get("x-forwarded-for") || null) ||
    headers?.get("x-real-ip")?.trim() ||
    null;
  const city = headers?.get("x-vercel-ip-city")?.trim() || null;
  const country =
    headers?.get("x-vercel-ip-country")?.trim()?.toUpperCase() || null;

  return {
    ip: ip && ip.length <= 64 ? ip : null,
    city: city ? decodeURIComponent(city).slice(0, 80) : null,
    country: country && /^[A-Z]{2}$/.test(country) ? country : null,
  };
}

export async function touchLastSeen(
  userId: string,
  request?: Request,
  force = false,
) {
  const presence = readClientPresence(request);
  if (!presence.ip && !presence.city && !presence.country) {
    return;
  }

  const cachedAt = recentTouchCheck.get(userId) || 0;
  if (!force && Date.now() - cachedAt < TOUCH_CHECK_CACHE_MS) {
    return;
  }

  const profile = await db.query.profiles.findFirst({
    where: eq(profiles.userId, userId),
  });
  if (!profile) return;

  const lastAt = profile.lastSeenAt?.getTime() ?? 0;
  const stale = Date.now() - lastAt >= TOUCH_INTERVAL_MS;
  const changed =
    (presence.ip && presence.ip !== profile.lastSeenIp) ||
    (presence.city && presence.city !== profile.lastSeenCity) ||
    (presence.country && presence.country !== profile.lastSeenCountry);

  if (!force && !stale && !changed) {
    recentTouchCheck.set(userId, Date.now());
    return;
  }

  await db
    .update(profiles)
    .set({
      lastSeenIp: presence.ip ?? profile.lastSeenIp,
      lastSeenCity: presence.city ?? profile.lastSeenCity,
      lastSeenCountry: presence.country ?? profile.lastSeenCountry,
      lastSeenAt: new Date(),
    })
    .where(eq(profiles.userId, userId));
  recentTouchCheck.set(userId, Date.now());
}

/** Public-facing profile fields — never include IP or exact network data. */
export function publicProfileFields(
  profile: typeof profiles.$inferSelect,
  opts?: { showLinks?: boolean },
) {
  const showLinks = !opts || opts.showLinks !== false;
  return {
    userId: profile.userId,
    username: profile.username,
    displayName: profile.displayName,
    bio: profile.bio,
    avatarUrl: profile.avatarUrl,
    discordUrl: showLinks ? profile.discordUrl ?? null : null,
    steamUrl: showLinks ? profile.steamUrl ?? null : null,
  };
}

/** Owner-only view: includes coarse last-seen location + IP for account security. */
export function ownerProfileFields(profile: typeof profiles.$inferSelect) {
  return {
    ...publicProfileFields(profile, { showLinks: true }),
    lastSeenIp: profile.lastSeenIp,
    lastSeenCity: profile.lastSeenCity,
    lastSeenCountry: profile.lastSeenCountry,
    lastSeenAt: profile.lastSeenAt,
    createdAt: profile.createdAt,
    updatedAt: profile.updatedAt,
  };
}
