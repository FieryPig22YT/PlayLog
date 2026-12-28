import release from "@/release.json";
import { SiteShell } from "./site-shell";
import { SETUP_NAME } from "@/lib/release";

export function DownloadView() {
  return (
    <SiteShell page="download" kicker="Download" title="Install Playlog" version={release.version}>
      <p className="lead">
        Download Playlog-Setup.exe to install Playlog on Windows. The installer
        puts Playlog in %LOCALAPPDATA%\Playlog and can add a Start menu shortcut.
        This page offers version {release.version}.
      </p>
      <div className="actions">
        <a className="primary" href={`/downloads/${SETUP_NAME}`}>
          Download {SETUP_NAME}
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
            Playlog checks for updates and installs them from inside the app. If
            an update does not finish, download Playlog-Setup.exe and run it
            again. Your library stays on this PC.
          </p>
        </article>
      </div>
      <h2 style={{ marginTop: 28 }}>Latest changes</h2>
      <ul className="notes">
        {release.notes.map((note) => (
          <li key={note}>{note}</li>
        ))}
      </ul>
    </SiteShell>
  );
}
