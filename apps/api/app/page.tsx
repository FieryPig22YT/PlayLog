export default function Home() {
  return (
    <main style={{ fontFamily: "system-ui", padding: "2rem", maxWidth: 720 }}>
      <h1>PlayLog Online API</h1>
      <p>
        Backend for accounts, playtime sync, friends, and leaderboards. The Windows
        desktop app keeps tracking locally; this service is the optional online layer.
      </p>
      <ul>
        <li>
          Health: <code>/api/health</code>
        </li>
        <li>
          Auth: <code>/api/auth/*</code> (Better Auth)
        </li>
        <li>
          Docs live in the Project store: <code>docs/playlog-online-backend.md</code>
        </li>
      </ul>
    </main>
  );
}
