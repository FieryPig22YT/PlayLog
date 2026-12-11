ALTER TABLE "profiles" ADD COLUMN "last_seen_ip" text;--> statement-breakpoint
ALTER TABLE "profiles" ADD COLUMN "last_seen_city" text;--> statement-breakpoint
ALTER TABLE "profiles" ADD COLUMN "last_seen_country" text;--> statement-breakpoint
ALTER TABLE "profiles" ADD COLUMN "last_seen_at" timestamp;
