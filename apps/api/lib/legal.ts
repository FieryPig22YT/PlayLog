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
      html.push(`<h1>${inlineHtml(line.slice(2))}</h1>`);
      continue;
    }
    if (line.startsWith("## ")) {
      closeList();
      html.push(`<h2>${inlineHtml(line.slice(3))}</h2>`);
      continue;
    }
    if (line.startsWith("- ")) {
      if (!list) {
        html.push("<ul>");
        list = true;
      }
      html.push(`<li>${inlineHtml(line.slice(2))}</li>`);
      continue;
    }
    closeList();
    html.push(`<p>${inlineHtml(line)}</p>`);
  }
  closeList();
  return html.join("\n");
}

function inlineHtml(value: string) {
  return escapeHtml(value).replace(/`([^`]+)`/g, "<code>$1</code>");
}

function legalTitle(markdown: string) {
  const first = markdown.replace(/\r\n/g, "\n").split("\n").find((line) => line.startsWith("# "));
  return first ? first.slice(2).trim() : "Playlog notices";
}

const legalNav: { href: string; label: string; page?: LegalPage }[] = [
  { href: "/", label: "Download" },
  { href: "/privacy", label: "Privacy", page: "privacy" },
  { href: "/terms", label: "Terms", page: "terms" },
  { href: "/licenses", label: "Licenses", page: "licenses" },
  { href: "/data", label: "Data handling", page: "data" },
  { href: "/account-deletion", label: "Account deletion", page: "deletion" },
];

export function legalPageHtml(page: LegalPage) {
  const markdown = readLegalMarkdown(page);
  const title = legalTitle(markdown);
  const withoutTitle = markdown.replace(/^#[^\n]*\n?/, "");
  const body = legalMarkdownToHtml(withoutTitle);
  const nav = legalNav
    .map((item) => {
      const active = item.page === page ? ` class="active"` : "";
      return `<a href="${item.href}"${active}>${item.label}</a>`;
    })
    .join("\n");
  return `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width, initial-scale=1" />
<meta name="color-scheme" content="dark" />
<title>${escapeHtml(title)} · Playlog</title>
<link rel="icon" href="/favicon.svg" />
<link rel="preconnect" href="https://fonts.googleapis.com" />
<link rel="preconnect" href="https://fonts.gstatic.com" crossorigin />
<link href="https://fonts.googleapis.com/css2?family=Outfit:wght@360;480;560;650;700&display=swap" rel="stylesheet" />
<link rel="stylesheet" href="/site.css" />
</head>
<body>
<div class="ambient" aria-hidden="true">
  <span class="blob blob-a"></span>
  <span class="blob blob-b"></span>
  <span class="blob blob-c"></span>
</div>
<div id="shell">
  <aside class="nav">
    <a class="brand" href="/">
      <span class="mark"><img src="/favicon.svg" alt="" /></span>
      <div>
        <strong>Playlog</strong>
        <em>Local library</em>
      </div>
    </a>
    <nav class="nav-links" aria-label="Site">
${nav}
    </nav>
    <div class="nav-foot">
      <p>Windows desktop app. Tracking stays on this PC.</p>
    </div>
  </aside>
  <section class="workspace">
    <header class="top">
      <p class="kicker">Legal</p>
      <h1>${escapeHtml(title)}</h1>
    </header>
    <div class="view legal">
${body}
    </div>
  </section>
</div>
</body>
</html>`;
}
