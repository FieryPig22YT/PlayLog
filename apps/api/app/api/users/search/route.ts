import { searchUsersByName } from "@/lib/friends";
import { error, json, options } from "@/lib/http";
import { requireSession } from "@/lib/session";

export async function GET(request: Request) {
  const session = await requireSession(request);
  if (!session) return error("Unauthorized", 401, request);

  const url = new URL(request.url);
  const query = (url.searchParams.get("q") || "").trim();
  const users = await searchUsersByName(session.user.id, query);
  return json({ users, query }, {}, request);
}

export async function OPTIONS(request: Request) {
  return options(request);
}
