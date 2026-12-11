import { headers } from "next/headers";
import { auth } from "./auth";
import { ensureUserDefaults } from "./bootstrap";
import { touchLastSeen } from "./presence";

export async function requireSession(request?: Request) {
  const session = await auth.api.getSession({
    headers: await headers(),
  });
  if (!session) {
    return null;
  }
  await ensureUserDefaults(session.user.id, session.user.name, session.user.email);
  try {
    await touchLastSeen(session.user.id, request);
  } catch {
    // Presence is best-effort; never block authenticated routes.
  }
  return session;
}
