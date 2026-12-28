import { z } from "zod";
import { clearLive, getLiveForUser, upsertLive } from "@/lib/live";
import { error, json, options } from "@/lib/http";
import { touchLastSeenAt } from "@/lib/presence";
import { requireSession } from "@/lib/session";

const liveSchema = z.object({
  gameKey: z.string().min(1).max(128),
  gameName: z.string().min(1).max(200),
  steamAppId: z.string().max(32).nullable().optional(),
  coverUrl: z
    .string()
    .max(512)
    .nullable()
    .optional()
    .refine(
      (value) =>
        value == null ||
        value === "" ||
        /^https?:\/\//i.test(value),
      "coverUrl must be an http(s) URL",
    ),
  startedAt: z.string().datetime(),
  sessionSeconds: z.number().int().min(0).max(60 * 60 * 24 * 7).optional(),
  status: z.enum(["idle", "playing"]).optional(),
  detail: z.string().max(200).nullable().optional(),
  // An unreadable version is ignored so it never costs a heartbeat.
  appVersion: z
    .string()
    .max(24)
    .regex(/^\d+(\.\d+)+$/)
    .optional()
    .catch(undefined),
});

function sanitizeCover(url?: string | null) {
  if (!url) return null;
  const trimmed = url.trim();
  if (!trimmed || trimmed.indexOf("data:") === 0) return null;
  if (!/^https?:\/\//i.test(trimmed)) return null;
  return trimmed.slice(0, 512);
}

export async function GET(request: Request) {
  const session = await requireSession(request, { skipPresence: true });
  if (!session) return error("Unauthorized", 401, request);
  const live = await getLiveForUser(session.user.id);
  return json({ live }, {}, request);
}

export async function PUT(request: Request) {
  // Heartbeats are frequent — skip last-seen IP/geo writes on this path.
  const session = await requireSession(request, { skipPresence: true });
  if (!session) return error("Unauthorized", 401, request);

  let body: unknown;
  try {
    body = await request.json();
  } catch {
    return error("Invalid JSON", 400, request);
  }

  const parsed = liveSchema.safeParse(body);
  if (!parsed.success) {
    return error(parsed.error.issues[0]?.message || "Invalid body", 400, request);
  }

  const startedAt = new Date(parsed.data.startedAt);
  if (Number.isNaN(startedAt.getTime())) {
    return error("Invalid startedAt", 400, request);
  }

  const live = await upsertLive(session.user.id, {
    gameKey: parsed.data.gameKey,
    gameName: parsed.data.gameName,
    steamAppId: parsed.data.steamAppId ?? null,
    coverUrl: sanitizeCover(parsed.data.coverUrl),
    startedAt,
    sessionSeconds: parsed.data.sessionSeconds ?? 0,
    status: parsed.data.status,
    detail: parsed.data.detail ?? null,
  });

  try {
    await touchLastSeenAt(session.user.id, parsed.data.appVersion);
  } catch {
    // Last-seen time is best-effort; never block a heartbeat.
  }

  return json({ live }, {}, request);
}

export async function DELETE(request: Request) {
  const session = await requireSession(request, { skipPresence: true });
  if (!session) return error("Unauthorized", 401, request);
  await clearLive(session.user.id);
  try {
    await touchLastSeenAt(session.user.id);
  } catch {
    // Last-seen time is best-effort; never block going offline.
  }
  return json({ live: null }, {}, request);
}

export async function OPTIONS(request: Request) {
  return options(request);
}
