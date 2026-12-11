CREATE INDEX IF NOT EXISTS "playtime_user_total_idx" ON "playtime_aggregates" USING btree ("user_id","total_seconds");--> statement-breakpoint
CREATE INDEX IF NOT EXISTS "friendships_status_requester_idx" ON "friendships" USING btree ("status","requester_id");--> statement-breakpoint
CREATE INDEX IF NOT EXISTS "friendships_status_addressee_idx" ON "friendships" USING btree ("status","addressee_id");--> statement-breakpoint
CREATE INDEX IF NOT EXISTS "activity_user_created_idx" ON "activity_events" USING btree ("user_id","created_at");
