import { and, desc, eq, inArray, or, sql } from "drizzle-orm";
import { db } from "@/lib/db";
import { listAcceptedFriendIds, profilesByUserIds } from "@/lib/friends";
import {
  playtimeAggregates,
  privacySettings,
  syncState,
  type LibraryCloudSnapshot,
} from "@/lib/schema";

export const LEADERBOARD_KINDS = [
  "hours",
  "top_game",
  "today",
  "week",
  "achievements",
  "library",
  "sessions",
] as const;

export type LeaderboardKind = (typeof LEADERBOARD_KINDS)[number];

export type LeaderboardRow = {
  rank: number;
  userId: string;
  username: string;
  displayName: string;
  avatarUrl: string | null;
  value: number;
  label?: string;
  detail?: string;
  gameName?: string | null;
  gameKey?: string | null;
  totalSeconds?: number;
  gameCount?: number;
  isSelf: boolean;
};

function asKind(raw: string | null | undefined): LeaderboardKind {
  const value = String(raw || "hours").trim().toLowerCase();
  if ((LEADERBOARD_KINDS as readonly string[]).includes(value)) {
    return value as LeaderboardKind;
  }
  return "hours";
}

async function resolveUserFilter(selfId: string, scope: string) {
  if (scope !== "friends") return null as string[] | null;
  const friends = await listAcceptedFriendIds(selfId);
  return [...friends, selfId];
}

function privacyOk(selfId: string) {
  return or(
    eq(playtimeAggregates.userId, selfId),
    eq(privacySettings.showOnLeaderboards, true),
    sql`${privacySettings.userId} is null`,
  );
}

function privacyOkSync(selfId: string) {
  return or(
    eq(syncState.userId, selfId),
    eq(privacySettings.showOnLeaderboards, true),
    sql`${privacySettings.userId} is null`,
  );
}

function startOfUtcDay(date = new Date()) {
  return new Date(
    Date.UTC(date.getUTCFullYear(), date.getUTCMonth(), date.getUTCDate()),
  );
}

function startOfUtcWeek(date = new Date()) {
  const day = startOfUtcDay(date);
  // Monday-start week in UTC.
  const weekday = day.getUTCDay();
  const offset = weekday === 0 ? 6 : weekday - 1;
  day.setUTCDate(day.getUTCDate() - offset);
  return day;
}

function sessionSecondsInRange(
  snapshot: LibraryCloudSnapshot | null | undefined,
  since: Date,
) {
  if (!snapshot || !Array.isArray(snapshot.sessions)) return 0;
  let total = 0;
  for (const session of snapshot.sessions) {
    const source = String(session.source || "");
    if (source === "import") continue;
    const startedRaw = String(session.startedAt || "");
    if (!startedRaw) continue;
    const started = new Date(startedRaw);
    if (Number.isNaN(started.getTime()) || started < since) continue;
    const seconds = Math.max(0, Math.floor(Number(session.seconds) || 0));
    total += seconds;
  }
  return total;
}

function achievementCount(snapshot: LibraryCloudSnapshot | null | undefined) {
  const settings = snapshot?.settings;
  if (!settings || typeof settings !== "object") return 0;
  const list = (settings as Record<string, unknown>).achievements;
  if (!Array.isArray(list)) return 0;
  let count = 0;
  for (const item of list) {
    if (!item || typeof item !== "object") continue;
    if ((item as Record<string, unknown>).done) count += 1;
  }
  return count;
}

function formatHoursLabel(seconds: number) {
  // Same rounding as the desktop "logged" total.
  const total = Math.max(0, Number(seconds) || 0);
  if (total < 30) return "0m";
  if (total < 3600) return `${Math.round(total / 60)}m`;
  const shown = Math.round((total / 3600) * 10) / 10;
  return `${shown.toFixed(1).replace(/\.0$/, "")}h`;
}

async function attachProfiles(
  selfId: string,
  rows: Array<{
    userId: string;
    value: number;
    label?: string;
    detail?: string;
    gameName?: string | null;
    gameKey?: string | null;
    totalSeconds?: number;
    gameCount?: number;
  }>,
) {
  const profileMap = await profilesByUserIds(rows.map((row) => row.userId));
  const ranked: LeaderboardRow[] = [];
  let rank = 0;
  for (const row of rows) {
    const profile = profileMap.get(row.userId);
    if (!profile) continue;
    rank += 1;
    ranked.push({
      rank,
      userId: row.userId,
      username: profile.username,
      displayName: profile.displayName,
      avatarUrl: profile.avatarUrl,
      value: row.value,
      label: row.label,
      detail: row.detail,
      gameName: row.gameName ?? null,
      gameKey: row.gameKey ?? null,
      totalSeconds: row.totalSeconds,
      gameCount: row.gameCount,
      isSelf: row.userId === selfId,
    });
  }
  return ranked;
}

async function loadHoursBoard(
  selfId: string,
  userFilter: string[] | null,
  limit: number,
) {
  const base = db
    .select({
      userId: playtimeAggregates.userId,
      totalSeconds: sql<number>`coalesce(sum(${playtimeAggregates.totalSeconds}), 0)`.as(
        "total_seconds",
      ),
      gameCount: sql<number>`count(*)`.as("game_count"),
    })
    .from(playtimeAggregates)
    .leftJoin(
      privacySettings,
      eq(privacySettings.userId, playtimeAggregates.userId),
    )
    .$dynamic();

  const totals = userFilter
    ? await base
        .where(and(inArray(playtimeAggregates.userId, userFilter), privacyOk(selfId)))
        .groupBy(playtimeAggregates.userId)
        .orderBy(desc(sql`total_seconds`))
        .limit(limit)
    : await base
        .where(privacyOk(selfId))
        .groupBy(playtimeAggregates.userId)
        .orderBy(desc(sql`total_seconds`))
        .limit(limit);

  return attachProfiles(
    selfId,
    totals.map((row) => ({
      userId: row.userId,
      value: Number(row.totalSeconds) || 0,
      totalSeconds: Number(row.totalSeconds) || 0,
      gameCount: Number(row.gameCount) || 0,
      label: formatHoursLabel(Number(row.totalSeconds) || 0),
      detail: `${Number(row.gameCount) || 0} games`,
    })),
  );
}

async function loadTopGameBoard(
  selfId: string,
  userFilter: string[] | null,
  limit: number,
) {
  const privacy = privacyOk(selfId);
  const rows = await db
    .select({
      userId: playtimeAggregates.userId,
      gameKey: playtimeAggregates.gameKey,
      gameName: playtimeAggregates.gameName,
      totalSeconds: playtimeAggregates.totalSeconds,
    })
    .from(playtimeAggregates)
    .leftJoin(
      privacySettings,
      eq(privacySettings.userId, playtimeAggregates.userId),
    )
    .where(
      userFilter
        ? and(inArray(playtimeAggregates.userId, userFilter), privacy)
        : privacy,
    )
    .orderBy(desc(playtimeAggregates.totalSeconds))
    .limit(Math.min(limit * 40, 4000));

  const bestByUser = new Map<
    string,
    {
      userId: string;
      gameKey: string;
      gameName: string;
      totalSeconds: number;
    }
  >();
  for (const row of rows) {
    if (bestByUser.has(row.userId)) continue;
    bestByUser.set(row.userId, {
      userId: row.userId,
      gameKey: row.gameKey,
      gameName: row.gameName,
      totalSeconds: Number(row.totalSeconds) || 0,
    });
  }

  const ranked = Array.from(bestByUser.values())
    .sort((a, b) => b.totalSeconds - a.totalSeconds)
    .slice(0, limit);

  return attachProfiles(
    selfId,
    ranked.map((row) => ({
      userId: row.userId,
      value: row.totalSeconds,
      totalSeconds: row.totalSeconds,
      gameName: row.gameName,
      gameKey: row.gameKey,
      label: formatHoursLabel(row.totalSeconds),
      detail: row.gameName || "Top game",
    })),
  );
}

type SyncMetricRow = {
  userId: string;
  librarySnapshot: LibraryCloudSnapshot | null;
  gameCount: number | null;
  sessionCount: number | null;
};

/** Global today/week/achievements must not deserialize every library JSON. */
const GLOBAL_SNAPSHOT_CANDIDATE_LIMIT = 120;

const boardCache = new Map<
  string,
  { at: number; rows: LeaderboardRow[] }
>();
const BOARD_CACHE_MS = 20_000;

function boardCacheKey(
  selfId: string,
  kind: string,
  scope: string,
  limit: number,
  userFilter: string[] | null,
) {
  const filterKey = userFilter ? userFilter.slice().sort().join(",") : "*";
  return `${selfId}|${kind}|${scope}|${limit}|${filterKey}`;
}

function readBoardCache(key: string) {
  const hit = boardCache.get(key);
  if (!hit) return null;
  if (Date.now() - hit.at > BOARD_CACHE_MS) {
    boardCache.delete(key);
    return null;
  }
  return hit.rows;
}

function writeBoardCache(key: string, rows: LeaderboardRow[]) {
  boardCache.set(key, { at: Date.now(), rows });
  if (boardCache.size > 64) {
    const oldest = boardCache.keys().next().value;
    if (oldest) boardCache.delete(oldest);
  }
}

async function loadSyncMetricRows(
  selfId: string,
  userFilter: string[] | null,
  needSnapshot: boolean,
) {
  if (needSnapshot) {
    // Friends scope is small; global must bound how many huge JSON blobs we pull.
    let ids = userFilter;
    if (!ids) {
      const candidates = await db
        .select({ userId: syncState.userId })
        .from(syncState)
        .leftJoin(
          privacySettings,
          eq(privacySettings.userId, syncState.userId),
        )
        .where(
          and(
            privacyOkSync(selfId),
            sql`${syncState.librarySnapshot} is not null`,
          ),
        )
        .orderBy(
          desc(sql`coalesce(${syncState.gameCount}, 0)`),
          desc(syncState.lastSyncedAt),
        )
        .limit(GLOBAL_SNAPSHOT_CANDIDATE_LIMIT);
      ids = candidates.map((row) => row.userId);
      if (!ids.includes(selfId)) ids = [...ids, selfId];
    }
    if (ids.length === 0) return [] as SyncMetricRow[];

    const rows = await db
      .select({
        userId: syncState.userId,
        librarySnapshot: syncState.librarySnapshot,
        gameCount: syncState.gameCount,
        sessionCount: syncState.sessionCount,
      })
      .from(syncState)
      .leftJoin(privacySettings, eq(privacySettings.userId, syncState.userId))
      .where(and(inArray(syncState.userId, ids), privacyOkSync(selfId)));
    return rows as SyncMetricRow[];
  }

  // library / sessions boards only need the counters — skip huge snapshot JSON.
  const lean = db
    .select({
      userId: syncState.userId,
      gameCount: syncState.gameCount,
      sessionCount: syncState.sessionCount,
    })
    .from(syncState)
    .leftJoin(privacySettings, eq(privacySettings.userId, syncState.userId))
    .$dynamic();
  const rows = userFilter
    ? await lean.where(
        and(inArray(syncState.userId, userFilter), privacyOkSync(selfId)),
      )
    : await lean
        .where(privacyOkSync(selfId))
        .orderBy(desc(sql`coalesce(${syncState.gameCount}, 0)`))
        .limit(Math.max(GLOBAL_SNAPSHOT_CANDIDATE_LIMIT, 200));
  return rows.map((row) => ({
    userId: row.userId,
    librarySnapshot: null as LibraryCloudSnapshot | null,
    gameCount: row.gameCount,
    sessionCount: row.sessionCount,
  }));
}

function scoreSyncMetric(
  row: SyncMetricRow,
  metric: "today" | "week" | "achievements" | "library" | "sessions",
  since: Date | null,
) {
  const snapshot = row.librarySnapshot;
  let value = 0;
  let label = "";
  let detail = "";
  let totalSeconds: number | undefined;
  let gameCount: number | undefined;

  if (metric === "today" || metric === "week") {
    value = sessionSecondsInRange(snapshot, since!);
    totalSeconds = value;
    label = formatHoursLabel(value);
    detail = metric === "today" ? "Played today" : "Played this week";
  } else if (metric === "achievements") {
    value = achievementCount(snapshot);
    label = String(value);
    detail = value === 1 ? "achievement" : "achievements";
  } else if (metric === "library") {
    value = Number(row.gameCount) || snapshot?.games?.length || 0;
    gameCount = value;
    label = String(value);
    detail = value === 1 ? "game" : "games";
  } else {
    value = Number(row.sessionCount) || snapshot?.sessions?.length || 0;
    label = String(value);
    detail = value === 1 ? "session" : "sessions";
  }

  return {
    userId: row.userId,
    value,
    label,
    detail,
    totalSeconds,
    gameCount,
  };
}

async function loadSnapshotMetricBoard(
  selfId: string,
  userFilter: string[] | null,
  limit: number,
  metric: "today" | "week" | "achievements" | "library" | "sessions",
  cachedRows?: SyncMetricRow[] | null,
) {
  const needSnapshot =
    metric === "today" || metric === "week" || metric === "achievements";
  const rows =
    cachedRows || (await loadSyncMetricRows(selfId, userFilter, needSnapshot));

  const since =
    metric === "today"
      ? startOfUtcDay()
      : metric === "week"
        ? startOfUtcWeek()
        : null;

  const scored = rows
    .map((row) => scoreSyncMetric(row, metric, since))
    .filter((row) => row.value > 0)
    .sort((a, b) => b.value - a.value)
    .slice(0, limit);

  return attachProfiles(selfId, scored);
}

export async function loadLeaderboard(
  selfId: string,
  options: {
    kind?: string | null;
    scope?: string | null;
    limit?: number;
    userFilter?: string[] | null;
    syncRows?: SyncMetricRow[] | null;
  } = {},
) {
  const kind = asKind(options.kind);
  const scope = options.scope === "friends" ? "friends" : "global";
  const limit = Math.min(Math.max(Number(options.limit) || 50, 1), 100);
  const userFilter =
    options.userFilter !== undefined
      ? options.userFilter
      : await resolveUserFilter(selfId, scope);
  if (userFilter && userFilter.length === 0) {
    return { kind, scope, leaderboard: [] as LeaderboardRow[] };
  }

  const cacheKey = boardCacheKey(selfId, kind, scope, limit, userFilter);
  // Shared syncRows path (multi-board) skips cache so one load still fills many boards.
  if (!options.syncRows) {
    const cached = readBoardCache(cacheKey);
    if (cached) return { kind, scope, leaderboard: cached };
  }

  let leaderboard: LeaderboardRow[] = [];
  if (kind === "hours") {
    leaderboard = await loadHoursBoard(selfId, userFilter, limit);
  } else if (kind === "top_game") {
    leaderboard = await loadTopGameBoard(selfId, userFilter, limit);
  } else {
    leaderboard = await loadSnapshotMetricBoard(
      selfId,
      userFilter,
      limit,
      kind,
      options.syncRows,
    );
  }

  if (!options.syncRows) writeBoardCache(cacheKey, leaderboard);
  return { kind, scope, leaderboard };
}

export async function loadLeaderboardBundle(
  selfId: string,
  options: {
    scope?: string | null;
    limit?: number;
    kinds?: string[] | null;
  } = {},
) {
  const scope = options.scope === "friends" ? "friends" : "global";
  const limit = Math.min(Math.max(Number(options.limit) || 50, 1), 100);
  const kinds = (options.kinds && options.kinds.length
    ? options.kinds
    : [...LEADERBOARD_KINDS]
  )
    .map((kind) => asKind(kind))
    .filter((kind, index, list) => list.indexOf(kind) === index);

  const userFilter = await resolveUserFilter(selfId, scope);
  if (userFilter && userFilter.length === 0) {
    const empty: Record<string, LeaderboardRow[]> = {};
    for (const kind of kinds) empty[kind] = [];
    return {
      scope,
      kinds,
      boards: empty,
      leaderboard: [] as LeaderboardRow[],
    };
  }

  const needsSnapshot = kinds.some(
    (kind) => kind === "today" || kind === "week" || kind === "achievements",
  );
  const needsLean = kinds.some(
    (kind) => kind === "library" || kind === "sessions",
  );
  let syncRows: SyncMetricRow[] | null = null;
  if (needsSnapshot) {
    syncRows = await loadSyncMetricRows(selfId, userFilter, true);
  } else if (needsLean) {
    syncRows = await loadSyncMetricRows(selfId, userFilter, false);
  }

  const boards: Record<string, LeaderboardRow[]> = {};
  await Promise.all(
    kinds.map(async (kind) => {
      const result = await loadLeaderboard(selfId, {
        kind,
        scope,
        limit,
        userFilter,
        syncRows:
          kind === "hours" || kind === "top_game" ? null : syncRows,
      });
      boards[kind] = result.leaderboard;
    }),
  );

  return {
    scope,
    kinds,
    boards,
    // Backward-compatible default board for older desktop clients.
    leaderboard: boards.hours || [],
  };
}
