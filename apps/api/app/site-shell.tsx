import type { ReactNode } from "react";
import { siteNav, type SitePage } from "@/lib/site-nav";

export type { SitePage };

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
            {siteNav.map((link) => (
              <a
                key={link.id}
                href={link.href}
                className={link.id === page ? "active" : undefined}
              >
                <svg
                  viewBox="0 0 24 24"
                  aria-hidden="true"
                  dangerouslySetInnerHTML={{ __html: link.icon }}
                />
                <span>{link.label}</span>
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
