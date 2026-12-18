ALTER TABLE "profiles" ADD COLUMN IF NOT EXISTS "discord_url" text;--> statement-breakpoint
ALTER TABLE "profiles" ADD COLUMN IF NOT EXISTS "steam_url" text;--> statement-breakpoint
ALTER TABLE "privacy_settings" ADD COLUMN IF NOT EXISTS "show_links" boolean DEFAULT true NOT NULL;--> statement-breakpoint
ALTER TABLE "live_activity" ADD COLUMN IF NOT EXISTS "status" text DEFAULT 'playing' NOT NULL;--> statement-breakpoint
ALTER TABLE "live_activity" ADD COLUMN IF NOT EXISTS "detail" text;
