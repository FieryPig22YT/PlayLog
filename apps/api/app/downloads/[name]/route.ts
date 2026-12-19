import { createReadStream } from "node:fs";
import { Readable } from "node:stream";
import { downloadFileInfo } from "@/lib/release";

const types: Record<string, string> = {
  "Playlog-Setup.exe": "application/vnd.microsoft.portable-executable",
  "Playlog-windows.zip": "application/zip",
};

export async function GET(
  _request: Request,
  context: { params: Promise<{ name: string }> },
) {
  const { name } = await context.params;
  const file = downloadFileInfo(name);
  if (!file) {
    return new Response("That Playlog download is not on this site.", {
      status: 404,
      headers: { "Content-Type": "text/plain; charset=utf-8" },
    });
  }
  const stream = Readable.toWeb(createReadStream(file.path)) as ReadableStream;
  return new Response(stream, {
    headers: {
      "Content-Type": types[name] ?? "application/octet-stream",
      "Content-Length": String(file.size),
      "Content-Disposition": `attachment; filename="${name}"`,
      "Cache-Control": "no-store",
    },
  });
}
