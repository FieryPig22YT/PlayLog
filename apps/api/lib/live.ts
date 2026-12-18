import { and, desc, eq, gt, inArray } from "drizzle-orm";
import { db } from "./db";
import { newId } from "./http";
import { activityEvents, liveActivity, privacySettings } from "./schema";

/** Heartbeats older than this are treated as offline. */
export const LIVE_STALE_MS = 3 * 60 * 1000;
/** Only emit one feed event per gameKey within this window. */
const START_EVENT_COOLDOWN_MS = 30 * 60 * 1000;
/** Skip rewriting the same live row when a recent heartbeat already landed. */
const LIVE_WRITE_THROTTLE_MS = 45_000;

export type LivePayload = {
  gameKey: string;
  gameName: string;
  steamAppId?: string | null;
  coverUrl?: string | null;
  startedAt: Date;
  sessionSeconds: number;
  updatedAt: Date;
};

export function isLiveFresh(updatedAt: Date | null | undefined, now = Date.now()) {
  if (!updatedAt) return false;
  return now - updatedAt.getTime() < LIVE_STALE_MS;
}

export function publicLiveFields(row: typeof liveActivity.$inferSelect): LivePayload {
  return {
    gameKey: row.gameKey,
    gameName: row.gameName,
    steamAppId: row.steamAppId,
    coverUrl: row.coverUrl,
    startedAt: row.startedAt,
    sessionSeconds: row.sessionSeconds,
    updatedAt: row.updatedAt,
  };
}

export async function getLiveForUser(userId: string) {
  const row = await db.query.liveActivity.findFirst({
    where: eq(liveActivity.userId, userId),
  });
  if (!row || !isLiveFresh(row.updatedAt)) return null;
  return publicLiveFields(row);
}

export async function liveByUserIds(userIds: string[]) {
  const unique = Array.from(new Set(userIds.filter(Boolean)));
  const map = new Map<string, LivePayload>();
  if (unique.length === 0) return map;

  const cutoff = new Date(Date.now() - LIVE_STALE_MS);
  const rows = await db
    .select()
    .from(liveActivity)
    .where(
      and(
        inArray(liveActivity.userId, unique),
        gt(liveActivity.updatedAt, cutoff),
      ),
    );

  for (const row of rows) {
    map.set(row.userId, publicLiveFields(row));
  }
  return map;
}

export async function clearLive(userId: string) {
  await db.delete(liveActivity).where(eq(liveActivity.userId, userId));
}

export type UpsertLiveInput = {
  gameKey: string;
  gameName: string;
  steamAppId?: string | null;
  coverUrl?: string | null;
  startedAt: Date;
  sessionSeconds: number;
};

export async function upsertLive(userId: string, input: UpsertLiveInput) {
  const existing = await db.query.liveActivity.findFirst({
    where: eq(liveActivity.userId, userId),
  });

  const sameGame = !!(existing && existing.gameKey === input.gameKey);
  const now = Date.now();
  const incomingStart = input.startedAt.getTime();
  const existingStart = existing ? existing.startedAt.getTime() : 0;
  const existingFresh = !!(existing && isLiveFresh(existing.updatedAt, now));
  const startedMoved =
    !!existing &&
    Number.isFinite(incomingStart) &&
    Number.isFinite(existingStart) &&
    incomingStart > existingStart + 45_000;
  const sessionRestarted =
    !!existing &&
    existingFresh &&
    sameGame &&
    input.sessionSeconds + 90 < Math.max(0, Math.floor((now - existingStart) / 1000));
  // A leftover row from an earlier session of the same game must not keep the old startedAt.
  // Heartbeats send the current session start, so a newer start or a stale row begins a new clock.
  const continueSession = sameGame && existingFresh && !startedMoved && !sessionRestarted;
  const startedAt = continueSession && existing ? existing.startedAt : input.startedAt;
  const sessionSeconds = Math.max(0, Math.floor(input.sessionSeconds || 0));

  // Same game + recent write: skip the UPDATE (desktop ticks clocks from startedAt).
  if (
    continueSession &&
    existing &&
    now - existing.updatedAt.getTime() < LIVE_WRITE_THROTTLE_MS
  ) {
    return publicLiveFields({
      ...existing,
      gameName: input.gameName || existing.gameName,
      steamAppId: input.steamAppId ?? existing.steamAppId,
      coverUrl: input.coverUrl ?? existing.coverUrl,
      sessionSeconds,
    });
  }

  const values = {
    userId,
    gameKey: input.gameKey,
    gameName: input.gameName,
    steamAppId: input.steamAppId ?? null,
    coverUrl: input.coverUrl ?? null,
    startedAt,
    sessionSeconds,
    updatedAt: new Date(),
  };

  if (existing) {
    await db
      .update(liveActivity)
      .set(values)
      .where(eq(liveActivity.userId, userId));
  } else {
    await db.insert(liveActivity).values(values);
  }

  const switched = !continueSession;
  if (switched) {
    await maybeEmitStartedPlaying(userId, values);
  }

  return publicLiveFields({ ...values, userId });
}

async function maybeEmitStartedPlaying(
  userId: string,
  live: {
    gameKey: string;
    gameName: string;
    steamAppId: string | null;
    coverUrl: string | null;
    startedAt: Date;
    sessionSeconds: number;
  },
) {
  const privacy = await db.query.privacySettings.findFirst({
    where: eq(privacySettings.userId, userId),
  });
  if (privacy && privacy.showActivity === false) return;

  const recent = await db
    .select({
      type: activityEvents.type,
      payload: activityEvents.payload,
      createdAt: activityEvents.createdAt,
    })
    .from(activityEvents)
    .where(eq(activityEvents.userId, userId))
    .orderBy(desc(activityEvents.createdAt))
    .limit(8);

  const cutoff = Date.now() - START_EVENT_COOLDOWN_MS;
  const duplicate = recent.some((event) => {
    if (event.type !== "now_playing") return false;
    if (event.createdAt.getTime() < cutoff) return false;
    const payload = event.payload || {};
    return payload.gameKey === live.gameKey;
  });
  if (duplicate) return;

  await db.insert(activityEvents).values({
    id: newId("act_"),
    userId,
    type: "now_playing",
    payload: {
      gameKey: live.gameKey,
      gameName: live.gameName,
      steamAppId: live.steamAppId,
      coverUrl: live.coverUrl,
      startedAt: live.startedAt.toISOString(),
    },
  });
}
