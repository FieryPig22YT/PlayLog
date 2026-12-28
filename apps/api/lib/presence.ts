import { eq } from "drizzle-orm";
import { db } from "./db";
import { profiles } from "./schema";

/** IP / geo stay on the slower security cadence. */
const TOUCH_INTERVAL_MS = 60 * 60 * 1000;
/** Friends last-seen time refreshes more often than IP / geo. */
const LAST_SEEN_AT_INTERVAL_MS = 2 * 60 * 1000;
/** Skip DB reads when this warm instance recently decided no update was needed. */
const recentTouchCheck = new Map<string, number>();
const recentLastSeenAtCheck = new Map<string, number>();
const recentPresenceWrite = new Map<string, number>();
const recentAppVersion = new Map<string, string>();
const TOUCH_CHECK_CACHE_MS = 2 * 60 * 1000;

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

  const cachedAt = recentTouchCheck.get(userId) || 0;
  if (!force && Date.now() - cachedAt < TOUCH_CHECK_CACHE_MS) {
    return;
  }

  const profile = await db.query.profiles.findFirst({
    where: eq(profiles.userId, userId),
  });
  if (!profile) return;

  const lastAt = profile.lastSeenAt?.getTime() ?? 0;
  const seenStale = Date.now() - lastAt >= LAST_SEEN_AT_INTERVAL_MS;
  const lastPresenceWrite = recentPresenceWrite.get(userId) || 0;
  const presenceStale = Date.now() - lastPresenceWrite >= TOUCH_INTERVAL_MS;
  const changed =
    (presence.ip && presence.ip !== profile.lastSeenIp) ||
    (presence.city && presence.city !== profile.lastSeenCity) ||
    (presence.country && presence.country !== profile.lastSeenCountry);
  const hasPresence = !!(presence.ip || presence.city || presence.country);

  const shouldWriteSeen = force || seenStale || !profile.lastSeenAt;
  const shouldWritePresence =
    hasPresence && (force || presenceStale || changed || !profile.lastSeenIp);

  if (!shouldWriteSeen && !shouldWritePresence) {
    recentTouchCheck.set(userId, Date.now());
    recentLastSeenAtCheck.set(userId, Date.now());
    return;
  }

  await db
    .update(profiles)
    .set({
      lastSeenIp: shouldWritePresence
        ? (presence.ip ?? profile.lastSeenIp)
        : profile.lastSeenIp,
      lastSeenCity: shouldWritePresence
        ? (presence.city ?? profile.lastSeenCity)
        : profile.lastSeenCity,
      lastSeenCountry: shouldWritePresence
        ? (presence.country ?? profile.lastSeenCountry)
        : profile.lastSeenCountry,
      lastSeenAt: new Date(),
    })
    .where(eq(profiles.userId, userId));
  recentTouchCheck.set(userId, Date.now());
  recentLastSeenAtCheck.set(userId, Date.now());
  if (shouldWritePresence) recentPresenceWrite.set(userId, Date.now());
}

/**
 * Heartbeat path: refresh last-seen time and app version without writing IP / geo.
 * A new version skips the throttle, because other requests keep last-seen fresh.
 */
export async function touchLastSeenAt(userId: string, appVersion?: string) {
  const cachedAt = recentLastSeenAtCheck.get(userId) || 0;
  const versionKnown = !appVersion || recentAppVersion.get(userId) === appVersion;
  if (versionKnown && Date.now() - cachedAt < LAST_SEEN_AT_INTERVAL_MS) {
    return;
  }

  const profile = await db.query.profiles.findFirst({
    where: eq(profiles.userId, userId),
  });
  if (!profile) return;

  const lastAt = profile.lastSeenAt?.getTime() ?? 0;
  const versionChanged = !!appVersion && appVersion !== profile.appVersion;
  if (
    !versionChanged &&
    profile.lastSeenAt &&
    Date.now() - lastAt < LAST_SEEN_AT_INTERVAL_MS
  ) {
    recentLastSeenAtCheck.set(userId, Date.now());
    if (appVersion) recentAppVersion.set(userId, appVersion);
    return;
  }

  await db
    .update(profiles)
    .set({ lastSeenAt: new Date(), ...(versionChanged ? { appVersion } : {}) })
    .where(eq(profiles.userId, userId));
  recentLastSeenAtCheck.set(userId, Date.now());
  if (appVersion) recentAppVersion.set(userId, appVersion);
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
