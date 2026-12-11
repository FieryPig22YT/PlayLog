import { auth } from "@/lib/auth";
import { toNextJsHandler } from "better-auth/next-js";
import { corsHeaders, options } from "@/lib/http";

const handler = toNextJsHandler(auth);

async function withCors(
  method: "GET" | "POST",
  request: Request,
) {
  const response = await handler[method](request);
  const headers = corsHeaders(request);
  for (const [key, value] of Object.entries(headers)) {
    response.headers.set(key, value as string);
  }
  return response;
}

export async function GET(request: Request) {
  return withCors("GET", request);
}

export async function POST(request: Request) {
  return withCors("POST", request);
}

export async function OPTIONS(request: Request) {
  return options(request);
}
