import release from "@/release.json";
import { SiteShell } from "./site-shell";
import { SETUP_NAME } from "@/lib/release";

export function DownloadView() {
  return (
    <SiteShell page="download" kicker="Download" title="Install Playlog" version={release.version}>
      <p className="lead">Download Playlog for Windows.</p>
      <div className="actions">
        <a className="primary" href={`/downloads/${SETUP_NAME}`}>
          Download {SETUP_NAME}
        </a>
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
