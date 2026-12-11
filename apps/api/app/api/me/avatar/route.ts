import { eq } from "drizzle-orm";
import { db } from "@/lib/db";
import { error, json, options } from "@/lib/http";
import { ownerProfileFields } from "@/lib/presence";
import { profiles } from "@/lib/schema";
import { requireSession } from "@/lib/session";

const MAX_BYTES = 512 * 1024;
const ALLOWED = new Set(["image/jpeg", "image/png", "image/webp", "image/gif"]);

async function readImage(request: Request) {
  const contentType = (request.headers.get("content-type") || "").toLowerCase();
  if (contentType.includes("multipart/form-data")) {
    const form = await request.formData();
    const file = form.get("file") ?? form.get("avatar");
    if (!(file instanceof File)) {
      return { error: "Expected file field" as const };
    }
    return {
      bytes: Buffer.from(await file.arrayBuffer()),
      type: file.type || "application/octet-stream",
      name: file.name || "avatar",
    };
  }

  const body = await request.json().catch(() => null);
  if (!body || typeof body.dataUrl !== "string") {
    return { error: "Expected multipart file or JSON { dataUrl }" as const };
  }
  const match = /^data:(image\/[a-z0-9.+-]+);base64,(.+)$/i.exec(body.dataUrl);
  if (!match?.[1] || !match[2]) return { error: "Invalid dataUrl" as const };
  return {
    bytes: Buffer.from(match[2], "base64"),
    type: match[1].toLowerCase(),
    name: "avatar",
  };
}

export async function POST(request: Request) {
  const session = await requireSession(request);
  if (!session) return error("Unauthorized", 401, request);

  const image = await readImage(request);
  if ("error" in image) {
    return error(image.error || "Invalid avatar", 400, request);
  }
  if (!ALLOWED.has(image.type)) {
    return error("Only JPEG, PNG, WebP, or GIF avatars are allowed", 400, request);
  }
  if (image.bytes.length === 0 || image.bytes.length > MAX_BYTES) {
    return error("Avatar must be under 512KB", 400, request);
  }

  let avatarUrl: string;
  if (process.env.BLOB_READ_WRITE_TOKEN) {
    const { put } = await import("@vercel/blob");
    const ext = image.type.split("/")[1] || "bin";
    const blob = await put(
      `avatars/${session.user.id}/${Date.now()}.${ext}`,
      image.bytes,
      {
        access: "public",
        contentType: image.type,
        token: process.env.BLOB_READ_WRITE_TOKEN,
        addRandomSuffix: true,
      },
    );
    avatarUrl = blob.url;
  } else {
    avatarUrl = `data:${image.type};base64,${image.bytes.toString("base64")}`;
    if (avatarUrl.length > 400_000) {
      return error("Avatar too large for inline storage; configure Vercel Blob", 413, request);
    }
  }

  await db
    .update(profiles)
    .set({ avatarUrl })
    .where(eq(profiles.userId, session.user.id));

  const profile = await db.query.profiles.findFirst({
    where: eq(profiles.userId, session.user.id),
  });
  return json(
    {
      profile: profile ? ownerProfileFields(profile) : null,
      storage: process.env.BLOB_READ_WRITE_TOKEN ? "blob" : "inline",
    },
    {},
    request,
  );
}

export async function DELETE(request: Request) {
  const session = await requireSession(request);
  if (!session) return error("Unauthorized", 401, request);

  await db
    .update(profiles)
    .set({ avatarUrl: null })
    .where(eq(profiles.userId, session.user.id));

  const profile = await db.query.profiles.findFirst({
    where: eq(profiles.userId, session.user.id),
  });
  return json(
    { profile: profile ? ownerProfileFields(profile) : null },
    {},
    request,
  );
}

export async function OPTIONS(request: Request) {
  return options(request);
}
