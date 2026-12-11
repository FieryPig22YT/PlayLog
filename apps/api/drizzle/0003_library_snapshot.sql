ALTER TABLE "sync_state" ADD COLUMN "library_snapshot" jsonb;--> statement-breakpoint
ALTER TABLE "sync_state" ADD COLUMN "content_hash" text;--> statement-breakpoint
ALTER TABLE "sync_state" ADD COLUMN "game_count" integer DEFAULT 0 NOT NULL;--> statement-breakpoint
ALTER TABLE "sync_state" ADD COLUMN "session_count" integer DEFAULT 0 NOT NULL;--> statement-breakpoint
ALTER TABLE "sync_state" ADD COLUMN "schema_version" integer DEFAULT 1 NOT NULL;
