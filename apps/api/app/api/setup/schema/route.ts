import { migrate } from "drizzle-orm/neon-http/migrator";
import { db } from "@/lib/db";
import { error, json, options } from "@/lib/http";

function readToken(request: Request) {
  const header = request.headers.get("authorization") || "";
  if (header.toLowerCase().startsWith("bearer ")) {
    return header.slice(7).trim();
  }
  return (request.headers.get("x-setup-token") || "").trim();
}

function authorized(request: Request) {
  const expected = (process.env.BETTER_AUTH_SECRET || "").trim();
  const token = readToken(request);
  return expected.length > 0 && token.length > 0 && token === expected;
}

export async function POST(request: Request) {
  if (!authorized(request)) {
    return error("Unauthorized", 401, request);
  }
  if (!process.env.DATABASE_URL) {
    return error("DATABASE_URL missing", 500, request);
  }

  try {
    await migrate(db, { migrationsFolder: "./drizzle" });
    return json({ ok: true, migrated: true }, {}, request);
  } catch (err) {
    return error(
      err instanceof Error ? err.message : "migration failed",
      500,
      request,
    );
  }
}

export async function OPTIONS(request: Request) {
  return options(request);
}
