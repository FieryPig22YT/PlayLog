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
          <a href="/privacy">Privacy</a>
        </li>
        <li>
          <a href="/terms">Terms</a>
        </li>
        <li>
          <a href="/licenses">Licenses</a>
        </li>
        <li>
          <a href="/data">Data handling</a>
        </li>
        <li>
          <a href="/account-deletion">Account deletion</a>
        </li>
      </ul>
    </main>
  );
}
