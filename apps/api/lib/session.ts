import { headers } from "next/headers";
import { auth } from "./auth";
import { ensureUserDefaults } from "./bootstrap";

export async function requireSession() {
  const session = await auth.api.getSession({
    headers: await headers(),
  });
  if (!session) {
    return null;
  }
  await ensureUserDefaults(session.user.id, session.user.name, session.user.email);
  return session;
}
