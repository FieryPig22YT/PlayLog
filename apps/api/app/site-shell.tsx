import type { ReactNode } from "react";

const links = [
  { href: "/", label: "Download", id: "download" },
  { href: "/privacy", label: "Privacy", id: "privacy" },
  { href: "/terms", label: "Terms", id: "terms" },
  { href: "/licenses", label: "Licenses", id: "licenses" },
  { href: "/data", label: "Data handling", id: "data" },
  { href: "/account-deletion", label: "Account deletion", id: "deletion" },
] as const;

export type SitePage = (typeof links)[number]["id"];

export function SiteShell({
  page,
  kicker,
  title,
  version,
  children,
}: {
  page: SitePage;
  kicker: string;
  title: string;
  version?: string;
  children: ReactNode;
}) {
  return (
    <>
      <div className="ambient" aria-hidden="true">
        <span className="blob blob-a" />
        <span className="blob blob-b" />
        <span className="blob blob-c" />
      </div>
      <div id="shell">
        <aside className="nav">
          <a className="brand" href="/">
            <span className="mark">
              <img src="/favicon.svg" alt="" />
            </span>
            <div>
              <strong>Playlog</strong>
              <em>Local library</em>
            </div>
          </a>
          <nav className="nav-links" aria-label="Site">
            {links.map((link) => (
              <a
                key={link.id}
                href={link.href}
                className={link.id === page ? "active" : undefined}
              >
                {link.label}
              </a>
            ))}
          </nav>
          <div className="nav-foot">
            <p>Windows desktop app. Tracking stays on this PC.</p>
          </div>
        </aside>
        <section className="workspace">
          <header className="top">
            <p className="kicker">{kicker}</p>
            <div className="title-row">
              <h1>{title}</h1>
              {version ? <span className="heading-version">{version}</span> : null}
            </div>
          </header>
          <div className="view">{children}</div>
        </section>
      </div>
    </>
  );
}
