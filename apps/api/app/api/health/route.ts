import { sql } from "drizzle-orm";
import { db } from "@/lib/db";
import { json, options } from "@/lib/http";

export async function GET(request: Request) {
  const url = new URL(request.url);
  const checkDb = url.searchParams.get("db") === "1";

  let database: { connected: boolean; error?: string } | undefined;
  if (checkDb) {
    try {
      await db.execute(sql`select 1`);
      database = { connected: true };
    } catch (err) {
      database = {
        connected: false,
        error: err instanceof Error ? err.message : "db check failed",
      };
    }
  }

  return json(
    {
      ok: true,
      service: "playlog-online",
      version: "0.1.0",
      time: new Date().toISOString(),
      ...(database ? { database } : {}),
    },
    {},
    request,
  );
}

export async function OPTIONS(request: Request) {
  return options(request);
}
