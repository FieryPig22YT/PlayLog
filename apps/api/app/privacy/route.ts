import { legalPageHtml } from "@/lib/legal";

export async function GET() {
  return new Response(legalPageHtml("privacy"), {
    headers: { "Content-Type": "text/html; charset=utf-8" },
  });
}
