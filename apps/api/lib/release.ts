import { existsSync, statSync } from "node:fs";
import { join } from "node:path";
import release from "@/release.json";

export const SETUP_NAME = "Playlog-Setup.exe";
export const UPDATE_ZIP_NAME = "Playlog-windows.zip";

export type ReleaseManifest = {
  version: string;
  notes: string[];
};

export function readReleaseManifest(): ReleaseManifest {
  return {
    version: String(release.version ?? "").trim(),
    notes: Array.isArray(release.notes)
      ? release.notes.map((note) => String(note).trim()).filter(Boolean)
      : [],
  };
}

export function downloadFilePath(name: string) {
  const candidates =
    name === SETUP_NAME
      ? [
          join(process.cwd(), "downloads", SETUP_NAME),
          join(process.cwd(), "public", "downloads", SETUP_NAME),
        ]
      : name === UPDATE_ZIP_NAME
        ? [
            join(process.cwd(), "downloads", UPDATE_ZIP_NAME),
            join(process.cwd(), "public", "downloads", UPDATE_ZIP_NAME),
          ]
        : [];
  for (const path of candidates) {
    if (existsSync(/*turbopackIgnore: true*/ path)) return path;
  }
  return null;
}

export function downloadFileInfo(name: string) {
  const path = downloadFilePath(name);
  if (!path) return null;
  const stat = statSync(/*turbopackIgnore: true*/ path);
  if (!stat.isFile() || stat.size < 1) return null;
  return { path, size: stat.size };
}
