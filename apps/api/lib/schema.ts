import {
  boolean,
  index,
  integer,
  jsonb,
  pgTable,
  text,
  timestamp,
  uniqueIndex,
} from "drizzle-orm/pg-core";

/** Better Auth core tables */
export const user = pgTable("user", {
  id: text("id").primaryKey(),
  name: text("name").notNull(),
  email: text("email").notNull().unique(),
  emailVerified: boolean("email_verified").default(false).notNull(),
  image: text("image"),
  createdAt: timestamp("created_at").defaultNow().notNull(),
  updatedAt: timestamp("updated_at")
    .defaultNow()
    .$onUpdate(() => new Date())
    .notNull(),
});

export const session = pgTable(
  "session",
  {
    id: text("id").primaryKey(),
    expiresAt: timestamp("expires_at").notNull(),
    token: text("token").notNull().unique(),
    createdAt: timestamp("created_at").defaultNow().notNull(),
    updatedAt: timestamp("updated_at")
      .$onUpdate(() => new Date())
      .notNull(),
    ipAddress: text("ip_address"),
    userAgent: text("user_agent"),
    userId: text("user_id")
      .notNull()
      .references(() => user.id, { onDelete: "cascade" }),
  },
  (t) => [index("session_user_id_idx").on(t.userId)],
);

export const account = pgTable(
  "account",
  {
    id: text("id").primaryKey(),
    accountId: text("account_id").notNull(),
    providerId: text("provider_id").notNull(),
    userId: text("user_id")
      .notNull()
      .references(() => user.id, { onDelete: "cascade" }),
    accessToken: text("access_token"),
    refreshToken: text("refresh_token"),
    idToken: text("id_token"),
    accessTokenExpiresAt: timestamp("access_token_expires_at"),
    refreshTokenExpiresAt: timestamp("refresh_token_expires_at"),
    scope: text("scope"),
    password: text("password"),
    createdAt: timestamp("created_at").defaultNow().notNull(),
    updatedAt: timestamp("updated_at")
      .$onUpdate(() => new Date())
      .notNull(),
  },
  (t) => [index("account_user_id_idx").on(t.userId)],
);

export const verification = pgTable(
  "verification",
  {
    id: text("id").primaryKey(),
    identifier: text("identifier").notNull(),
    value: text("value").notNull(),
    expiresAt: timestamp("expires_at").notNull(),
    createdAt: timestamp("created_at").defaultNow().notNull(),
    updatedAt: timestamp("updated_at")
      .defaultNow()
      .$onUpdate(() => new Date())
      .notNull(),
  },
  (t) => [index("verification_identifier_idx").on(t.identifier)],
);

/** PlayLog app tables */
export const profiles = pgTable(
  "profiles",
  {
    userId: text("user_id")
      .primaryKey()
      .references(() => user.id, { onDelete: "cascade" }),
    username: text("username").notNull(),
    displayName: text("display_name").notNull(),
    bio: text("bio").default("").notNull(),
    avatarUrl: text("avatar_url"),
    /** Public Discord profile URL the owner chose to show. */
    discordUrl: text("discord_url"),
    /** Public Steam profile URL the owner chose to show. Separate from private steam_links matching. */
    steamUrl: text("steam_url"),
    /** Last client IP seen on authenticated requests (account security; not public). */
    lastSeenIp: text("last_seen_ip"),
    /** Coarse city from Vercel geo / request headers — not GPS. */
    lastSeenCity: text("last_seen_city"),
    /** ISO 3166-1 alpha-2 country from Vercel geo — not GPS. */
    lastSeenCountry: text("last_seen_country"),
    lastSeenAt: timestamp("last_seen_at"),
    /** PlayLog version from the latest desktop heartbeat. Null until a version that sends it signs in. */
    appVersion: text("app_version"),
    createdAt: timestamp("created_at").defaultNow().notNull(),
    updatedAt: timestamp("updated_at")
      .defaultNow()
      .$onUpdate(() => new Date())
      .notNull(),
  },
  (t) => [uniqueIndex("profiles_username_uidx").on(t.username)],
);

export const preferences = pgTable("preferences", {
  userId: text("user_id")
    .primaryKey()
    .references(() => user.id, { onDelete: "cascade" }),
  theme: text("theme").default("ink").notNull(),
  discordPresence: boolean("discord_presence").default(true).notNull(),
  syncEnabled: boolean("sync_enabled").default(true).notNull(),
  extra: jsonb("extra").$type<Record<string, unknown>>().default({}).notNull(),
  updatedAt: timestamp("updated_at")
    .defaultNow()
    .$onUpdate(() => new Date())
    .notNull(),
});

export const privacySettings = pgTable("privacy_settings", {
  userId: text("user_id")
    .primaryKey()
    .references(() => user.id, { onDelete: "cascade" }),
  showPlaytime: boolean("show_playtime").default(true).notNull(),
  showLibrary: boolean("show_library").default(false).notNull(),
  showActivity: boolean("show_activity").default(true).notNull(),
  showOnLeaderboards: boolean("show_on_leaderboards").default(true).notNull(),
  allowFriendRequests: boolean("allow_friend_requests").default(true).notNull(),
  showLinks: boolean("show_links").default(true).notNull(),
  updatedAt: timestamp("updated_at")
    .defaultNow()
    .$onUpdate(() => new Date())
    .notNull(),
});

export const playtimeAggregates = pgTable(
  "playtime_aggregates",
  {
    id: text("id").primaryKey(),
    userId: text("user_id")
      .notNull()
      .references(() => user.id, { onDelete: "cascade" }),
    gameKey: text("game_key").notNull(),
    gameName: text("game_name").notNull(),
    steamAppId: text("steam_app_id"),
    totalSeconds: integer("total_seconds").default(0).notNull(),
    sessionCount: integer("session_count").default(0).notNull(),
    lastPlayedAt: timestamp("last_played_at"),
    updatedAt: timestamp("updated_at")
      .defaultNow()
      .$onUpdate(() => new Date())
      .notNull(),
  },
  (t) => [
    uniqueIndex("playtime_user_game_uidx").on(t.userId, t.gameKey),
    index("playtime_user_id_idx").on(t.userId),
    index("playtime_total_seconds_idx").on(t.totalSeconds),
    index("playtime_user_total_idx").on(t.userId, t.totalSeconds),
  ],
);

export const friendships = pgTable(
  "friendships",
  {
    id: text("id").primaryKey(),
    requesterId: text("requester_id")
      .notNull()
      .references(() => user.id, { onDelete: "cascade" }),
    addresseeId: text("addressee_id")
      .notNull()
      .references(() => user.id, { onDelete: "cascade" }),
    status: text("status").notNull().default("pending"),
    createdAt: timestamp("created_at").defaultNow().notNull(),
    updatedAt: timestamp("updated_at")
      .defaultNow()
      .$onUpdate(() => new Date())
      .notNull(),
  },
  (t) => [
    uniqueIndex("friendships_pair_uidx").on(t.requesterId, t.addresseeId),
    index("friendships_requester_idx").on(t.requesterId),
    index("friendships_addressee_idx").on(t.addresseeId),
    index("friendships_status_idx").on(t.status),
    index("friendships_status_requester_idx").on(t.status, t.requesterId),
    index("friendships_status_addressee_idx").on(t.status, t.addresseeId),
  ],
);

export const activityEvents = pgTable(
  "activity_events",
  {
    id: text("id").primaryKey(),
    userId: text("user_id")
      .notNull()
      .references(() => user.id, { onDelete: "cascade" }),
    type: text("type").notNull(),
    payload: jsonb("payload").$type<Record<string, unknown>>().default({}).notNull(),
    createdAt: timestamp("created_at").defaultNow().notNull(),
  },
  (t) => [
    index("activity_user_id_idx").on(t.userId),
    index("activity_created_at_idx").on(t.createdAt),
    index("activity_user_created_idx").on(t.userId, t.createdAt),
  ],
);

/** Current now-playing row per user (desktop heartbeats; stale rows ignored). */
export const liveActivity = pgTable(
  "live_activity",
  {
    userId: text("user_id")
      .primaryKey()
      .references(() => user.id, { onDelete: "cascade" }),
    gameKey: text("game_key").notNull(),
    gameName: text("game_name").notNull(),
    steamAppId: text("steam_app_id"),
    coverUrl: text("cover_url"),
    startedAt: timestamp("started_at").notNull(),
    sessionSeconds: integer("session_seconds").default(0).notNull(),
    /** idle = PlayLog open with no game; playing = a tracked game is running. */
    status: text("status").default("playing").notNull(),
    /** Real in-game detail from a local source, or empty when the game exposes none. */
    detail: text("detail"),
    updatedAt: timestamp("updated_at")
      .defaultNow()
      .$onUpdate(() => new Date())
      .notNull(),
  },
  (t) => [index("live_activity_updated_at_idx").on(t.updatedAt)],
);

/** Compact owner-only library snapshot for cross-device restore (no install paths / Discord secrets). */
export type LibraryCloudSnapshot = {
  version: number;
  games: Record<string, unknown>[];
  sessions: Record<string, unknown>[];
  settings?: Record<string, unknown>;
};

export const syncState = pgTable("sync_state", {
  userId: text("user_id")
    .primaryKey()
    .references(() => user.id, { onDelete: "cascade" }),
  libraryRevision: text("library_revision").default("0").notNull(),
  lastSyncedAt: timestamp("last_synced_at"),
  deviceLabel: text("device_label"),
  /** Sanitized library JSON for login-on-another-PC restore. Owner-only. */
  librarySnapshot: jsonb("library_snapshot").$type<LibraryCloudSnapshot | null>(),
  contentHash: text("content_hash"),
  gameCount: integer("game_count").default(0).notNull(),
  sessionCount: integer("session_count").default(0).notNull(),
  schemaVersion: integer("schema_version").default(1).notNull(),
  updatedAt: timestamp("updated_at")
    .defaultNow()
    .$onUpdate(() => new Date())
    .notNull(),
});

/** Private Steam account link used only to match local Steam friends to PlayLog users. */
export const steamLinks = pgTable(
  "steam_links",
  {
    userId: text("user_id")
      .primaryKey()
      .references(() => user.id, { onDelete: "cascade" }),
    steamId: text("steam_id").notNull(),
    updatedAt: timestamp("updated_at")
      .defaultNow()
      .$onUpdate(() => new Date())
      .notNull(),
  },
  (t) => [uniqueIndex("steam_links_steam_id_uidx").on(t.steamId)],
);

export type Profile = typeof profiles.$inferSelect;
export type Friendship = typeof friendships.$inferSelect;
export type PlaytimeAggregate = typeof playtimeAggregates.$inferSelect;
