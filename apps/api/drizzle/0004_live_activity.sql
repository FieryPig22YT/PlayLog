CREATE TABLE IF NOT EXISTS "live_activity" (
	"user_id" text PRIMARY KEY NOT NULL,
	"game_key" text NOT NULL,
	"game_name" text NOT NULL,
	"steam_app_id" text,
	"cover_url" text,
	"started_at" timestamp NOT NULL,
	"session_seconds" integer DEFAULT 0 NOT NULL,
	"updated_at" timestamp DEFAULT now() NOT NULL
);
--> statement-breakpoint
DO $$ BEGIN
 ALTER TABLE "live_activity" ADD CONSTRAINT "live_activity_user_id_user_id_fk" FOREIGN KEY ("user_id") REFERENCES "public"."user"("id") ON DELETE cascade ON UPDATE no action;
EXCEPTION
 WHEN duplicate_object THEN null;
END $$;
--> statement-breakpoint
CREATE INDEX IF NOT EXISTS "live_activity_updated_at_idx" ON "live_activity" USING btree ("updated_at");
