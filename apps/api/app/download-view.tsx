import release from "@/release.json";
import { SiteShell } from "./site-shell";
import { SETUP_NAME, UPDATE_ZIP_NAME } from "@/lib/release";

export function DownloadView() {
  return (
    <SiteShell page="download" kicker="Download" title="Install Playlog">
      <p className="lead">
        Download Playlog-Setup.exe to install Playlog on Windows. The installer
        puts Playlog in %LOCALAPPDATA%\Playlog and can add a Start menu shortcut.
        This page offers version {release.version}.
      </p>
      <div className="actions">
        <a className="primary" href={`/downloads/${SETUP_NAME}`}>
          Download {SETUP_NAME}
        </a>
        <a className="ghost" href={`/downloads/${UPDATE_ZIP_NAME}`}>
          Download {UPDATE_ZIP_NAME}
        </a>
      </div>
      <div className="grid">
        <article className="card">
          <strong>Main download</strong>
          <p>
            Playlog-Setup.exe is the installer. Run it to install Playlog. The
            repository source zip is not the installer.
          </p>
        </article>
        <article className="card">
          <strong>Updates</strong>
          <p>
            Playlog-windows.zip is the package in-app updates apply. Use it when
            Playlog is already installed.
          </p>
        </article>
      </div>
      <h2 style={{ marginTop: 28 }}>Latest changes</h2>
      <p className="lead">{release.version}</p>
      <ul className="notes">
        {release.notes.map((note) => (
          <li key={note}>{note}</li>
        ))}
      </ul>
    </SiteShell>
  );
}
