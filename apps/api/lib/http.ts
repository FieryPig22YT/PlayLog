import { NextResponse } from "next/server";

const defaultOrigin = "*";

export function corsHeaders(request?: Request): HeadersInit {
  const origin =
    request?.headers.get("origin") ||
    process.env.CORS_ORIGIN ||
    defaultOrigin;
  return {
    "Access-Control-Allow-Origin": origin,
    "Access-Control-Allow-Credentials": "true",
    "Access-Control-Allow-Methods": "GET,POST,PATCH,PUT,DELETE,OPTIONS",
    "Access-Control-Allow-Headers":
      "Authorization, Content-Type, X-Requested-With",
  };
}

export function json(
  data: unknown,
  init: ResponseInit = {},
  request?: Request,
) {
  const headers = new Headers(init.headers);
  const cors = corsHeaders(request);
  for (const [key, value] of Object.entries(cors)) {
    headers.set(key, value as string);
  }
  headers.set("Content-Type", "application/json");
  return NextResponse.json(data, { ...init, headers });
}

/** Short private CDN/browser hint for authenticated Online GETs. */
export function privateCacheHeaders(seconds = 15): HeadersInit {
  return {
    "Cache-Control": `private, max-age=${seconds}, stale-while-revalidate=${Math.max(seconds * 3, 45)}`,
  };
}

export function error(
  message: string,
  status = 400,
  request?: Request,
  extra?: Record<string, unknown>,
) {
  return json({ error: message, ...extra }, { status }, request);
}

export function options(request: Request) {
  return new NextResponse(null, { status: 204, headers: corsHeaders(request) });
}

export function newId(prefix = "") {
  return `${prefix}${crypto.randomUUID().replace(/-/g, "").slice(0, 16)}`;
}

export function slugifyUsername(input: string) {
  return input
    .toLowerCase()
    .replace(/[^a-z0-9_]+/g, "_")
    .replace(/^_+|_+$/g, "")
    .slice(0, 24);
}
