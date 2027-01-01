import { createHash } from "crypto";
import type { LibraryCloudSnapshot } from "./schema";

const MAX_GAMES = 2000;
const MAX_SESSIONS = 20000;
const MAX_NOTES = 8000;
const MAX_TAGS = 32;
const MAX_COVER_URL = 512;
const MAX_SNAPSHOT_CHARS = 3_500_000;

const SETTINGS_ALLOW = new Set([
  "theme",
  "ignored",
  "goals",
  "missions",
  "achievements",
  "records",
  "counters",
  "dismissed",
  "stats",
]);

function asString(value: unknown, max = 500) {
  if (value == null) return "";
  return String(value).slice(0, max);
}

function asBool(value: unknown) {
  return !!value;
}

function asInt(value: unknown, min = 0, max = Number.MAX_SAFE_INTEGER) {
  const n = Math.floor(Number(value) || 0);
  if (!Number.isFinite(n)) return min;
  return Math.min(max, Math.max(min, n));
}

function asTags(value: unknown) {
  if (!Array.isArray(value)) {
    if (typeof value === "string" && value.trim()) return [value.trim().slice(0, 48)];
    return [] as string[];
  }
  const out: string[] = [];
  for (const item of value) {
    const tag = asString(item, 48).trim();
    if (!tag) continue;
    out.push(tag);
    if (out.length >= MAX_TAGS) break;
  }
  return out;
}

const MINECRAFT_CLOUD_COVER =
  "https://store-images.s-microsoft.com/image/apps.42664.13510798885735219.3576178f-5830-46af-9837-7194db7781e8.b3e584ef-cdd4-4e1c-ad75-beebd48b7018?w=920&h=920&q=90";
const ROBLOX_CLOUD_COVER =
  "https://upload.wikimedia.org/wikipedia/commons/1/1e/Roblox_Logo_2025.png";

function knownCloudCover(name: string) {
  const key = gameNameKey(name);
  if (/^minecraft(?:for|windows|pc|launcher|preview|beta|java|bedrock|and|edition|\d+)*$/.test(key)) {
    return MINECRAFT_CLOUD_COVER;
  }
  if (key === "roblox" || /^roblox\b/i.test(name.trim())) return ROBLOX_CLOUD_COVER;
  return "";
}

/** Prefer remote/Steam covers; drop local /covers/ paths and huge data: URLs. */
export function sanitizeCover(cover: unknown, platform: string, appId: string, name = "") {
  const raw = asString(cover, MAX_COVER_URL).trim();
  if (platform === "steam" && appId) {
    return `https://cdn.cloudflare.steamstatic.com/steam/apps/${appId}/header.jpg`;
  }
  if (raw && !raw.startsWith("data:") && !raw.startsWith("/covers/") && /^https?:\/\//i.test(raw)) {
    return raw.slice(0, MAX_COVER_URL);
  }
  return knownCloudCover(name);
}

function gameNameKey(name: string) {
  return name
    .toLowerCase()
    .replace(/[®™©]/g, "")
    .replace(/\((?:windows|pc|win32|win64|x64|gamepass|xbox|steam|epic|gog)\)/g, "")
    .replace(/[^a-z0-9]+/g, "");
}

function launchIdentityKey(launchUrl: string) {
  let text = launchUrl.trim();
  if (!text) return "";
  try {
    text = decodeURIComponent(text);
  } catch {
    /* keep raw */
  }
  const hash = text.indexOf("#");
  if (hash >= 0) text = text.slice(0, hash);
  const query = text.indexOf("?");
  if (query >= 0) text = text.slice(0, query);
  text = text.replace(/\/+$/, "").toLowerCase();
  const steam = text.match(/^steam:\/\/rungameid\/(\d+)/);
  if (steam) return `steam-app:${steam[1]}`;
  const epic = text.match(/^com\.epicgames\.launcher:\/\/apps\/(.+)$/);
  if (epic) {
    const decoded = epic[1];
    if (decoded.includes(":")) {
      const parts = decoded.split(":");
      if (parts.length >= 3 && parts[2]) return `epic-app:${parts[2].toLowerCase()}`;
      if (parts.length >= 2 && parts[1]) return `epic-id:${parts[1].toLowerCase()}`;
    }
    return `epic-launch:${decoded.toLowerCase()}`;
  }
  return `launch:${text}`;
}

function gameIdentityKeys(game: Record<string, unknown>) {
  const keys = new Set<string>();
  const platform = asString(game.platform, 32).trim().toLowerCase();
  const appId = asString(game.appId, 64).trim().toLowerCase();
  if (appId) {
    if (platform) keys.add(`plat-app:${platform}:${appId}`);
    if (platform === "steam" || /^\d+$/.test(appId)) keys.add(`steam-app:${appId}`);
    else if (platform === "epic" || appId.includes("-") || appId.length >= 16) keys.add(`epic-app:${appId}`);
    else keys.add(`app:${appId}`);
  }
  const launch = launchIdentityKey(asString(game.launchUrl, 512));
  if (launch) keys.add(launch);
  for (const exeName of asTags(game.exeNames)) {
    const base = exeName.replace(/^.*[\\/]/, "").replace(/\.[^.]+$/, "").toLowerCase();
    if (!base) continue;
    if (/^(unitycrashhandler|crashpad|launcher|setup|install|unins\d*|vcredist|dxsetup|easyanticheat|eac|battleye)/.test(base)) {
      continue;
    }
    keys.add(`exename:${base}`);
  }
  const nameKey = gameNameKey(asString(game.name, 200));
  if (nameKey.length >= 3) {
    if (platform) keys.add(`plat-name:${platform}:${nameKey}`);
    keys.add(`name:${nameKey}`);
  }
  return keys;
}

function collapseDuplicateGames(games: Record<string, unknown>[]) {
  const parent = games.map((_, index) => index);
  const find = (index: number) => {
    let cur = index;
    let hop = 0;
    while (parent[cur] !== cur && hop < 64) {
      cur = parent[cur];
      hop += 1;
    }
    return cur;
  };
  const join = (a: number, b: number) => {
    const ra = find(a);
    const rb = find(b);
    if (ra !== rb) parent[rb] = ra;
  };
  const owner = new Map<string, number>();
  games.forEach((game, index) => {
    for (const key of gameIdentityKeys(game)) {
      const prior = owner.get(key);
      if (prior == null) owner.set(key, index);
      else join(prior, index);
    }
  });
  const groups = new Map<number, number[]>();
  games.forEach((_, index) => {
    const root = find(index);
    const bucket = groups.get(root) || [];
    bucket.push(index);
    groups.set(root, bucket);
  });
  const kept: Record<string, unknown>[] = [];
  const idMap = new Map<string, string>();
  for (const members of groups.values()) {
    let keeperIndex = members[0];
    let best = Number(games[keeperIndex].playtimeSeconds) || 0;
    for (const index of members) {
      const score = Number(games[index].playtimeSeconds) || 0;
      if (score > best) {
        best = score;
        keeperIndex = index;
      }
    }
    const keeper = { ...games[keeperIndex] };
    const keeperId = asString(keeper.id, 64);
    for (const index of members) {
      const loser = games[index];
      const loserId = asString(loser.id, 64);
      if (loserId) idMap.set(loserId, keeperId);
      if (index === keeperIndex) continue;
      for (const field of ["appId", "launchUrl", "cover", "notes", "status", "lastPlayed", "addedAt"]) {
        if (!keeper[field] && loser[field]) keeper[field] = loser[field];
      }
      keeper.playtimeSeconds = Math.max(
        Number(keeper.playtimeSeconds) || 0,
        Number(loser.playtimeSeconds) || 0,
      );
      keeper.favorite = !!(keeper.favorite || loser.favorite);
      keeper.pinned = !!(keeper.pinned || loser.pinned);
      keeper.hasCover = !!(keeper.hasCover || loser.hasCover);
    }
    kept.push(keeper);
  }
  return { games: kept, idMap };
}

function sanitizeGame(raw: Record<string, unknown>) {
  const id = asString(raw.id, 64).trim();
  const name = asString(raw.name, 200).trim();
  if (!id || !name) return null;
  const platform = asString(raw.platform, 32).trim() || "manual";
  const appId = asString(raw.appId, 32).trim();
  const notes = asString(raw.notes, MAX_NOTES);
  const goalRaw = raw.goalHours;
  const goalHours =
    goalRaw == null || goalRaw === ""
      ? null
      : Math.min(100000, Math.max(0, Number(goalRaw) || 0));

  return {
    id,
    name,
    platform,
    appId,
    // Machine-local paths stay on the PC — never store them in the cloud snapshot.
    exePath: "",
    installDir: "",
    exeNames: asTags(raw.exeNames).slice(0, 16),
    launchUrl: asString(raw.launchUrl, 512),
    cover: sanitizeCover(raw.cover, platform, appId, name),
    hasCover: asBool(raw.hasCover),
    coverSkip: asBool(raw.coverSkip),
    status: asString(raw.status, 32) || "backlog",
    rating: asInt(raw.rating, 0, 5),
    notes,
    tags: asTags(raw.tags),
    favorite: asBool(raw.favorite),
    pinned: asBool(raw.pinned),
    hidden: asBool(raw.hidden),
    playtimeSeconds: asInt(raw.playtimeSeconds, 0, 1_000_000_000),
    lastPlayed: asString(raw.lastPlayed, 64) || null,
    addedAt: asString(raw.addedAt, 64) || null,
    goalHours,
  };
}

type SanitizedSession = {
  id: string;
  gameId: string;
  startedAt: string;
  endedAt: string | null;
  seconds: number;
  source: string;
  seedSeconds?: number;
  foldedSeconds?: number;
};

function sanitizeSession(raw: Record<string, unknown>, knownGames: Set<string>): SanitizedSession | null {
  const id = asString(raw.id, 64).trim();
  const gameId = asString(raw.gameId, 64).trim();
  if (!id || !gameId || !knownGames.has(gameId)) return null;
  const startedAt = asString(raw.startedAt, 64);
  if (!startedAt) return null;
  const seconds = asInt(raw.seconds, 0, 1_000_000_000);
  const row: SanitizedSession = {
    id,
    gameId,
    startedAt,
    endedAt: asString(raw.endedAt, 64) || null,
    seconds,
    source: asString(raw.source, 32) || "manual",
  };
  const seed = asInt(raw.seedSeconds, 0, seconds);
  if (seed > 0) row.seedSeconds = seed;
  const folded = asInt(raw.foldedSeconds, 0, 1_000_000_000);
  if (folded > 0) row.foldedSeconds = folded;
  return row;
}

function sanitizeStats(raw: unknown) {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) return null;
  const src = raw as Record<string, unknown>;
  const daysIn =
    src.days && typeof src.days === "object" && !Array.isArray(src.days)
      ? (src.days as Record<string, unknown>)
      : {};
  const days: Record<string, number> = {};
  for (const key of Object.keys(daysIn).slice(0, 400)) {
    const stamp = asString(key, 16).trim();
    if (!stamp) continue;
    days[stamp] = asInt(daysIn[key], 0, 1_000_000_000);
  }
  return {
    dayKey: asString(src.dayKey, 16),
    todaySeconds: asInt(src.todaySeconds, 0, 1_000_000_000),
    weekSeconds: asInt(src.weekSeconds, 0, 1_000_000_000),
    totalSeconds: asInt(src.totalSeconds, 0, 1_000_000_000),
    streak: asInt(src.streak, 0, 100000),
    bestStreak: asInt(src.bestStreak, 0, 100000),
    sessionCount: asInt(src.sessionCount, 0, MAX_SESSIONS),
    days,
    updatedAt: asString(src.updatedAt, 64) || null,
  };
}

function sanitizeSettings(raw: unknown) {
  if (!raw || typeof raw !== "object" || Array.isArray(raw)) return {};
  const src = raw as Record<string, unknown>;
  const out: Record<string, unknown> = {};
  for (const key of SETTINGS_ALLOW) {
    if (!(key in src)) continue;
    const value = src[key];
    if (key === "theme") {
      out.theme = asString(value, 32) || "ink";
      continue;
    }
    if (key === "ignored") {
      out.ignored = asTags(value).map((name) => name.toLowerCase()).slice(0, 500);
      continue;
    }
    if (key === "stats") {
      const stats = sanitizeStats(value);
      if (stats) out.stats = stats;
      continue;
    }
    if (Array.isArray(value)) {
      out[key] = value.slice(0, 500).map((item) => {
        if (!item || typeof item !== "object") return item;
        const row = { ...(item as Record<string, unknown>) };
        // Never ship Discord secrets if they ever land in a tracker bag.
        delete row.discordClientId;
        return row;
      });
    }
  }
  return out;
}

export function sanitizeLibrarySnapshot(input: unknown): LibraryCloudSnapshot {
  if (!input || typeof input !== "object") {
    throw new Error("Library snapshot required");
  }
  const src = input as Record<string, unknown>;
  const gamesIn = Array.isArray(src.games) ? src.games : [];
  if (gamesIn.length > MAX_GAMES) {
    throw new Error(`Too many games (max ${MAX_GAMES})`);
  }
  const sanitized: Record<string, unknown>[] = [];
  const known = new Set<string>();
  for (const item of gamesIn) {
    if (!item || typeof item !== "object") continue;
    const game = sanitizeGame(item as Record<string, unknown>);
    if (!game || known.has(game.id)) continue;
    known.add(game.id);
    sanitized.push(game);
  }
  const collapsed = collapseDuplicateGames(sanitized);
  const games = collapsed.games;
  const idMap = collapsed.idMap;
  known.clear();
  for (const game of games) known.add(String(game.id || ""));

  const sessionsIn = Array.isArray(src.sessions) ? src.sessions : [];
  if (sessionsIn.length > MAX_SESSIONS) {
    throw new Error(`Too many sessions (max ${MAX_SESSIONS})`);
  }
  const sessions: Record<string, unknown>[] = [];
  const seenSessions = new Set<string>();
  for (const item of sessionsIn) {
    if (!item || typeof item !== "object") continue;
    const rawSession = item as Record<string, unknown>;
    const mappedId = idMap.get(asString(rawSession.gameId, 64).trim());
    if (mappedId) rawSession.gameId = mappedId;
    const session = sanitizeSession(rawSession, known);
    if (!session || seenSessions.has(session.id)) continue;
    seenSessions.add(session.id);
    sessions.push(session);
  }

  const snapshot: LibraryCloudSnapshot = {
    version: 1,
    games,
    sessions,
    settings: sanitizeSettings(src.settings),
  };

  const encoded = JSON.stringify(snapshot);
  if (encoded.length > MAX_SNAPSHOT_CHARS) {
    throw new Error("Library snapshot is too large");
  }
  return snapshot;
}

export function hashLibrarySnapshot(snapshot: LibraryCloudSnapshot) {
  return createHash("sha256").update(JSON.stringify(snapshot)).digest("hex");
}

export function syncMetaFromState(state: {
  libraryRevision: string;
  lastSyncedAt: Date | null;
  deviceLabel: string | null;
  contentHash: string | null;
  gameCount: number | null;
  sessionCount: number | null;
  schemaVersion: number | null;
  librarySnapshot?: LibraryCloudSnapshot | null;
  /** When set, skip reading the (possibly omitted) snapshot blob. */
  hasLibrary?: boolean;
  updatedAt?: Date | null;
}) {
  const hasLibrary =
    typeof state.hasLibrary === "boolean"
      ? state.hasLibrary
      : !!(state.librarySnapshot && Array.isArray(state.librarySnapshot.games));
  return {
    libraryRevision: state.libraryRevision,
    lastSyncedAt: state.lastSyncedAt,
    deviceLabel: state.deviceLabel,
    contentHash: state.contentHash,
    gameCount: state.gameCount ?? 0,
    sessionCount: state.sessionCount ?? 0,
    schemaVersion: state.schemaVersion ?? 1,
    hasLibrary,
    updatedAt: state.updatedAt ?? null,
  };
}

/** Derive leaderboard playtime rows from a library snapshot. */
export function playtimeFromLibrary(snapshot: LibraryCloudSnapshot) {
  const sessionCounts = new Map<string, number>();
  for (const session of snapshot.sessions) {
    const gameId = String(session.gameId || "");
    const source = String(session.source || "");
    if (!gameId || source === "import") continue;
    sessionCounts.set(gameId, (sessionCounts.get(gameId) || 0) + 1);
  }

  const rows = snapshot.games
    .filter((game) => !game.hidden)
    .slice(0, MAX_GAMES)
    .map((game) => {
      const platform = String(game.platform || "manual");
      const appId = String(game.appId || "");
      const id = String(game.id || "");
      const gameKey =
        platform === "steam" && appId ? `steam:${appId}` : `${platform}:${id || game.name || "game"}`;
      const last = game.lastPlayed ? String(game.lastPlayed) : null;
      let lastPlayedAt: string | null = null;
      if (last) {
        const date = new Date(last);
        if (!Number.isNaN(date.getTime())) lastPlayedAt = date.toISOString();
      }
      return {
        gameKey,
        gameName: String(game.name || "Game").slice(0, 200),
        steamAppId: platform === "steam" && appId ? appId : null,
        totalSeconds: asInt(game.playtimeSeconds, 0, 1_000_000_000),
        sessionCount: sessionCounts.get(id) || 0,
        lastPlayedAt,
      };
    });

  const byKey = new Map<string, (typeof rows)[number]>();
  for (const row of rows) {
    const prior = byKey.get(row.gameKey);
    if (!prior) {
      byKey.set(row.gameKey, { ...row });
      continue;
    }
    prior.totalSeconds += row.totalSeconds;
    prior.sessionCount += row.sessionCount;
    if (row.lastPlayedAt && (!prior.lastPlayedAt || row.lastPlayedAt > prior.lastPlayedAt)) {
      prior.lastPlayedAt = row.lastPlayedAt;
    }
  }
  return Array.from(byKey.values());
}

export function nextRevision(prior: string | null | undefined) {
  const n = Number(prior);
  if (Number.isFinite(n) && n >= 0) return String(Math.floor(n) + 1);
  return String(Date.now());
}
