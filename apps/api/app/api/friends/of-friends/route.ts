import { ofFriendsSuggestions } from "@/lib/friends";
import { error, json, options } from "@/lib/http";
import { requireSession } from "@/lib/session";

export async function GET(request: Request) {
  const session = await requireSession(request);
  if (!session) return error("Unauthorized", 401, request);

  const ofFriends = await ofFriendsSuggestions(session.user.id, 50);
  return json({ ofFriends }, {}, request);
}

export async function OPTIONS(request: Request) {
  return options(request);
}
