import { error, json, options } from "@/lib/http";
import { LEADERBOARD_KINDS, loadLeaderboardBundle } from "@/lib/leaderboards";
import { requireSession } from "@/lib/session";

export async function GET(request: Request) {
  const session = await requireSession(request);
  if (!session) return error("Unauthorized", 401, request);

  const url = new URL(request.url);
  const rawKinds = (url.searchParams.get("kinds") || "").trim();
  const kinds = rawKinds
    ? rawKinds.split(",").map((part) => part.trim()).filter(Boolean)
    : [...LEADERBOARD_KINDS];

  const result = await loadLeaderboardBundle(session.user.id, {
    scope: url.searchParams.get("scope"),
    limit: Number(url.searchParams.get("limit") || 50),
    kinds,
  });

  return json(result, {}, request);
}

export async function OPTIONS(request: Request) {
  return options(request);
}
