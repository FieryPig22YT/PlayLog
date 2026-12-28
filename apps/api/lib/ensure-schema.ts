import { sql } from "drizzle-orm";
import { db } from "./db";

let ready: Promise<void> | null = null;

const statements = [
  `ALTER TABLE "profiles" ADD COLUMN IF NOT EXISTS "discord_url" text`,
  `ALTER TABLE "profiles" ADD COLUMN IF NOT EXISTS "steam_url" text`,
  `ALTER TABLE "profiles" ADD COLUMN IF NOT EXISTS "app_version" text`,
  `ALTER TABLE "privacy_settings" ADD COLUMN IF NOT EXISTS "show_links" boolean DEFAULT true NOT NULL`,
  `ALTER TABLE "live_activity" ADD COLUMN IF NOT EXISTS "status" text DEFAULT 'playing' NOT NULL`,
  `ALTER TABLE "live_activity" ADD COLUMN IF NOT EXISTS "detail" text`,
  `CREATE TABLE IF NOT EXISTS "steam_links" (
    "user_id" text PRIMARY KEY NOT NULL,
    "steam_id" text NOT NULL,
    "updated_at" timestamp DEFAULT now() NOT NULL
  )`,
  `CREATE UNIQUE INDEX IF NOT EXISTS "steam_links_steam_id_uidx" ON "steam_links" USING btree ("steam_id")`,
];

/** Production has served code that expects columns a missed migration never added. */
export function ensureOnlineSchema() {
  if (!ready) {
    ready = (async () => {
      for (const statement of statements) {
        await db.execute(sql.raw(statement));
      }
    })().catch((err) => {
      ready = null;
      throw err;
    });
  }
  return ready;
}
