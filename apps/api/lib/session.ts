import { headers } from "next/headers";
import { auth } from "./auth";
import { ensureUserDefaults } from "./bootstrap";
import { touchLastSeen } from "./presence";

export type RequireSessionOptions = {
  /** Skip last-seen IP/geo writes (high-frequency heartbeats). */
  skipPresence?: boolean;
};

export async function requireSession(
  request?: Request,
  options: RequireSessionOptions = {},
) {
  const session = await auth.api.getSession({
    headers: await headers(),
  });
  if (!session) {
    return null;
  }
  await ensureUserDefaults(session.user.id, session.user.name, session.user.email);
  if (!options.skipPresence) {
    try {
      await touchLastSeen(session.user.id, request);
    } catch {
      // Presence is best-effort; never block authenticated routes.
    }
  }
  return session;
}
