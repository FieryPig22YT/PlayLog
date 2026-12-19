import { readReleaseManifest } from "@/lib/release";

export async function GET() {
  return Response.json(readReleaseManifest(), {
    headers: { "Cache-Control": "no-store" },
  });
}
