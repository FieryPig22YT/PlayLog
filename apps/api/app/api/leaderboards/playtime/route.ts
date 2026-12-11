import { error, json, options } from "@/lib/http";
import { loadLeaderboard } from "@/lib/leaderboards";
import { requireSession } from "@/lib/session";

export async function GET(request: Request) {
  const session = await requireSession(request);
  if (!session) return error("Unauthorized", 401, request);

  const url = new URL(request.url);
  const result = await loadLeaderboard(session.user.id, {
    kind: url.searchParams.get("kind") || "hours",
    scope: url.searchParams.get("scope"),
    limit: Number(url.searchParams.get("limit") || 50),
  });

  const timeKinds = new Set(["hours", "top_game", "today", "week"]);

  return json(
    {
      scope: result.scope,
      kind: result.kind,
      leaderboard: result.leaderboard.map((row) => ({
        rank: row.rank,
        userId: row.userId,
        username: row.username,
        displayName: row.displayName,
        avatarUrl: row.avatarUrl,
        totalSeconds: timeKinds.has(result.kind)
          ? (row.totalSeconds ?? row.value)
          : row.totalSeconds,
        gameCount: row.gameCount,
        value: row.value,
        label: row.label,
        detail: row.detail,
        gameName: row.gameName,
        gameKey: row.gameKey,
        isSelf: row.isSelf,
      })),
    },
    {},
    request,
  );
}

export async function OPTIONS(request: Request) {
  return options(request);
}
