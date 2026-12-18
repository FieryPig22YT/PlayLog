import { readFileSync } from "node:fs";
import { join } from "node:path";

const pages = {
  privacy: "privacy.md",
  terms: "terms.md",
  licenses: "licenses.md",
  data: "data.md",
  deletion: "deletion.md",
  gaps: "remaining-gaps.md",
} as const;

export type LegalPage = keyof typeof pages;

function legalDir() {
  const candidates = [
    join(process.cwd(), "legal"),
    join(process.cwd(), "..", "..", "legal"),
    join(process.cwd(), "..", "legal"),
  ];
  return candidates;
}

export function readLegalMarkdown(page: LegalPage) {
  const file = pages[page];
  for (const dir of legalDir()) {
    try {
      return readFileSync(join(dir, file), "utf8");
    } catch {
      // Try the next known location. The API may run from apps/api or the repo root.
    }
  }
  return `# Missing notice\n\nThis legal page is not installed.`;
}

function escapeHtml(value: string) {
  return value
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;");
}

export function legalMarkdownToHtml(markdown: string) {
  const lines = markdown.replace(/\r\n/g, "\n").split("\n");
  const html: string[] = [];
  let list = false;
  const closeList = () => {
    if (list) {
      html.push("</ul>");
      list = false;
    }
  };
  for (const raw of lines) {
    const line = raw.trimEnd();
    if (!line.trim()) {
      closeList();
      continue;
    }
    if (line.startsWith("# ")) {
      closeList();
      html.push(`<h1>${escapeHtml(line.slice(2))}</h1>`);
      continue;
    }
    if (line.startsWith("## ")) {
      closeList();
      html.push(`<h2>${escapeHtml(line.slice(3))}</h2>`);
      continue;
    }
    if (line.startsWith("- ")) {
      if (!list) {
        html.push("<ul>");
        list = true;
      }
      html.push(`<li>${escapeHtml(line.slice(2))}</li>`);
      continue;
    }
    closeList();
    html.push(`<p>${escapeHtml(line)}</p>`);
  }
  closeList();
  return html.join("\n");
}

export function legalPageHtml(page: LegalPage) {
  const body = legalMarkdownToHtml(readLegalMarkdown(page));
  return `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width, initial-scale=1" />
<title>Playlog</title>
<style>
  body { margin: 0; background: #0b0f14; color: #e8eef5; font: 16px/1.5 system-ui, sans-serif; }
  main { max-width: 760px; margin: 0 auto; padding: 32px 20px 64px; }
  a { color: #8fd3ff; }
  h1, h2 { line-height: 1.2; }
  nav { display: flex; flex-wrap: wrap; gap: 12px; margin-bottom: 24px; }
</style>
</head>
<body>
<main>
<nav>
  <a href="/privacy">Privacy</a>
  <a href="/terms">Terms</a>
  <a href="/licenses">Licenses</a>
  <a href="/data">Data handling</a>
  <a href="/account-deletion">Account deletion</a>
</nav>
${body}
</main>
</body>
</html>`;
}
