// Online cloud API (Vercel) — friends, ranks, library sync, live presence.
// Local tracking / library / process access stays on loopback 127.0.0.1:48123 via relative `/api/*`.
// Do not route desktop tracking through ONLINE_API; do not remove the loopback server.
const ONLINE_API = "https://playlog-online.vercel.app";
const ONLINE_TOKEN_KEY = "playlog-online-token";
const ONLINE_AUTOSIGNIN_KEY = "playlog-online-autosignin";
let snapshotEtag = "";

const ui = {
  view: "library",
  query: "",
  status: "all",
  platform: "all",
  sort: "recent",
  onlineFriendStatus: "all",
  onlineFriendCompare: "hours",
  layout: "grid",
  onlyFav: false,
  onlyOff: false,
  showHidden: false,
  snap: null,
  builtView: "",
  builtKey: "",
  drawerToken: "",
  confirmId: "",
  picked: new Set(),
  scanGames: [],
  scanCounts: null,
  processes: [],
  scanning: false,
  board: "records",
  onlineTab: "account",
  onlineScope: "global",
  onlineBoard: "hours",
  onlineBusy: false,
  libraryBusy: false,
  missingGamesBusy: false,
  coverSearchBusy: false,
  onlineError: "",
  onlineAuthMode: "sign-in",
  online: {
    token: "",
    autoSignIn: true,
    user: null,
    profile: null,
    privacy: null,
    preferences: null,
    friends: [],
    pending: [],
    ofFriends: [],
    steamKnown: [],
    friendSearchQuery: "",
    friendSearchResults: [],
    friendSearchStatus: "",
    friendsLoaded: false,
    friendsDetailed: false,
    accountEdited: false,
    leaderboard: [],
    leaderboards: {},
    feed: [],
    live: [],
    lookedUp: null,
    sync: null,
    lastSyncAt: "",
    loadedAt: 0,
    tabLoadedAt: Object.create(null),
    liveSyncedKey: "",
    liveSyncAt: 0,
    idleStartedAt: "",
    libraryCloudFp: "",
    librarySyncedFp: "",
    libraryDirty: false,
    libraryAutosyncInFlight: false,
    libraryAutosyncPaused: false,
    libraryAutosyncConflict: false,
    libraryConflictToasted: false,
    libraryAutosyncStatus: "",
    libraryAutosyncError: "",
    libraryPushRevision: null,
    libraryRevisionReady: false,
    libraryRestorePending: false,
    libraryRestoreInFlight: false
  },
  langOpen: "",
  theme: "ink",
  themeHold: "",
  discordHold: null,
  privacyHold: null,
  queue: [],
  panes: Object.create(null),
  structFp: "",
  gameIndex: Object.create(null),
  bootStartedAt: 0,
  bootReady: false,
  bootDeferred: false,
  exiting: false,
  liveAnchorAt: 0
};

const coverWarm = new Map();
const COVER_WARM_LIMIT = 16;
const LIBRARY_OVERSCAN_ROWS = 3;
let libraryWindowQueued = 0;
const SNAP_CACHE_KEY = "playlog-snap-cache";
const ONLINE_STATE_KEY = "playlog-online-cache";
const ONLINE_CACHE_MS = 150000;
const ONLINE_TAB_CACHE_MS = 100000;
const ONLINE_STALE_MS = 35000;
const LIVE_SYNC_MS = 60000;
const ONLINE_FRIENDS_LIVE_MS = 45000;
const IDLE_LIVE_KEY = "playlog:idle";
const ONLINE_OF_FRIENDS_CACHE_MS = 5 * 60 * 1000;
/** Cheap boards only — never soft-prefetch snapshot-heavy today/week/achievements. */
const ONLINE_PREFETCH_KINDS = ["hours", "top_game", "library", "sessions"];
let onlineRefreshQueued = null;
let onlineFetchAbort = null;
let onlineFetchInFlight = false;
let onlineCacheTimer = 0;
let onlineOfFriendsAt = 0;
let onlineSteamKnownAt = 0;
let friendSearchTimer = 0;
let friendSearchSeq = 0;
let askDialogState = null;
const LIBRARY_AUTOSYNC_DEBOUNCE_MS = 18000;
const LIBRARY_AUTOSYNC_PERIOD_MS = 8 * 60 * 1000;
const LIBRARY_AUTOSYNC_RETRY_MS = 60000;

const ONLINE_BOARD_KINDS = [
  ["hours", "Most hours"],
  ["top_game", "Most played game"],
  ["today", "Most played today"],
  ["week", "Most played this week"],
  ["achievements", "Most achievements"],
  ["library", "Biggest library"],
  ["sessions", "Most sessions"]
];

let libraryAutosyncTimer = 0;
let libraryAutosyncPeriodTimer = 0;

const THEMES = [
  { id: "ink", name: "Flow" },
  { id: "chrome", name: "Chrome" },
  { id: "platinum", name: "Platinum" },
  { id: "midnight", name: "Midnight" },
  { id: "ember", name: "Ember" },
  { id: "harbor", name: "Harbor", need: "Log 10 hours", test: (stats) => stats.hours >= 10 },
  { id: "dusk", name: "Dusk", need: "Log 25 hours", test: (stats) => stats.hours >= 25 },
  { id: "paper", name: "Paper", need: "Log 50 hours", test: (stats) => stats.hours >= 50 },
  { id: "arcade", name: "Arcade", need: "Log 100 hours", test: (stats) => stats.hours >= 100 },
  { id: "crimson", name: "Crimson", need: "Log 250 hours", test: (stats) => stats.hours >= 250 },
  { id: "gold", name: "Gold", need: "Log 500 hours", test: (stats) => stats.hours >= 500 },
  { id: "void", name: "Void", need: "Log 1,000 hours", test: (stats) => stats.hours >= 1000 },
  { id: "mythic", name: "Mythic", need: "Log 2,000 hours", test: (stats) => stats.hours >= 2000 },
  { id: "glacier", name: "Glacier", need: "Reach a 7-day streak", test: (stats) => stats.streak >= 7 },
  { id: "sakura", name: "Sakura", need: "Finish a game", test: (stats) => stats.completed >= 1 },
  { id: "crown", name: "Crown", need: "Finish 5 games", test: (stats) => stats.completed >= 5 },
  { id: "aurora", name: "Aurora", need: "Hit this week's hour goal", test: (stats) => stats.weekGoal },
  { id: "forge", name: "Forge", need: "Play 3 different games this week", test: (stats) => stats.spread >= 3 },
  { id: "shift", name: "Shift", fade: true },
  { id: "tide", name: "Tide", fade: true }
];

const platformLabel = {
  steam: "Steam",
  epic: "Epic",
  gog: "GOG",
  riot: "Riot",
  xbox: "Xbox",
  ubisoft: "Ubisoft",
  ea: "EA",
  manual: "Manual"
};
const statusLabel = {
  playing: "Playing",
  backlog: "Backlog",
  completed: "Completed",
  dropped: "Dropped",
  wishlist: "Wishlist"
};

function t(src, vars) {
  if (window.PlaylogI18n && typeof PlaylogI18n.t === "function") return PlaylogI18n.t(src, vars);
  let text = String(src == null ? "" : src);
  if (!vars) return text;
  return text.replace(/\{([a-zA-Z0-9_]+)\}/g, (all, name) => (vars[name] == null ? all : String(vars[name])));
}
function currentLang() {
  return window.PlaylogI18n && PlaylogI18n.current ? PlaylogI18n.current() : "en";
}
function uiLocale() {
  if (!window.PlaylogI18n || !PlaylogI18n.saved || !PlaylogI18n.saved()) return [];
  return PlaylogI18n.locale();
}
function platformText(platform) {
  const label = platformLabel[platform] || platform || "";
  return label === "Manual" ? t("Manual") : label;
}
function languageChoices() {
  return (window.PlaylogI18n && PlaylogI18n.languages) || [{ id: "en", native: "English", flag: "gb" }];
}
function languageFlag(code) {
  if (window.PlaylogI18n && PlaylogI18n.flag) return PlaylogI18n.flag(code);
  return "";
}
function languageMenuHtml(kind) {
  const current = languageChoices().find((item) => item.id === currentLang()) || languageChoices()[0];
  const open = ui.langOpen === kind;
  const options = languageChoices().map((item) => `
    <button type="button" class="lang-option${item.id === current.id ? " on" : ""}" data-act="lang-set" data-lang="${esc(item.id)}" role="option" aria-selected="${item.id === current.id ? "true" : "false"}">
      ${languageFlag(item.flag)}<span>${esc(item.native)}</span>
    </button>`).join("");
  return `<div class="lang-menu${open ? " open" : ""}" data-lang-menu="${esc(kind)}">
    <button type="button" class="lang-current" data-act="lang-toggle" data-lang-kind="${esc(kind)}" aria-haspopup="listbox" aria-expanded="${open ? "true" : "false"}" aria-label="${esc(t("App language"))}">
      ${languageFlag(current.flag)}<span>${esc(current.native)}</span>
    </button>
    <div class="lang-list" role="listbox" ${open ? "" : "hidden"}>${options}</div>
  </div>`;
}
function applyShellLanguage() {
  document.querySelectorAll("[data-i18n]").forEach((el) => {
    el.textContent = t(el.getAttribute("data-i18n"));
  });
  document.querySelectorAll("[data-i18n-placeholder]").forEach((el) => {
    el.setAttribute("placeholder", t(el.getAttribute("data-i18n-placeholder")));
  });
  document.querySelectorAll("[data-i18n-aria]").forEach((el) => {
    const label = t(el.getAttribute("data-i18n-aria"));
    el.setAttribute("aria-label", label);
    if (el.hasAttribute("title")) el.setAttribute("title", label);
  });
  document.querySelectorAll("[data-i18n-title]").forEach((el) => {
    el.setAttribute("title", t(el.getAttribute("data-i18n-title")));
  });
  const nav = document.querySelector(".nav-links");
  if (nav) nav.setAttribute("aria-label", t("Primary"));
  const more = document.getElementById("nav-more");
  if (more) {
    const label = [t("Theme"), t("Discord presence"), t("App language")].join(", ");
    more.setAttribute("aria-label", label);
    more.title = label;
  }
  const themes = document.getElementById("themes");
  if (themes) themes.setAttribute("aria-label", t("Theme"));
  const boot = document.getElementById("boot");
  if (boot) boot.setAttribute("aria-label", t("Loading Playlog"));
  const busy = document.getElementById("busy-bar");
  if (busy) busy.setAttribute("aria-label", t("Loading"));
  paintLanguageMenus();
}
function paintLanguageMenus() {
  const side = document.getElementById("lang-side");
  if (side) side.innerHTML = languageMenuHtml("side");
  const settings = document.getElementById("lang-settings");
  if (settings) settings.innerHTML = languageMenuHtml("settings");
}
function setAppLanguage(id) {
  if (!window.PlaylogI18n) return;
  PlaylogI18n.set(id, true);
  ui.langOpen = "";
  applyShellLanguage();
  clearViewPanes();
  ui.builtKey = "";
  ui.drawerToken = "";
  render(true);
  syncDrawer(true);
}

let inflight = 0;
let toastTimer = 0;
let findTimer = 0;
const fieldTimers = {};
const BUSY_SHOW_MS = 200;
let busyCount = 0;
let busyShowTimer = 0;
let busyVisible = false;
let firstSnapshotBusy = true;
let snapshotInFlight = false;
let snapshotRetryTimer = 0;

function paintBusyBar(on) {
  const bar = document.getElementById("busy-bar");
  if (!bar) return;
  bar.classList.toggle("is-on", !!on);
  bar.setAttribute("aria-hidden", on ? "false" : "true");
}

function showBusy() {
  busyCount += 1;
  if (busyCount !== 1) return;
  clearTimeout(busyShowTimer);
  busyShowTimer = setTimeout(() => {
    busyShowTimer = 0;
    if (busyCount > 0 && !ui.exiting) {
      busyVisible = true;
      paintBusyBar(true);
    }
  }, BUSY_SHOW_MS);
}

function hideBusy() {
  if (busyCount <= 0) return;
  busyCount -= 1;
  if (busyCount > 0) return;
  clearTimeout(busyShowTimer);
  busyShowTimer = 0;
  if (!busyVisible) return;
  busyVisible = false;
  paintBusyBar(false);
}

async function withBusy(task) {
  showBusy();
  try {
    return await task();
  } finally {
    hideBusy();
  }
}

function autoSignInEnabled() {
  try {
    return localStorage.getItem(ONLINE_AUTOSIGNIN_KEY) !== "0";
  } catch (_) {
    return true;
  }
}
function saveAutoSignIn(on) {
  ui.online.autoSignIn = !!on;
  try { localStorage.setItem(ONLINE_AUTOSIGNIN_KEY, on ? "1" : "0"); } catch (_) {}
  persistOnlineSessionSoon();
}
function loadUi() {
  try {
    const saved = JSON.parse(localStorage.getItem("playlog-ui") || "{}");
    ["status", "platform", "sort", "layout", "onlyFav", "onlyOff", "showHidden", "board", "onlineTab", "onlineScope", "onlineBoard", "onlineFriendStatus", "onlineFriendCompare"].forEach((key) => {
      if (saved[key] !== undefined) ui[key] = saved[key];
    });
  } catch (_) {}
  ui.online.autoSignIn = autoSignInEnabled();
  try {
    // Auto sign-in is honored only when opening the app. A token can stay saved for the next launch.
    ui.online.token = ui.online.autoSignIn ? (localStorage.getItem(ONLINE_TOKEN_KEY) || "") : "";
  } catch (_) {
    ui.online.token = "";
  }
}
function saveUi() {
  localStorage.setItem("playlog-ui", JSON.stringify({
    status: ui.status,
    platform: ui.platform,
    sort: ui.sort,
    layout: ui.layout,
    onlyFav: ui.onlyFav,
    onlyOff: ui.onlyOff,
    showHidden: ui.showHidden,
    board: ui.board,
    onlineTab: ui.onlineTab,
    onlineScope: ui.onlineScope,
    onlineBoard: ui.onlineBoard,
    onlineFriendStatus: ui.onlineFriendStatus,
    onlineFriendCompare: ui.onlineFriendCompare
  }));
}
function saveOnlineToken(token) {
  ui.online.token = token || "";
  try {
    if (token) localStorage.setItem(ONLINE_TOKEN_KEY, token);
    else localStorage.removeItem(ONLINE_TOKEN_KEY);
  } catch (_) {}
  persistOnlineSessionSoon();
}

let onlineSessionWrite = Promise.resolve();
let onlineSessionBoot = Promise.resolve();

function persistOnlineSessionSoon() {
  onlineSessionWrite = onlineSessionWrite.then(() => persistOnlineSessionNow()).catch(() => {});
  return onlineSessionWrite;
}

async function persistOnlineSessionNow() {
  let token = "";
  try { token = localStorage.getItem(ONLINE_TOKEN_KEY) || ""; } catch (_) { token = ui.online.token || ""; }
  try {
    await api("/api/online/session", {
      method: "PUT",
      quiet: true,
      timeoutMs: 4000,
      body: { token: token || "", autoSignIn: ui.online.autoSignIn !== false }
    });
  } catch (_) {}
}

async function restoreOnlineSessionFromDisk() {
  let saved = null;
  try {
    saved = await api("/api/online/session", { quiet: true, timeoutMs: 4000 });
  } catch (_) {
    saved = null;
  }
  let storedAuto = null;
  try { storedAuto = localStorage.getItem(ONLINE_AUTOSIGNIN_KEY); } catch (_) {}
  if (storedAuto == null && saved && typeof saved.autoSignIn === "boolean") {
    ui.online.autoSignIn = saved.autoSignIn;
    try { localStorage.setItem(ONLINE_AUTOSIGNIN_KEY, saved.autoSignIn ? "1" : "0"); } catch (_) {}
  }
  ui.online.autoSignIn = autoSignInEnabled();
  if (!ui.online.autoSignIn) {
    ui.online.token = "";
    return;
  }
  let token = "";
  try { token = localStorage.getItem(ONLINE_TOKEN_KEY) || ""; } catch (_) { token = ""; }
  if (!token && saved && saved.token) token = String(saved.token);
  if (!token) return;
  const changed = token !== ui.online.token;
  saveOnlineToken(token);
  if (changed || !ui.online.user) hydrateOnlineFromCache();
  if (ui.online.user && ui.view === "online") render(true);
}

function esc(value) {
  return String(value ?? "").replace(/[&<>"']/g, (ch) => ({
    "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;"
  }[ch]));
}
function arr(value) {
  if (Array.isArray(value)) return value;
  if (value == null) return [];
  return [value];
}
function games() { return ui.snap ? arr(ui.snap.games) : []; }
function sessions() { return ui.snap ? arr(ui.snap.sessions) : []; }
function rebuildGameIndex() {
  const index = Object.create(null);
  games().forEach((game) => {
    if (game && game.id) index[game.id] = game;
  });
  ui.gameIndex = index;
}
function gameById(id) {
  if (!id) return null;
  if (ui.gameIndex && ui.gameIndex[id]) return ui.gameIndex[id];
  return games().find((game) => game.id === id) || null;
}
function selected() { return ui.selectedId ? gameById(ui.selectedId) : null; }
function structureFingerprint(snap) {
  if (!snap) return "";
  const gamePart = arr(snap.games).map((game) => [
    game.id,
    game.name,
    game.status,
    game.favorite ? 1 : 0,
    game.pinned ? 1 : 0,
    game.hidden ? 1 : 0,
    game.rating || 0,
    game.cover || "",
    game.goalHours || "",
    (game.tags || []).join(","),
    game.exePath || "",
    game.installDir || "",
    game.exeExists ? 1 : 0,
    game.installExists ? 1 : 0,
    // Live playtime ticks via patchLive; keep fingerprint structural.
    game.lastPlayed || "",
    game.platform || ""
  ].join("~")).join("|");
  const sessionPart = arr(snap.sessions).map((session) => [
    session.id,
    session.gameId,
    session.endedAt || "open",
    session.endedAt ? Math.floor((session.seconds || 0) / 60) : "live",
    session.source || ""
  ].join(":")).join(",");
  const discord = snap.discord || {};
  return [
    snap.theme || "",
    snap.activeGameId || "",
    snap.activeGameDetail || "",
    arr(snap.closedProcessGameIds).join(","),
    snap.steamId || "",
    discord.enabled ? 1 : 0,
    discord.connected ? 1 : 0,
    discord.userId || "",
    discord.error || "",
    gamePart,
    sessionPart
  ].join("§");
}

async function api(path, opts = {}) {
  const quiet = !!opts.quiet;
  if (!quiet) showBusy();
  const timeoutMs = opts.timeoutMs == null ? 20000 : Number(opts.timeoutMs);
  const ctrl = typeof AbortController !== "undefined" && timeoutMs > 0 ? new AbortController() : null;
  const timer = ctrl ? setTimeout(() => { try { ctrl.abort(); } catch (_) {} }, timeoutMs) : 0;
  try {
    const res = await fetch(path, {
      method: opts.method || "GET",
      headers: opts.body ? { "Content-Type": "application/json" } : undefined,
      body: opts.body ? JSON.stringify(opts.body) : undefined,
      signal: ctrl ? ctrl.signal : undefined
    });
    const text = await res.text();
    let data = null;
    try { data = text ? JSON.parse(text) : null; } catch (_) { data = { error: text }; }
    if (!res.ok) throw new Error((data && (data.error || data.message)) || res.statusText);
    return data;
  } catch (error) {
    if (error && (error.name === "AbortError" || /abort/i.test(String(error.message || "")))) {
      throw new Error(t("Playlog took too long to respond"));
    }
    throw error;
  } finally {
    if (timer) clearTimeout(timer);
    if (!quiet) hideBusy();
  }
}

// Connection state. Only a failed reachability probe marks the app offline; loopback tracking is never gated on it.
const NET_PROBE_URLS = [ONLINE_API + "/favicon.svg", "https://store.steampowered.com/favicon.ico"];
const NET_PROBE_TIMEOUT_MS = 4000;
const NET_RETRY_MS = 3000;
const NET_RECHECK_MS = 25000;
const NET_RECOVERY_DELAYS_MS = [0, 2500, 7000];
const NET_ACTIONS = new Set([
  "online-scope", "online-signin", "online-signup", "online-export", "online-delete-account",
  "online-save-profile", "online-avatar-pick", "online-avatar-reset", "online-privacy",
  "online-sync-enabled", "online-sync", "online-library-push", "online-library-pull",
  "online-friend-request", "online-friend-accept", "online-friend-remove",
  "online-lookup", "online-lookup-user",
  "find-cover", "use-cover", "fill-covers", "check-update", "update-now"
]);
const net = { phase: "online", probe: null, okAt: 0, timer: 0, run: 0 };

function isOffline() { return net.phase === "offline"; }

async function reachInternet() {
  const ctrl = new AbortController();
  const timer = setTimeout(() => ctrl.abort(), NET_PROBE_TIMEOUT_MS);
  try {
    // Two hosts, so an outage on one of them is not reported as "no internet".
    await Promise.any(NET_PROBE_URLS.map((url) => fetch(url, {
      mode: "no-cors", cache: "no-store", credentials: "omit", signal: ctrl.signal
    })));
    return true;
  } catch (_) {
    return false;
  } finally {
    clearTimeout(timer);
    ctrl.abort();
  }
}

function checkConnection() {
  if (ui.exiting) return Promise.resolve(!isOffline());
  if (net.probe) return net.probe;
  clearTimeout(net.timer);
  net.timer = 0;
  net.probe = (async () => {
    let up = await reachInternet();
    if (!up && !isOffline() && navigator.onLine !== false) {
      // One lost packet should not flash the offline notice.
      await new Promise((resolve) => setTimeout(resolve, 600));
      up = await reachInternet();
    }
    return up;
  })().then((up) => {
    net.probe = null;
    if (up) {
      net.okAt = Date.now();
      if (isOffline()) goOnline();
    } else {
      if (!isOffline()) goOffline();
      net.timer = setTimeout(checkConnection, NET_RETRY_MS);
    }
    return up;
  });
  return net.probe;
}

function noteNetTrouble() {
  if (isOffline() || net.probe || Date.now() - net.okAt < NET_RETRY_MS) return;
  checkConnection();
}

function goOffline() {
  net.phase = "offline";
  net.run += 1;
  ui.onlineError = "";
  // These requests have no timeout of their own and would hold the refresh lock after reconnecting.
  if (onlineFetchAbort) { try { onlineFetchAbort.abort(); } catch (_) {} }
  onlineRefreshQueued = null;
  repaintForNet();
}

async function goOnline() {
  net.phase = "back";
  const run = (net.run += 1);
  const current = () => run === net.run && !isOffline();
  ui.onlineError = "";
  coverWarm.forEach((img, url) => {
    if (!(img.complete && img.naturalWidth > 0)) coverWarm.delete(url);
  });
  clearViewPanes();
  repaintForNet();
  retryFailedImages();
  loadWebFont();
  if (ui.selectedId) loadGameInfo(ui.selectedId);
  const settle = new Promise((resolve) => setTimeout(resolve, 2500));
  // The tracker drops lookups that failed offline, so covers, Epic hours and the update check run again now.
  const local = api("/api/network/restored", { method: "POST", body: {}, quiet: true, timeoutMs: 5000 })
    .catch(() => {})
    .then(() => { refresh(); checkUpdate(false, { quiet: true }); });
  let refreshed = !ui.online.token;
  for (const delay of NET_RECOVERY_DELAYS_MS) {
    if (delay) {
      await new Promise((resolve) => setTimeout(resolve, delay));
      if (!current()) return;
      retryFailedImages();
    }
    if (!refreshed) {
      refreshed = await refreshOnline(true, {
        tab: ui.view === "online" ? ui.onlineTab || "account" : "account", soft: true, background: true
      });
      if (!current()) return;
    }
    if (refreshed && net.phase === "back") {
      Promise.all([settle, local]).then(() => {
        if (!current()) return;
        net.phase = "online";
        paintNet();
      });
    }
  }
  if (current() && net.phase === "back" && !refreshed) {
    net.phase = "online";
    paintNet();
  }
}

function repaintForNet() {
  paintNet();
  if (!ui.snap) return;
  render(false);
}

function paintNet() {
  const offline = isOffline();
  document.body.classList.toggle("net-offline", offline);
  const strip = document.getElementById("net-strip");
  if (!strip) return;
  strip.hidden = net.phase === "online";
  strip.classList.toggle("is-back", net.phase === "back");
  document.getElementById("net-retry").hidden = !offline;
  if (net.phase === "online") return;
  let title = t("No internet connection");
  let text = t("Playlog keeps tracking your games on this PC. Covers, achievement pictures, and Online update when you reconnect.");
  if (net.phase === "back") {
    title = t("Back online");
    text = t("Refreshing what could not load…");
  } else if (ui.view === "online") {
    text = onlineSignedIn() && ui.online.loadedAt
      ? t("Showing Online as it was: {when}. It refreshes when you reconnect. Tracking still runs on this PC.", { when: formatWhen(new Date(ui.online.loadedAt).toISOString()) })
      : t("Online needs a connection. Tracking still runs on this PC.");
  }
  document.getElementById("net-title").textContent = title;
  document.getElementById("net-text").textContent = text;
}

function isRemoteImage(url) {
  return /^https?:/i.test(url || "") && url.indexOf(location.origin + "/") !== 0;
}

function retryFailedImages() {
  document.querySelectorAll("img.net-failed").forEach((img) => {
    const url = img.getAttribute("src");
    img.classList.remove("net-failed");
    if (!url) return;
    img.removeAttribute("src");
    img.setAttribute("src", url);
  });
}

document.addEventListener("error", (event) => {
  const img = event.target;
  if (!(img instanceof HTMLImageElement) || !isRemoteImage(img.getAttribute("src"))) return;
  noteNetTrouble();
  // Online rows swap in their own fallback and are rebuilt after a refresh.
  if (!img.closest(".online")) img.classList.add("net-failed");
}, true);

function loadWebFont() {
  const link = document.getElementById("web-font");
  if (!link || link.media === "all") return;
  const next = link.cloneNode();
  next.onload = () => { next.media = "all"; };
  link.replaceWith(next);
}

window.playlogCoverFailed = function playlogCoverFailed(img) {
  if (!img.getAttribute("src")) return;
  if (isRemoteImage(img.getAttribute("src"))) img.classList.remove("ready");
  else img.remove();
};

window.addEventListener("offline", checkConnection);
window.addEventListener("online", checkConnection);

async function onlineApi(path, opts = {}) {
  const quiet = !!opts.quiet;
  if (!quiet) showBusy();
  try {
    const headers = Object.assign({}, opts.headers || {});
    const isForm = typeof FormData !== "undefined" && opts.body instanceof FormData;
    if (opts.body !== undefined && !isForm && !opts.rawBody) headers["Content-Type"] = "application/json";
    if (ui.online.token) headers.Authorization = "Bearer " + ui.online.token;
    const timeoutMs = opts.timeoutMs == null ? 25000 : Number(opts.timeoutMs);
    const ctrl = !opts.signal && typeof AbortController !== "undefined" && timeoutMs > 0
      ? new AbortController()
      : null;
    const timer = ctrl ? setTimeout(() => { try { ctrl.abort(); } catch (_) {} }, timeoutMs) : 0;
    try {
      const res = await fetch(ONLINE_API + path, {
        method: opts.method || "GET",
        headers,
        signal: opts.signal || (ctrl && ctrl.signal),
        body: opts.body === undefined
          ? undefined
          : isForm || opts.rawBody
            ? opts.body
            : JSON.stringify(opts.body)
      });
      net.okAt = Date.now();
      const text = await res.text();
      let data = null;
      try { data = text ? JSON.parse(text) : null; } catch (_) { data = { error: text }; }
      if (!res.ok) {
        if (res.status === 401 && ui.online.token && !opts.keepSession) {
          clearOnlineSession();
        }
        const err = new Error((data && (data.error || data.message)) || res.statusText);
        err.status = res.status;
        err.data = data;
        throw err;
      }
      return data;
    } catch (error) {
      if (ctrl && error && (error.name === "AbortError" || /abort/i.test(String(error.message || "")))) {
        noteNetTrouble();
        throw new Error(t("Online took too long to respond"));
      }
      if (error instanceof TypeError) {
        noteNetTrouble();
        const failed = new Error(t("Could not reach Playlog Online"));
        failed.network = true;
        throw failed;
      }
      throw error;
    } finally {
      if (timer) clearTimeout(timer);
    }
  } finally {
    if (!quiet) hideBusy();
  }
}

function clearOnlineSession() {
  saveOnlineToken("");
  ui.online.user = null;
  ui.online.profile = null;
  ui.online.privacy = null;
  ui.online.preferences = null;
  ui.online.friends = [];
  ui.online.pending = [];
  ui.online.ofFriends = [];
  ui.online.steamKnown = [];
  ui.online.friendSearchQuery = "";
  ui.online.friendSearchResults = [];
  ui.online.friendSearchStatus = "";
  ui.online.friendsLoaded = false;
  ui.online.friendsDetailed = false;
  ui.online.accountEdited = false;
  ui.online.leaderboard = [];
  ui.online.leaderboards = {};
  ui.online.feed = [];
  ui.online.live = [];
  ui.online.lookedUp = null;
  ui.online.sync = null;
  ui.online.lastSyncAt = "";
  ui.online.loadedAt = 0;
  ui.online.tabLoadedAt = Object.create(null);
  ui.online.liveSyncedKey = "";
  ui.online.liveSyncAt = 0;
  ui.online.libraryCloudFp = "";
  ui.online.librarySyncedFp = "";
  ui.online.libraryDirty = false;
  ui.online.libraryAutosyncInFlight = false;
  ui.online.libraryAutosyncPaused = false;
  ui.online.libraryAutosyncConflict = false;
  try { localStorage.removeItem(ONLINE_STATE_KEY); } catch (_) {}
  ui.online.libraryConflictToasted = false;
  ui.online.libraryAutosyncStatus = "";
  ui.online.libraryAutosyncError = "";
  ui.online.libraryPushRevision = null;
  ui.online.libraryRevisionReady = false;
  onlineOfFriendsAt = 0;
  if (onlineFetchAbort) {
    try { onlineFetchAbort.abort(); } catch (_) {}
    onlineFetchAbort = null;
  }
  clearTimeout(onlineCacheTimer);
  clearTimeout(libraryAutosyncTimer);
  libraryAutosyncTimer = 0;
}

function onlineSignedIn() {
  return !!(ui.online.token && ui.online.user);
}

const DEFAULT_ONLINE_AVATAR_SVG =
  '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 128 128" role="img" aria-label="Default PlayLog avatar"><rect width="128" height="128" rx="32" fill="#17190F"/><circle cx="64" cy="48" r="22" fill="#DFF25A"/><path d="M28 108c4-24 18-36 36-36s32 12 36 36" fill="#DFF25A"/><circle cx="64" cy="48" r="10" fill="#17190F" opacity="0.18"/></svg>';
const DEFAULT_ONLINE_AVATAR = "data:image/svg+xml," + encodeURIComponent(DEFAULT_ONLINE_AVATAR_SVG);
const DEFAULT_ONLINE_AVATAR_FILE = "/avatar-default.svg";

function isDefaultOnlineAvatar(url) {
  const value = url ? String(url).trim() : "";
  return !value || value === DEFAULT_ONLINE_AVATAR || value === DEFAULT_ONLINE_AVATAR_FILE || value.indexOf("avatar-default.svg") >= 0;
}

function onlineAvatarUrl(user) {
  const url = user && user.avatarUrl ? String(user.avatarUrl).trim() : "";
  if (isDefaultOnlineAvatar(url)) return DEFAULT_ONLINE_AVATAR;
  return url;
}

function onlineAvatar(user, size) {
  const name = (user && (user.displayName || user.username || user.name)) || t("Player");
  const url = onlineAvatarUrl(user);
  const sizeClass = size === "lg" ? " lg" : size === "md" ? " md" : size === "tiny" ? " tiny" : "";
  const instant = url === DEFAULT_ONLINE_AVATAR;
  const ready = instant ? ' class="ready"' : "";
  const decoding = instant ? "sync" : "async";
  return `<div class="cover online-avatar${sizeClass}" title="${esc(name)}"><img alt="" src="${esc(url)}"${ready} decoding="${decoding}" onerror="this.onerror=null;this.src='${DEFAULT_ONLINE_AVATAR}'" /></div>`;
}

function writeOnlineCacheNow() {
  if (!ui.online.token || !ui.online.user) return;
  try {
    localStorage.setItem(ONLINE_STATE_KEY, JSON.stringify({
      at: Date.now(),
      user: ui.online.user,
      profile: ui.online.profile,
      privacy: ui.online.privacy,
      preferences: ui.online.preferences,
      friends: ui.online.friends,
      pending: ui.online.pending,
      ofFriends: ui.online.ofFriends,
      steamKnown: ui.online.steamKnown,
      friendsLoaded: !!ui.online.friendsLoaded,
      leaderboard: ui.online.leaderboard,
      leaderboards: ui.online.leaderboards,
      feed: ui.online.feed,
      live: ui.online.live,
      sync: ui.online.sync,
      lastSyncAt: ui.online.lastSyncAt || "",
      onlineScope: ui.onlineScope || "global",
      onlineBoard: ui.onlineBoard || "hours"
    }));
  } catch (_) {
    try { localStorage.removeItem(ONLINE_STATE_KEY); } catch (__) {}
  }
}

function cacheOnlineState() {
  clearTimeout(onlineCacheTimer);
  onlineCacheTimer = setTimeout(writeOnlineCacheNow, 900);
}

function loadCachedOnlineState() {
  try {
    const raw = JSON.parse(localStorage.getItem(ONLINE_STATE_KEY) || "null");
    if (!raw || !raw.user || !raw.at) return null;
    // Drop stale caches after a day so privacy / friends do not linger forever offline.
    if (Date.now() - raw.at > 24 * 60 * 60 * 1000) return null;
    return raw;
  } catch (_) {
    return null;
  }
}

function hydrateOnlineFromCache() {
  if (!ui.online.token || ui.online.user) return false;
  const cached = loadCachedOnlineState();
  if (!cached) return false;
  ui.online.user = cached.user || null;
  ui.online.profile = cached.profile || null;
  ui.online.privacy = cached.privacy || null;
  ui.online.preferences = cached.preferences || null;
  ui.online.friends = arr(cached.friends);
  ui.online.pending = arr(cached.pending);
  ui.online.ofFriends = arr(cached.ofFriends);
  ui.online.steamKnown = arr(cached.steamKnown);
  ui.online.friendsLoaded = !!cached.friendsLoaded || arr(cached.friends).length > 0 || arr(cached.pending).length > 0;
  ui.online.friendsDetailed = ui.online.friendsLoaded && arr(cached.friends).some((item) => item && item.playtime);
  ui.online.leaderboard = arr(cached.leaderboard);
  ui.online.leaderboards = cached.leaderboards && typeof cached.leaderboards === "object" ? cached.leaderboards : {};
  ui.online.feed = arr(cached.feed);
  ui.online.live = arr(cached.live);
  ui.online.sync = cached.sync || null;
  ui.online.lastSyncAt = cached.lastSyncAt || "";
  if (cached.onlineBoard) ui.onlineBoard = cached.onlineBoard;
  ui.online.loadedAt = cached.at || 0;
  if (!ui.online.tabLoadedAt) ui.online.tabLoadedAt = Object.create(null);
  // Mark a tab warm only when that tab's data was actually cached.
  const at = cached.at || Date.now();
  if (onlineProfileReady()) ui.online.tabLoadedAt.account = at;
  if (ui.online.friendsLoaded) ui.online.tabLoadedAt.friends = at;
  if (arr(cached.leaderboard).length || (cached.leaderboards && Object.keys(cached.leaderboards).length)) {
    ui.online.tabLoadedAt.ranks = at;
  }
  if (arr(cached.feed).length) ui.online.tabLoadedAt.feed = at;
  return true;
}

function onlineLastSeenLabel(profile) {
  if (!profile) return "";
  const parts = [profile.lastSeenCity, profile.lastSeenCountry].filter(Boolean);
  if (!parts.length && !profile.lastSeenAt) return "";
  const where = parts.length ? parts.join(", ") : "approximate location unknown";
  const when = profile.lastSeenAt ? " · " + formatWhen(profile.lastSeenAt) : "";
  return where + when;
}

function fileToAvatarDataUrl(file) {
  return new Promise((resolve, reject) => {
    if (!file || !/^image\//.test(file.type || "")) {
      reject(new Error(t("Choose an image file")));
      return;
    }
    const reader = new FileReader();
    reader.onerror = () => reject(new Error(t("Could not read image")));
    reader.onload = () => {
      const img = new Image();
      img.onerror = () => reject(new Error(t("Invalid image")));
      img.onload = () => {
        const size = 256;
        const canvas = document.createElement("canvas");
        canvas.width = size;
        canvas.height = size;
        const ctx = canvas.getContext("2d");
        const scale = Math.max(size / img.width, size / img.height);
        const w = img.width * scale;
        const h = img.height * scale;
        ctx.drawImage(img, (size - w) / 2, (size - h) / 2, w, h);
        resolve(canvas.toDataURL("image/jpeg", 0.86));
      };
      img.src = String(reader.result || "");
    };
    reader.readAsDataURL(file);
  });
}

function gameKeyFor(game) {
  if (!game) return "";
  if (game.platform === "steam" && game.appId) return "steam:" + game.appId;
  return (game.platform || "manual") + ":" + (game.id || game.name || "game");
}

function playtimePayload() {
  // Stored Playlog totals. The sidebar logged figure uses displayed hours,
  // which are Steam cache hours for Steam games.
  const byKey = Object.create(null);
  games().filter((game) => !game.hidden).forEach((game) => {
    const played = sessions().filter((session) => session.gameId === game.id && session.source !== "import");
    let lastPlayedAt = null;
    if (game.lastPlayed) {
      const date = new Date(game.lastPlayed);
      if (!Number.isNaN(date.getTime())) lastPlayedAt = date.toISOString();
    }
    const gameKey = gameKeyFor(game);
    const totalSeconds = Math.max(0, Math.floor(Number(game.playtimeSeconds) || 0));
    const prior = byKey[gameKey];
    if (!prior) {
      byKey[gameKey] = {
        gameKey,
        gameName: game.name || "Game",
        steamAppId: game.platform === "steam" && game.appId ? String(game.appId) : null,
        totalSeconds,
        sessionCount: played.length,
        lastPlayedAt
      };
      return;
    }
    prior.totalSeconds += totalSeconds;
    prior.sessionCount += played.length;
    if (lastPlayedAt && (!prior.lastPlayedAt || lastPlayedAt > prior.lastPlayedAt)) prior.lastPlayedAt = lastPlayedAt;
  });
  return Object.keys(byKey).slice(0, 2000).map((key) => byKey[key]);
}

function accountProfilePaintStale() {
  if (ui.view !== "online" || ui.onlineTab !== "account" || ui.online.accountEdited) return false;
  if (!onlineProfileReady()) return false;
  const profile = ui.online.profile || {};
  const username = document.getElementById("online-username");
  if (!username) return true;
  const display = document.getElementById("online-display");
  const bio = document.getElementById("online-bio");
  const discord = document.getElementById("online-discord");
  const steam = document.getElementById("online-steam");
  const avatar = document.querySelector(".online-head .online-avatar img");
  const shownAvatar = avatar ? avatar.getAttribute("src") || "" : "";
  const wantDiscord = profile.discordUrl || suggestedDiscordUrl();
  const wantSteam = profile.steamUrl || suggestedSteamUrl();
  return (username.value || "") !== (profile.username || "")
    || ((display && display.value) || "") !== (profile.displayName || "")
    || ((bio && bio.value) || "") !== (profile.bio || "")
    || ((discord && discord.value) || "") !== (wantDiscord || "")
    || ((steam && steam.value) || "") !== (wantSteam || "")
    || (shownAvatar !== onlineAvatarUrl(profile));
}

function paintOnlineIfVisible(force) {
  if (ui.view !== "online") return;
  // Account fields can be focused before the profile arrives. Fill them unless the user has typed.
  if (accountProfilePaintStale()) {
    render(true);
    ui.online.accountEdited = false;
    return;
  }
  if (!editingText("#view")) render(!!force);
}

function onlineProfileReady() {
  const profile = ui.online.profile;
  return !!(profile && (profile.username || profile.displayName || profile.avatarUrl || profile.bio));
}

function onlineAccountWarm() {
  return !!(ui.online.user && onlineProfileReady() && ui.online.privacy && ui.online.preferences);
}

function onlineTabParts(tab, opts) {
  const lean = !!(opts && opts.lean) && onlineAccountWarm() && !(opts && opts.force);
  // Account core only when cold / Account tab / forced refresh.
  const core = lean
    ? (tab === "account" ? ["sync"] : [])
    : ["profile", "privacy", "preferences", "sync"];
  if (tab === "friends") {
    // First paint is friends + live only. Suggestions and playtime load after the list is on screen.
    return core.concat(["friends", "live"]);
  }
  // Ranks: one board per request — never load all 7 snapshot boards on first paint.
  if (tab === "ranks") return core.concat(["leaderboard"]);
  if (tab === "feed") return core.concat(["feed", "live"]);
  return core.length ? core : ["sync"];
}

function mergeOnlineLeaderboard(kind, rows) {
  const key = kind || ui.onlineBoard || "hours";
  const list = arr(rows);
  if (!ui.online.leaderboards || typeof ui.online.leaderboards !== "object") {
    ui.online.leaderboards = {};
  }
  ui.online.leaderboards[key] = list;
  if (key === (ui.onlineBoard || "hours") || key === "hours") {
    ui.online.leaderboard = list;
  }
}

function ranksBoardLoaded(kind) {
  const boards = ui.online.leaderboards || {};
  return Object.prototype.hasOwnProperty.call(boards, kind) && Array.isArray(boards[kind]);
}

function scheduleRanksPrefetch() {
  if (!ui.online.token || ui.view !== "online" || ui.onlineTab !== "ranks") return;
  // Only soft-prefetch lean boards; snapshot boards (today/week/achievements) load on click.
  const missing = ONLINE_PREFETCH_KINDS
    .filter((id) => !ranksBoardLoaded(id) && id !== (ui.onlineBoard || "hours"));
  if (!missing.length) return;
  const next = missing[0];
  setTimeout(() => {
    if (!ui.online.token || ui.view !== "online" || ui.onlineTab !== "ranks") return;
    if (ranksBoardLoaded(next)) {
      scheduleRanksPrefetch();
      return;
    }
    onlineApi(
      "/api/online/bundle?parts=leaderboard&scope=" + encodeURIComponent(ui.onlineScope || "global") +
      "&kind=" + encodeURIComponent(next) +
      "&limit=50",
      { quiet: true }
    ).then((extra) => {
      if (!extra) return;
      const kind = extra.kind || next;
      mergeOnlineLeaderboard(kind, extra.leaderboard);
      cacheOnlineState();
      scheduleRanksPrefetch();
    }).catch((error) => {
      if (error && error.network) return;
      // Mark empty so we do not hammer a failing board.
      mergeOnlineLeaderboard(next, []);
      scheduleRanksPrefetch();
    });
  }, 1400);
}

function applyOnlineBundle(data) {
  if (!data) return;
  if (data.user) ui.online.user = data.user;
  if (data.profile !== undefined) ui.online.profile = data.profile || null;
  if (data.privacy !== undefined) {
    ui.online.privacy = Object.assign({}, data.privacy || {}, ui.privacyHold || {});
  }
  if (data.preferences !== undefined) ui.online.preferences = data.preferences || null;
  if (data.friends !== undefined) {
    const incoming = arr(data.friends);
    if (data.fastFriends) {
      const prevPlay = Object.create(null);
      arr(ui.online.friends).forEach((item) => {
        if (item && item.id && item.playtime) prevPlay[item.id] = item.playtime;
      });
      ui.online.friends = incoming.map((item) => Object.assign({}, item, {
        playtime: item.playtime || (item && item.id && prevPlay[item.id]) || null
      }));
      ui.online.friendsDetailed = ui.online.friendsDetailed || incoming.some((item) => item && item.playtime);
    } else {
      ui.online.friends = incoming;
      ui.online.friendsDetailed = true;
    }
    ui.online.friendsLoaded = true;
  }
  if (data.pending !== undefined) ui.online.pending = arr(data.pending);
  if (data.ofFriends !== undefined) ui.online.ofFriends = arr(data.ofFriends);
  if (data.steamKnown !== undefined) ui.online.steamKnown = arr(data.steamKnown);
  if (data.leaderboards !== undefined && data.leaderboards && typeof data.leaderboards === "object") {
    ui.online.leaderboards = Object.assign({}, ui.online.leaderboards || {}, data.leaderboards);
  }
  if (data.leaderboard !== undefined) {
    mergeOnlineLeaderboard(data.kind || ui.onlineBoard || "hours", data.leaderboard);
  }
  if (data.feed !== undefined) ui.online.feed = arr(data.feed);
  if (data.live !== undefined) ui.online.live = arr(data.live);
  if (data.sync !== undefined) {
    ui.online.sync = data.sync || null;
    const localRev = currentLibraryPushRevision();
    if (localRev) rememberLibraryPushRevision(localRev);
  }
  cacheOnlineState();
}

function liveElapsedSeconds(live) {
  if (!live) return 0;
  const reported = Math.max(0, Math.floor(Number(live.sessionSeconds) || 0));
  const started = live.startedAt ? new Date(live.startedAt).getTime() : 0;
  const updated = live.updatedAt ? new Date(live.updatedAt).getTime() : 0;
  let seconds = reported;
  if (started && !Number.isNaN(started)) {
    const fromStart = Math.max(0, Math.floor((Date.now() - started) / 1000));
    // A leftover startedAt from an earlier session can be hours old. Trust the current session length.
    if (reported > 0 && fromStart > reported + 120) {
      const sinceBeat = updated && !Number.isNaN(updated) ? Math.max(0, Math.floor((Date.now() - updated) / 1000)) : 0;
      seconds = reported + Math.min(sinceBeat, 180);
    } else if (fromStart > seconds) {
      seconds = fromStart;
    }
  }
  return seconds;
}

function liveElapsedLabel(live) {
  if (!live) return "";
  return formatClock(liveElapsedSeconds(live));
}

function isIdleLive(live) {
  return !!(live && !isOffline() && (live.status === "idle" || live.gameKey === IDLE_LIVE_KEY));
}

function isPlayingLive(live) {
  // A saved "playing" row is out of date once the connection drops.
  return !!(live && !isOffline() && !isIdleLive(live));
}

function currentLivePayload() {
  const id = ui.snap && ui.snap.activeGameId;
  const game = id && gameById(id);
  if (!game) {
    if (!ui.online.idleStartedAt) ui.online.idleStartedAt = new Date().toISOString();
    return {
      gameKey: IDLE_LIVE_KEY,
      gameName: t("Idle"),
      steamAppId: null,
      coverUrl: null,
      startedAt: ui.online.idleStartedAt,
      sessionSeconds: 0,
      status: "idle",
      detail: null
    };
  }
  ui.online.idleStartedAt = "";
  const session = openSession(game.id);
  let startedAt = session && session.startedAt ? new Date(session.startedAt) : new Date();
  if (Number.isNaN(startedAt.getTime())) startedAt = new Date();
  const cover = sanitizeCoverForCloud(game);
  const detail = ui.snap && ui.snap.activeGameDetail ? String(ui.snap.activeGameDetail).trim().slice(0, 200) : "";
  return {
    gameKey: gameKeyFor(game),
    gameName: game.name || "Game",
    steamAppId: game.platform === "steam" && game.appId ? String(game.appId) : null,
    coverUrl: cover || null,
    startedAt: startedAt.toISOString(),
    sessionSeconds: Math.max(0, Math.floor(Number(session && session.seconds) || 0)),
    status: "playing",
    detail: detail || null
  };
}

function installedVersion() {
  const el = document.getElementById("app-version");
  return el ? el.textContent.trim() : "";
}

async function syncLiveActivity(force) {
  if (!ui.online.token || !ui.online.user || isOffline()) return;
  const payload = Object.assign(currentLivePayload(), { appVersion: installedVersion() });
  const key = payload ? [payload.gameKey, payload.status || "", payload.detail || ""].join("|") : "";
  const now = Date.now();
  if (!force && key === ui.online.liveSyncedKey && now - ui.online.liveSyncAt < LIVE_SYNC_MS) return;
  try {
    const data = await onlineApi("/api/me/live", { method: "PUT", body: payload, quiet: true });
    ui.online.liveSyncedKey = key;
    ui.online.liveSyncAt = now;
    if (data && data.live) {
      const selfLive = Object.assign({}, data.live, {
        isSelf: true,
        user: {
          userId: ui.online.user && ui.online.user.id,
          username: ui.online.profile && ui.online.profile.username,
          displayName: ui.online.profile && ui.online.profile.displayName,
          avatarUrl: ui.online.profile && ui.online.profile.avatarUrl
        }
      });
      const others = arr(ui.online.live).filter((item) => !item.isSelf);
      ui.online.live = [selfLive].concat(others);
      paintOnlineIfVisible(false);
    }
  } catch (_) {
    // Live presence is best-effort; never block the desktop UI.
  }
}

async function loadOnlineProfileNow(signal) {
  if (!ui.online.token) return false;
  try {
    const data = await onlineApi("/api/me/profile", { signal, quiet: true });
    if (!data) return false;
    if (data.user) ui.online.user = data.user;
    if (data.profile) ui.online.profile = data.profile;
    cacheOnlineState();
    paintOnlineIfVisible(false);
    return onlineProfileReady();
  } catch (error) {
    if (error && (error.name === "AbortError" || /abort/i.test(String(error.message || "")))) throw error;
    return false;
  }
}

function scheduleFriendsExtras() {
  if (!ui.online.token) return;
  const ofFriendsStale = !onlineOfFriendsAt || (Date.now() - onlineOfFriendsAt > ONLINE_OF_FRIENDS_CACHE_MS);
  const needDetail = !ui.online.friendsDetailed;
  const needSuggest = ofFriendsStale || !arr(ui.online.ofFriends).length;
  if (needDetail || needSuggest) {
    const parts = [];
    if (needDetail) parts.push("friends", "live");
    if (needSuggest) parts.push("ofFriends");
    onlineApi(
      "/api/online/bundle?parts=" + encodeURIComponent(parts.join(",")) +
      "&scope=" + encodeURIComponent(ui.onlineScope || "global") +
      "&kind=" + encodeURIComponent(ui.onlineBoard || "hours") +
      "&limit=50",
      { quiet: true }
    ).then((extra) => {
      if (!extra) return;
      applyOnlineBundle(extra);
      if (parts.indexOf("ofFriends") >= 0) onlineOfFriendsAt = Date.now();
      paintOnlineIfVisible(false);
    }).catch(() => {});
  }
  loadSteamKnownPeople();
}

async function loadSteamKnownPeople() {
  if (!ui.online.token) return;
  if (onlineSteamKnownAt && Date.now() - onlineSteamKnownAt < ONLINE_OF_FRIENDS_CACHE_MS && arr(ui.online.steamKnown).length) {
    return;
  }
  try {
    const local = await api("/api/steam/friends", { quiet: true });
    const steamId = local && local.steamId ? String(local.steamId) : "";
    if (steamId && ui.snap) ui.snap.steamId = steamId;
    const friends = arr(local && local.friends);
    if (!steamId && !friends.length) {
      ui.online.steamKnown = [];
      return;
    }
    const data = await onlineApi("/api/me/steam", {
      method: "POST",
      quiet: true,
      body: {
        steamId: steamId || null,
        friendSteamIds: friends.map((item) => String(item.steamId || "")).filter(Boolean).slice(0, 2000)
      }
    });
    const names = Object.create(null);
    friends.forEach((item) => {
      if (item && item.steamId && item.name) names[String(item.steamId)] = item.name;
    });
    ui.online.steamKnown = arr(data && data.known).map((user) => Object.assign({}, user, {
      steamName: user.steamId && names[String(user.steamId)] || user.steamName || ""
    }));
    onlineSteamKnownAt = Date.now();
    cacheOnlineState();
    if (ui.view === "online" && ui.onlineTab === "friends") paintOnlineIfVisible(false);
  } catch (_) {
    // Steam matching is optional; Friends still works without it.
  }
}

async function refreshOnline(force, opts) {
  if (!ui.online.token) return false;
  if (!ui.online.user) hydrateOnlineFromCache();
  if (isOffline()) return false;
  const tab = (opts && opts.tab) || ui.onlineTab || "account";
  const soft = !!(opts && opts.soft);
  const background = !!(opts && opts.background);
  const revalidate = !!(opts && opts.revalidate);
  const savedAt = ui.online.loadedAt;
  if (force) {
    ui.online.tabLoadedAt = Object.create(null);
    ui.online.loadedAt = 0;
    onlineOfFriendsAt = 0;
    onlineSteamKnownAt = 0;
    ui.online.friendsDetailed = false;
  }
  const tabAt = (ui.online.tabLoadedAt && ui.online.tabLoadedAt[tab]) || 0;
  const age = tabAt ? Date.now() - tabAt : Infinity;
  const fresh = !!ui.online.user && age < ONLINE_TAB_CACHE_MS;
  const warm = !!ui.online.user && age < ONLINE_CACHE_MS;
  const tabReady = tab !== "friends" || !!ui.online.friendsLoaded;

  if (!force && !revalidate && fresh && onlineAccountWarm() && tabReady) {
    syncLiveActivity(false);
    if (tab === "friends") scheduleFriendsExtras();
    // Stale-while-revalidate once — background fetch bypasses the fresh short-circuit.
    if (age >= ONLINE_STALE_MS && !ui.onlineBusy && !background) {
      setTimeout(() => {
        if (!ui.online.token || ui.onlineBusy || onlineFetchInFlight) return;
        refreshOnline(false, { tab, soft: true, background: true, revalidate: true });
      }, 0);
    }
    return true;
  }
  if (!force && !revalidate && warm && tabAt && onlineAccountWarm() && tabReady) {
    syncLiveActivity(false);
    if (tab === "friends") scheduleFriendsExtras();
    if (!ui.onlineBusy && !background) {
      setTimeout(() => {
        if (!ui.online.token || ui.onlineBusy || onlineFetchInFlight) return;
        refreshOnline(false, { tab, soft: true, background: true, revalidate: true });
      }, 0);
    }
    return true;
  }

  // Soft / optimistic path: keep showing cached Online data; never block with a busy spinner.
  const hadUser = !!ui.online.user;
  // Sign-in and save set onlineBusy as a button lock. A forced refresh still has to run.
  if (onlineFetchInFlight || (ui.onlineBusy && !force)) {
    onlineRefreshQueued = { force: !!force, tab, soft: true, background: true, revalidate: true };
    return false;
  }
  if (!hadUser && !soft && !background) {
    ui.onlineBusy = true;
    paintOnlineIfVisible(false);
  }
  ui.onlineError = "";
  onlineFetchInFlight = true;
  onlineFetchAbort = typeof AbortController !== "undefined" ? new AbortController() : null;
  const signal = onlineFetchAbort && onlineFetchAbort.signal;
  try {
    if (tab === "account" || !onlineProfileReady()) {
      await loadOnlineProfileNow(signal);
    }
    const parts = onlineTabParts(tab, { lean: !force && soft && onlineAccountWarm(), force: force || !onlineAccountWarm() });
    if (!onlineAccountWarm() && parts.indexOf("profile") < 0) parts.unshift("profile", "privacy", "preferences");
    if (!parts.length) {
      ui.onlineBusy = false;
      return true;
    }
    const fastFriends = tab === "friends" && !ui.online.friendsDetailed;
    const query = "/api/online/bundle?parts=" + encodeURIComponent(parts.join(",")) +
      "&scope=" + encodeURIComponent(ui.onlineScope || "global") +
      "&kind=" + encodeURIComponent(ui.onlineBoard || "hours") +
      "&limit=50" +
      (fastFriends ? "&fast=1" : "");
    const data = await onlineApi(query, { signal, quiet: background });
    if (data && fastFriends) data.fastFriends = true;
    applyOnlineBundle(data);
    ui.online.loadedAt = Date.now();
    if (!ui.online.tabLoadedAt) ui.online.tabLoadedAt = Object.create(null);
    if (tab !== "friends" || (data && data.friends !== undefined)) {
      ui.online.tabLoadedAt[tab] = Date.now();
    }
    ui.onlineBusy = false;
    paintOnlineIfVisible(false);

    if (tab === "friends") scheduleFriendsExtras();
    // Soft-prefetch lean rank boards only after the visible board paints.
    if (tab === "ranks") scheduleRanksPrefetch();
    syncLiveActivity(!!force);
    ensureLibraryAutosyncLoop();
    await maybeRestoreCloudLibrary();
    if (ui.online.sync || currentLibraryPushRevision()) {
      ui.online.libraryRevisionReady = true;
    }
    if (tab === "account" || force) scheduleLibraryAutosync("online-ready");
    noteIncomingFriendRequests();
    if (tab === "ranks" || (ui.view === "online" && ui.onlineTab === "ranks")) {
      await maybeAlignRankPlaytime();
    }
    if (onlineRefreshQueued) {
      const next = onlineRefreshQueued;
      onlineRefreshQueued = null;
      if (next.tab !== tab || next.force || next.revalidate) {
        setTimeout(() => refreshOnline(!!next.force, {
          tab: next.tab,
          soft: true,
          background: true,
          revalidate: true
        }), 0);
      }
    }
    return true;
  } catch (error) {
    if (!ui.online.loadedAt) ui.online.loadedAt = savedAt;
    if (error && (error.name === "AbortError" || /abort/i.test(String(error.message || "")))) {
      return false;
    }
    ui.onlineError = error.message || t("Online unavailable");
    paintOnlineIfVisible(false);
    return false;
  } finally {
    onlineFetchInFlight = false;
    ui.onlineBusy = false;
  }
}

async function applyOnlineAuth(data) {
  if (!data || !data.token) throw new Error(t("No session token returned"));
  saveOnlineToken(data.token);
  ui.online.user = data.user || null;
  ui.online.profile = null;
  ui.online.accountEdited = false;
  await persistOnlineSessionNow();
  await loadOnlineProfileNow();
  if (!onlineProfileReady()) await loadOnlineProfileNow();
  const heldBusy = ui.onlineBusy;
  ui.onlineBusy = false;
  try {
    await refreshOnline(true, { tab: "account" });
  } finally {
    ui.onlineBusy = heldBusy;
  }
  if (!onlineProfileReady()) await loadOnlineProfileNow();
  if (ui.view === "online") {
    ui.online.accountEdited = false;
    render(true);
  }
}

async function onlineSignIn(email, password) {
  const data = await onlineApi("/api/auth/sign-in/email", {
    method: "POST",
    body: { email, password },
    keepSession: true
  });
  await applyOnlineAuth(data);
}

async function onlineSignUp(name, email, password) {
  const data = await onlineApi("/api/auth/sign-up/email", {
    method: "POST",
    body: { name, email, password },
    keepSession: true
  });
  await applyOnlineAuth(data);
}

async function onlineSignOut() {
  try {
    if (ui.online.token) {
      try { await onlineApi("/api/me/live", { method: "DELETE", quiet: true }); } catch (_) {}
      await onlineApi("/api/auth/sign-out", { method: "POST", body: {}, keepSession: true });
    }
  } catch (_) {}
  clearOnlineSession();
  render(true);
}

function steamCoverUrl(appId) {
  return "https://cdn.cloudflare.steamstatic.com/steam/apps/" + encodeURIComponent(String(appId)) + "/header.jpg";
}

// Friends and live presence can only show http(s) art. Local /covers/ files stay on this PC.
const MINECRAFT_CLOUD_COVER = "https://store-images.s-microsoft.com/image/apps.42664.13510798885735219.3576178f-5830-46af-9837-7194db7781e8.b3e584ef-cdd4-4e1c-ad75-beebd48b7018?w=920&h=920&q=90";
const ROBLOX_CLOUD_COVER = "https://upload.wikimedia.org/wikipedia/commons/1/1e/Roblox_Logo_2025.png";

function knownCloudCoverUrl(game) {
  const name = String(game && game.name || "");
  const key = cloudGameNameKey(name);
  if (/^minecraft(?:for|windows|pc|launcher|preview|beta|java|bedrock|and|edition|\d+)*$/.test(key)) {
    return MINECRAFT_CLOUD_COVER;
  }
  if (key === "roblox" || /^roblox\b/i.test(name.trim())) return ROBLOX_CLOUD_COVER;
  return "";
}

function sanitizeCoverForCloud(game) {
  const platform = String(game && game.platform || "");
  const appId = String(game && game.appId || "");
  if (platform === "steam" && appId) return steamCoverUrl(appId);
  const cover = String(game && game.cover || "").trim();
  if (cover && cover.indexOf("data:") !== 0 && cover.indexOf("/covers/") !== 0 && /^https?:\/\//i.test(cover)) {
    return cover.slice(0, 512);
  }
  return knownCloudCoverUrl(game);
}

function cloudGameNameKey(name) {
  return String(name || "")
    .toLowerCase()
    .replace(/[®™©]/g, "")
    .replace(/\((?:windows|pc|win32|win64|x64|gamepass|xbox|steam|epic|gog)\)/g, "")
    .replace(/[^a-z0-9]+/g, "");
}

function cloudLaunchKey(launchUrl) {
  let text = String(launchUrl || "").trim();
  if (!text) return "";
  try { text = decodeURIComponent(text); } catch (_) {}
  const hash = text.indexOf("#");
  if (hash >= 0) text = text.slice(0, hash);
  const query = text.indexOf("?");
  if (query >= 0) text = text.slice(0, query);
  text = text.replace(/\/+$/, "").toLowerCase();
  const steam = text.match(/^steam:\/\/rungameid\/(\d+)/);
  if (steam) return "steam-app:" + steam[1];
  const epic = text.match(/^com\.epicgames\.launcher:\/\/apps\/(.+)$/);
  if (epic) {
    const decoded = epic[1];
    if (decoded.indexOf(":") >= 0) {
      const parts = decoded.split(":");
      if (parts.length >= 3 && parts[2]) return "epic-app:" + parts[2].toLowerCase();
      if (parts.length >= 2 && parts[1]) return "epic-id:" + parts[1].toLowerCase();
    }
    return "epic-launch:" + decoded.toLowerCase();
  }
  return "launch:" + text;
}

function cloudGameIdentityKeys(game) {
  const keys = [];
  const add = (value) => { if (value && keys.indexOf(value) < 0) keys.push(value); };
  const platform = String(game && game.platform || "").trim().toLowerCase();
  const appId = String(game && game.appId || "").trim().toLowerCase();
  if (appId) {
    if (platform) add("plat-app:" + platform + ":" + appId);
    if (platform === "steam" || /^\d+$/.test(appId)) add("steam-app:" + appId);
    else if (platform === "epic" || appId.indexOf("-") >= 0 || appId.length >= 16) add("epic-app:" + appId);
    else add("app:" + appId);
  }
  const launch = cloudLaunchKey(game && game.launchUrl);
  if (launch) add(launch);
  arr(game && game.exeNames).forEach((exeName) => {
    const base = String(exeName || "").replace(/^.*[\\/]/, "").replace(/\.[^.]+$/, "").toLowerCase();
    if (!base) return;
    if (/^(unitycrashhandler|crashpad|launcher|setup|install|unins\d*|vcredist|dxsetup|easyanticheat|eac|battleye)/.test(base)) return;
    add("exename:" + base);
  });
  const nameKey = cloudGameNameKey(game && game.name);
  if (nameKey.length >= 3) {
    if (platform) add("plat-name:" + platform + ":" + nameKey);
    add("name:" + nameKey);
  }
  return keys;
}

function collapseCloudGames(games) {
  const list = arr(games);
  const parent = list.map((_, index) => index);
  const find = (index) => {
    let cur = index;
    let hop = 0;
    while (parent[cur] !== cur && hop < 64) {
      cur = parent[cur];
      hop += 1;
    }
    return cur;
  };
  const join = (a, b) => {
    const ra = find(a);
    const rb = find(b);
    if (ra !== rb) parent[rb] = ra;
  };
  const owner = Object.create(null);
  list.forEach((game, index) => {
    cloudGameIdentityKeys(game).forEach((key) => {
      if (owner[key] == null) owner[key] = index;
      else join(owner[key], index);
    });
  });
  const groups = Object.create(null);
  list.forEach((_, index) => {
    const root = String(find(index));
    if (!groups[root]) groups[root] = [];
    groups[root].push(index);
  });
  const kept = [];
  const idMap = Object.create(null);
  Object.keys(groups).forEach((root) => {
    const members = groups[root];
    let keeperIndex = members[0];
    let best = Number(list[keeperIndex] && list[keeperIndex].playtimeSeconds) || 0;
    members.forEach((index) => {
      const score = Number(list[index] && list[index].playtimeSeconds) || 0;
      if (score > best) {
        best = score;
        keeperIndex = index;
      }
    });
    const keeper = Object.assign({}, list[keeperIndex]);
    members.forEach((index) => {
      const loser = list[index];
      if (loser && loser.id) idMap[String(loser.id)] = String(keeper.id);
      if (index === keeperIndex || !loser) return;
      ["appId", "launchUrl", "cover", "notes", "status", "lastPlayed", "addedAt"].forEach((field) => {
        if (!keeper[field] && loser[field]) keeper[field] = loser[field];
      });
      keeper.playtimeSeconds = Math.max(Number(keeper.playtimeSeconds) || 0, Number(loser.playtimeSeconds) || 0);
      keeper.favorite = !!(keeper.favorite || loser.favorite);
      keeper.pinned = !!(keeper.pinned || loser.pinned);
      keeper.hasCover = !!(keeper.hasCover || loser.hasCover);
    });
    kept.push(keeper);
  });
  return { games: kept, idMap };
}

function sanitizeGameForCloud(game) {
  if (!game || !game.id || !game.name) return null;
  return {
    id: String(game.id),
    name: String(game.name).slice(0, 200),
    platform: String(game.platform || "manual").slice(0, 32),
    appId: String(game.appId || "").slice(0, 32),
    exePath: "",
    installDir: "",
    exeNames: arr(game.exeNames).map((name) => String(name).slice(0, 48)).filter(Boolean).slice(0, 16),
    launchUrl: String(game.launchUrl || "").slice(0, 512),
    cover: sanitizeCoverForCloud(game),
    hasCover: !!game.hasCover,
    coverSkip: !!game.coverSkip,
    status: String(game.status || "backlog").slice(0, 32),
    rating: Math.max(0, Math.min(5, Math.floor(Number(game.rating) || 0))),
    notes: String(game.notes == null ? "" : game.notes).slice(0, 8000),
    tags: arr(game.tags).map((tag) => String(tag).slice(0, 48)).filter(Boolean).slice(0, 32),
    favorite: !!game.favorite,
    pinned: !!game.pinned,
    hidden: !!game.hidden,
    playtimeSeconds: Math.max(0, Math.floor(Number(game.playtimeSeconds) || 0)),
    lastPlayed: game.lastPlayed ? String(game.lastPlayed) : null,
    addedAt: game.addedAt ? String(game.addedAt) : null,
    goalHours: game.goalHours == null || game.goalHours === "" ? null : Number(game.goalHours)
  };
}

function sanitizeStatsForCloud(stats) {
  if (!stats || typeof stats !== "object") return null;
  const days = {};
  const srcDays = stats.days && typeof stats.days === "object" ? stats.days : {};
  Object.keys(srcDays).slice(0, 400).forEach((key) => {
    days[String(key).slice(0, 16)] = Math.max(0, Math.floor(Number(srcDays[key]) || 0));
  });
  return {
    dayKey: String(stats.dayKey || "").slice(0, 16),
    todaySeconds: Math.max(0, Math.floor(Number(stats.todaySeconds) || 0)),
    weekSeconds: Math.max(0, Math.floor(Number(stats.weekSeconds) || 0)),
    totalSeconds: Math.max(0, Math.floor(Number(stats.totalSeconds) || 0)),
    streak: Math.max(0, Math.floor(Number(stats.streak) || 0)),
    bestStreak: Math.max(0, Math.floor(Number(stats.bestStreak) || 0)),
    sessionCount: Math.max(0, Math.floor(Number(stats.sessionCount) || 0)),
    days,
    updatedAt: stats.updatedAt ? String(stats.updatedAt).slice(0, 64) : null
  };
}

function sanitizeSettingsForCloud(settings, snap) {
  const src = settings || {};
  const trackers = (snap && snap.trackers) || {};
  const out = {
    theme: String(src.theme || (snap && snap.theme) || "ink").slice(0, 32),
    ignored: arr(src.ignored).map((name) => String(name).toLowerCase()).filter(Boolean).slice(0, 500)
  };
  ["goals", "missions", "achievements", "records", "counters", "dismissed"].forEach((key) => {
    const fromSettings = arr(src[key]);
    const fromTrackers = arr(trackers[key]);
    out[key] = (fromSettings.length ? fromSettings : fromTrackers).slice(0, 500);
  });
  const stats = sanitizeStatsForCloud(src.stats || (snap && snap.stats));
  if (stats) out.stats = stats;
  return out;
}

async function buildLibraryCloudPayload() {
  // Prefer raw export so sessions + settings match library.json; fall back to live snapshot.
  let raw = null;
  try {
    const res = await withBusy(() => fetch("/api/export"));
    if (res.ok) raw = await res.json();
  } catch (_) {}
  if (!raw || !arr(raw.games).length) {
    raw = {
      games: games(),
      sessions: sessions(),
      settings: {
        theme: (ui.snap && ui.snap.theme) || ui.theme || "ink",
        ignored: [],
        goals: ((ui.snap && ui.snap.trackers) || {}).goals || [],
        missions: ((ui.snap && ui.snap.trackers) || {}).missions || [],
        achievements: ((ui.snap && ui.snap.trackers) || {}).achievements || [],
        records: ((ui.snap && ui.snap.trackers) || {}).records || [],
        counters: ((ui.snap && ui.snap.trackers) || {}).counters || [],
        dismissed: ((ui.snap && ui.snap.trackers) || {}).dismissed || [],
        stats: (ui.snap && ui.snap.stats) || null
      }
    };
  }
  const sanitizedGames = [];
  const knownIds = Object.create(null);
  arr(raw.games).forEach((game) => {
    const row = sanitizeGameForCloud(game);
    if (!row || knownIds[row.id]) return;
    knownIds[row.id] = true;
    sanitizedGames.push(row);
  });
  const collapsed = collapseCloudGames(sanitizedGames);
  const cloudGames = collapsed.games;
  const idMap = collapsed.idMap || {};
  const known = Object.create(null);
  cloudGames.forEach((game) => { if (game && game.id) known[String(game.id)] = true; });
  const cloudSessions = [];
  const seenSessions = Object.create(null);
  arr(raw.sessions).forEach((session) => {
    if (!session || !session.id || !session.gameId) return;
    const mapped = idMap[String(session.gameId)] || String(session.gameId);
    session = Object.assign({}, session, { gameId: mapped });
    if (!known[String(session.gameId)]) return;
    const id = String(session.id);
    if (seenSessions[id]) return;
    seenSessions[id] = true;
    const row = {
      id,
      gameId: String(session.gameId),
      startedAt: String(session.startedAt || ""),
      endedAt: session.endedAt ? String(session.endedAt) : null,
      seconds: Math.max(0, Math.floor(Number(session.seconds) || 0)),
      source: String(session.source || "manual").slice(0, 32)
    };
    const seed = Math.max(0, Math.floor(Number(session.seedSeconds) || 0));
    if (seed > 0) row.seedSeconds = Math.min(seed, row.seconds);
    const folded = Math.max(0, Math.floor(Number(session.foldedSeconds) || 0));
    if (folded > 0) row.foldedSeconds = folded;
    cloudSessions.push(row);
  });
  return {
    version: 1,
    games: cloudGames.slice(0, 2000),
    sessions: cloudSessions.slice(0, 20000),
    settings: sanitizeSettingsForCloud(raw.settings, ui.snap)
  };
}

let rankPlaytimeAligning = false;

async function maybeAlignRankPlaytime() {
  if (!ui.online.token || !ui.snap || rankPlaytimeAligning) return;
  const rows = onlineBoardRows("hours");
  const self = rows.find((row) => row && row.isSelf);
  if (!self) return;
  const local = Math.max(0, Math.floor(Number(totalSeconds()) || 0));
  const remote = Math.max(0, Math.floor(Number(self.totalSeconds != null ? self.totalSeconds : self.value) || 0));
  if (Math.abs(local - remote) < 2) return;
  rankPlaytimeAligning = true;
  try {
    await onlineApi("/api/me/playtime", {
      method: "PUT",
      quiet: true,
      body: { games: playtimePayload() }
    });
    const data = await onlineApi(
      "/api/online/bundle?parts=leaderboard&scope=" + encodeURIComponent(ui.onlineScope || "global") +
      "&kind=hours&limit=50",
      { quiet: true }
    );
    if (data) applyOnlineBundle(data);
    paintOnlineIfVisible(false);
  } catch (_) {
    // Ranks stay on the last cloud total if playtime sync is unavailable.
  } finally {
    rankPlaytimeAligning = false;
  }
}

async function syncPlaytimeOnline() {
  const gamesPayload = playtimePayload();
  const data = await onlineApi("/api/me/playtime", {
    method: "PUT",
    body: { games: gamesPayload }
  });
  // Playtime-only sync no longer bumps libraryRevision (full library push owns that).
  try {
    await onlineApi("/api/me/sync", {
      method: "PATCH",
      body: { deviceLabel: "Playlog desktop" }
    });
  } catch (_) {}
  ui.online.lastSyncAt = new Date().toISOString();
  await refreshOnline(true);
  return data;
}

function quickHash(text) {
  let hash = 2166136261;
  const str = String(text || "");
  for (let i = 0; i < str.length; i += 1) {
    hash ^= str.charCodeAt(i);
    hash = Math.imul(hash, 16777619);
  }
  return (hash >>> 0).toString(36);
}

/** Change detector for cloud library autosync (includes hours/notes/board; buckets live seconds). */
function cloudLibraryFingerprint(snap) {
  if (!snap) return "";
  const trackers = snap.trackers || {};
  const gamePart = arr(snap.games).map((game) => [
    game.id,
    game.name,
    game.platform || "",
    game.appId || "",
    game.status || "",
    game.favorite ? 1 : 0,
    game.pinned ? 1 : 0,
    game.hidden ? 1 : 0,
    game.rating || 0,
    Math.floor((Number(game.playtimeSeconds) || 0) / 30),
    game.lastPlayed || "",
    game.goalHours == null ? "" : game.goalHours,
    arr(game.tags).join(","),
    quickHash(game.notes || ""),
    sanitizeCoverForCloud(game)
  ].join("~")).join("|");
  const sessionPart = arr(snap.sessions).map((session) => [
    session.id,
    session.gameId,
    session.endedAt || "open",
    Math.floor((Number(session.seconds) || 0) / (session.endedAt ? 60 : 30)),
    session.source || ""
  ].join(":")).join(",");
  const boardPart = ["goals", "missions", "achievements", "records", "counters", "dismissed"].map((key) =>
    quickHash(JSON.stringify(arr(trackers[key])))
  ).join(".");
  return [snap.theme || "", gamePart, sessionPart, boardPart].join("§");
}

function libraryAutosyncEnabled() {
  if (!ui.online.token || !ui.online.user) return false;
  const prefs = ui.online.preferences;
  if (prefs && prefs.syncEnabled === false) return false;
  return true;
}

function libraryAutosyncStatusLabel() {
  if (!onlineSignedIn()) return "";
  if (ui.online.preferences && ui.online.preferences.syncEnabled === false) return t("Autosync off");
  if (ui.online.libraryAutosyncConflict) return t("Conflict — pull or force push");
  if (isOffline()) return t("Waiting for internet");
  if (ui.online.libraryAutosyncInFlight || ui.online.libraryAutosyncStatus === "syncing") return t("Autosyncing…");
  if (ui.online.libraryAutosyncStatus === "error") {
    return ui.online.libraryAutosyncError || t("Autosync failed");
  }
  if (ui.online.libraryDirty) return t("Pending autosync");
  if (ui.online.lastSyncAt || (ui.online.sync && ui.online.sync.lastSyncedAt)) return t("Autosync on");
  return t("Autosync ready");
}

function ensureLibraryAutosyncLoop() {
  if (libraryAutosyncPeriodTimer) return;
  libraryAutosyncPeriodTimer = setInterval(() => {
    if (!libraryAutosyncEnabled()) return;
    if (document.hidden) return;
    if (ui.snap && ui.snap.activeGameId) return;
    scheduleLibraryAutosync("period");
  }, LIBRARY_AUTOSYNC_PERIOD_MS);
}

function scheduleLibraryAutosync(reason) {
  if (!libraryAutosyncEnabled()) return;
  if (ui.online.libraryAutosyncPaused) return;
  // Stay quiet on conflicts until the user pulls or force-pushes (keeps revision LWW explicit).
  if (ui.online.libraryAutosyncConflict && reason !== "prefs-on") return;
  ui.online.libraryDirty = true;
  clearTimeout(libraryAutosyncTimer);
  const delay = reason === "period" || reason === "online-ready" || reason === "retry" || reason === "prefs-on"
    ? (reason === "retry" ? LIBRARY_AUTOSYNC_RETRY_MS : 400)
    : LIBRARY_AUTOSYNC_DEBOUNCE_MS;
  libraryAutosyncTimer = setTimeout(() => {
    runLibraryAutosync(reason || "change");
  }, delay);
}

async function runLibraryAutosync(reason) {
  if (!libraryAutosyncEnabled()) return null;
  // libraryDirty stays set; reconnecting refreshes Online, which schedules the push again.
  if (isOffline()) return null;
  if (ui.online.libraryAutosyncPaused) return null;
  if (ui.online.libraryAutosyncConflict) return null;
  if (ui.online.libraryRestorePending) return null;
  if (!(await ensureLibraryRevisionReady())) {
    scheduleLibraryAutosync("retry");
    return null;
  }
  if (ui.online.libraryAutosyncInFlight || ui.onlineBusy) {
    scheduleLibraryAutosync("retry");
    return null;
  }
  const fp = cloudLibraryFingerprint(ui.snap);
  if (fp && fp === ui.online.librarySyncedFp) {
    ui.online.libraryDirty = false;
    return null;
  }

  ui.online.libraryAutosyncInFlight = true;
  ui.online.libraryAutosyncStatus = "syncing";
  if (ui.view === "online" && ui.onlineTab === "account") paintOnlineIfVisible(false);
  try {
    const data = await pushLibraryOnline(false, { quiet: true });
    ui.online.librarySyncedFp = fp || cloudLibraryFingerprint(ui.snap);
    ui.online.libraryCloudFp = ui.online.librarySyncedFp;
    ui.online.libraryDirty = false;
    ui.online.libraryAutosyncConflict = false;
    ui.online.libraryConflictToasted = false;
    ui.online.libraryAutosyncStatus = "ok";
    ui.online.libraryAutosyncError = "";
    if (ui.view === "online" && ui.onlineTab === "account") paintOnlineIfVisible(false);
    return data;
  } catch (error) {
    if (error && error.conflict) {
      ui.online.libraryAutosyncConflict = true;
      ui.online.libraryAutosyncStatus = "conflict";
      ui.online.libraryAutosyncError = t("Conflict — pull or force push");
      if (!ui.online.libraryConflictToasted) {
        ui.online.libraryConflictToasted = true;
        promptLibraryConflict(error);
      }
    } else {
      ui.online.libraryAutosyncStatus = "error";
      ui.online.libraryAutosyncError = (error && error.message) || t("Autosync failed");
      scheduleLibraryAutosync("retry");
    }
    if (ui.view === "online" && ui.onlineTab === "account") paintOnlineIfVisible(false);
    return null;
  } finally {
    ui.online.libraryAutosyncInFlight = false;
  }
}

async function markLibrarySyncedLocally(syncMeta) {
  const fp = cloudLibraryFingerprint(ui.snap);
  ui.online.librarySyncedFp = fp;
  ui.online.libraryCloudFp = fp;
  ui.online.libraryDirty = false;
  ui.online.libraryAutosyncConflict = false;
  ui.online.libraryConflictToasted = false;
  ui.online.libraryAutosyncStatus = "ok";
  ui.online.libraryAutosyncError = "";
  if (syncMeta && syncMeta.libraryRevision != null) {
    rememberLibraryPushRevision(syncMeta.libraryRevision);
    await persistLibraryPushRevision(ui.online.libraryPushRevision);
  }
}

function snapshotLibraryPushRevision() {
  if (!ui.snap) return "";
  if (ui.snap.libraryPushRevision) return String(ui.snap.libraryPushRevision);
  return "";
}

function libraryRevisionValue(revision) {
  if (revision == null || revision === "") return "";
  return String(revision);
}

function newerLibraryRevision(a, b) {
  const left = libraryRevisionValue(a);
  const right = libraryRevisionValue(b);
  if (!left) return right;
  if (!right) return left;
  const ln = Number(left);
  const rn = Number(right);
  if (Number.isFinite(ln) && Number.isFinite(rn)) return rn > ln ? right : left;
  return left;
}

function currentLibraryPushRevision() {
  return newerLibraryRevision(ui.online.libraryPushRevision, snapshotLibraryPushRevision());
}

function rememberLibraryPushRevision(revision) {
  const kept = newerLibraryRevision(currentLibraryPushRevision(), revision);
  if (!kept) return "";
  ui.online.libraryPushRevision = kept;
  if (ui.snap) ui.snap.libraryPushRevision = kept;
  return kept;
}

async function persistLibraryPushRevision(revision) {
  const kept = rememberLibraryPushRevision(revision);
  if (!kept) return;
  try {
    const snap = await api("/api/library/sync-revision", {
      method: "POST",
      body: { libraryPushRevision: kept },
      quiet: true
    });
    if (snap && snap.games) apply(snap, false);
    else rememberLibraryPushRevision((snap && snap.libraryPushRevision) || kept);
  } catch (_) {
    rememberLibraryPushRevision(kept);
  }
}

function localLooksUnrestored() {
  const tracked = sessions().filter((session) => session && session.source !== "import" && (Number(session.seconds) || 0) > 0);
  const board = trackers();
  const boardCount = ["goals", "missions", "achievements", "records", "counters"]
    .reduce((sum, key) => sum + arr(board[key]).length, 0);
  return tracked.length === 0 && boardCount === 0;
}

function cloudLooksRicherThanLocal() {
  const sync = ui.online.sync || {};
  const cloudSessions = Math.max(0, Math.floor(Number(sync.sessionCount) || 0));
  const localSessions = sessions().length;
  if (cloudSessions > localSessions + 2) return true;
  const cloudHas = !!(sync.hasLibrary || (Number(sync.gameCount) || 0) > 0 || cloudSessions > 0);
  return cloudHas && localLooksUnrestored();
}

async function maybeRestoreCloudLibrary() {
  if (!libraryAutosyncEnabled()) return false;
  if (ui.online.libraryRestoreInFlight) return false;
  const localRev = currentLibraryPushRevision();
  if (localRev) {
    rememberLibraryPushRevision(localRev);
    ui.online.libraryRestorePending = false;
    return false;
  }
  const sync = ui.online.sync;
  if (!sync) return false;
  const cloudHas = !!(sync.hasLibrary || (Number(sync.gameCount) || 0) > 0 || (Number(sync.sessionCount) || 0) > 0);
  if (!cloudHas) {
    ui.online.libraryRestorePending = false;
    return false;
  }
  if (!cloudLooksRicherThanLocal()) {
    // Existing install after this update: keep the local library and remember the cloud revision.
    if (sync.libraryRevision != null) {
      rememberLibraryPushRevision(sync.libraryRevision);
      await persistLibraryPushRevision(ui.online.libraryPushRevision);
    }
    ui.online.libraryRestorePending = false;
    return false;
  }
  ui.online.libraryRestoreInFlight = true;
  ui.online.libraryRestorePending = true;
  ui.online.libraryAutosyncPaused = true;
  try {
    await pullLibraryOnline();
    toast(t("Restored library, records, and playtime from Online"));
    return true;
  } catch (error) {
    ui.online.libraryAutosyncConflict = true;
    ui.online.libraryAutosyncError = (error && error.message) || t("Could not restore cloud library");
    return false;
  } finally {
    ui.online.libraryRestoreInFlight = false;
    ui.online.libraryRestorePending = false;
    ui.online.libraryAutosyncPaused = false;
  }
}

async function ensureLibraryRevisionReady() {
  if (!libraryAutosyncEnabled()) return false;
  const localRev = currentLibraryPushRevision();
  if (localRev) {
    rememberLibraryPushRevision(localRev);
    ui.online.libraryRevisionReady = true;
    return true;
  }
  if (!ui.online.sync) {
    try {
      const data = await onlineApi("/api/me/library?meta=1", { quiet: true, timeoutMs: 20000 });
      if (data && data.sync) ui.online.sync = data.sync;
    } catch (_) {
      return false;
    }
  }
  if (!ui.online.sync) return false;
  await maybeRestoreCloudLibrary();
  ui.online.libraryRevisionReady = true;
  return true;
}

function libraryBaseRevision() {
  const localRev = currentLibraryPushRevision();
  if (localRev) return localRev;
  // Never adopt the server revision for a first PUT on a fresh install — that
  // would overwrite the cloud copy with an empty/local-only library.
  return "0";
}

function askLibraryConflict(revision) {
  return askDialog({
    title: t("Cloud library changed"),
    body: t("The Online library changed (rev {rev}). Pull the cloud copy onto this PC, or keep this PC and overwrite the cloud.", { rev: revision || "?" }),
    confirmLabel: t("Pull cloud"),
    altLabel: t("Keep this PC"),
    cancelLabel: t("Later")
  });
}

async function promptLibraryConflict(error) {
  const revision = error && error.data && error.data.sync && error.data.sync.libraryRevision;
  const choice = await askLibraryConflict(revision);
  if (choice === true) {
    try {
      await pullLibraryOnline();
      toast(t("Pulled the cloud library"));
    } catch (pullError) {
      toast((pullError && pullError.message) || t("Library pull failed"));
    }
    return;
  }
  if (choice === "alt") {
    try {
      const data = await pushLibraryOnline(true);
      toast(t("Kept this PC (rev {rev})", { rev: data && data.sync ? data.sync.libraryRevision : "?" }));
    } catch (pushError) {
      toast((pushError && pushError.message) || t("Force push failed"));
    }
  }
}

async function resolveLibraryRevisionConflict(error, opts) {
  const sync = error && error.data && error.data.sync;
  const serverRev = sync && sync.libraryRevision != null ? String(sync.libraryRevision) : "";
  const stored = currentLibraryPushRevision();
  if (sync) ui.online.sync = sync;
  const missingRevision = !stored || stored === "0";
  if (missingRevision && serverRev && serverRev !== "0") {
    await maybeRestoreCloudLibrary();
    const adopted = libraryBaseRevision();
    if (adopted && adopted !== "0") {
      return pushLibraryOnline(false, Object.assign({}, opts || {}, { noResolve: true }));
    }
    return null;
  }
  const localFp = cloudLibraryFingerprint(ui.snap);
  if (ui.online.librarySyncedFp && localFp && localFp === ui.online.librarySyncedFp) {
    await pullLibraryOnline();
    return { ok: true, sync: ui.online.sync, resolved: "pull" };
  }
  return null;
}

async function pushLibraryOnline(force, opts) {
  const quiet = !!(opts && opts.quiet);
  const library = await buildLibraryCloudPayload();
  const baseRevision = libraryBaseRevision();
  try {
    const data = await onlineApi("/api/me/library", {
      method: "PUT",
      timeoutMs: 60000,
      body: {
        baseRevision,
        force: !!force,
        deviceLabel: "Playlog desktop",
        syncPlaytime: true,
        library
      }
    });
    if (data && data.sync) ui.online.sync = data.sync;
    ui.online.lastSyncAt = new Date().toISOString();
    await markLibrarySyncedLocally(data && data.sync);
    if (!quiet) await refreshOnline(true);
    else paintOnlineIfVisible(false);
    return data;
  } catch (error) {
    if (error && error.status === 409 && error.data) {
      // Keep display meta from the server, but do not advance libraryPushRevision
      // until a pull, an unchanged snapshot, or an explicit keep-this-PC push.
      if (error.data.sync) ui.online.sync = error.data.sync;
      error.conflict = true;
      if (!force && !(opts && opts.noResolve)) {
        const resolved = await resolveLibraryRevisionConflict(error, opts);
        if (resolved) return resolved;
      }
    }
    throw error;
  }
}

async function pullLibraryOnline() {
  const data = await onlineApi("/api/me/library", { timeoutMs: 60000 });
  if (data && data.sync) ui.online.sync = data.sync;
  const library = data && data.library;
  if (!library || !arr(library.games).length) {
    throw new Error(t("No cloud library yet — push from a PC that has your games"));
  }
  const body = {
    mode: "cloud",
    games: library.games,
    sessions: arr(library.sessions),
    settings: library.settings || {}
  };
  ui.online.libraryAutosyncPaused = true;
  try {
    const snap = await api("/api/restore", { method: "POST", body, timeoutMs: 60000 });
    apply(snap, true);
    ui.online.lastSyncAt = new Date().toISOString();
    await markLibrarySyncedLocally(data.sync);
    await refreshOnline(true);
    return {
      sync: data.sync,
      restore: {
        added: snap && snap.added != null ? snap.added : 0,
        updated: snap && snap.updated != null ? snap.updated : 0,
        merged: snap && snap.merged != null ? snap.merged : 0,
        deduped: snap && snap.deduped != null ? snap.deduped : 0,
        duplicatesRemaining: snap && snap.duplicatesRemaining != null ? snap.duplicatesRemaining : 0,
        sessionsAdded: snap && snap.sessionsAdded != null ? snap.sessionsAdded : 0
      },
      snap
    };
  } finally {
    ui.online.libraryAutosyncPaused = false;
  }
}

function themeStats() {
  const weeks = weeklyUnlocks();
  return {
    hours: totalSeconds() / 3600,
    completed: games().filter((game) => !game.hidden && game.status === "completed").length,
    streak: bestStreak(),
    weekGoal: weeks.goal,
    spread: weeks.spread
  };
}
function themeOpen(theme, stats) {
  if (!theme) return false;
  if (!theme.test) return true;
  if (!ui.snap) return false;
  return !!theme.test(stats || themeStats());
}
function paintThemes() {
  const box = document.getElementById("themes");
  if (!box) return;
  const stats = themeStats();
  const locked = THEMES.filter((theme) => !themeOpen(theme, stats)).length;
  const existing = box.querySelectorAll("[data-theme]");
  if (existing.length === THEMES.length) {
    THEMES.forEach((theme, index) => {
      const button = existing[index];
      const open = themeOpen(theme, stats);
      const title = open ? t(theme.name) : t("{name} — {need}", { name: t(theme.name), need: t(theme.need) });
      button.classList.toggle("on", ui.theme === theme.id);
      button.classList.toggle("locked", !open);
      button.classList.toggle("fade", !!theme.fade);
      if (button.title !== title) {
        button.title = title;
        button.setAttribute("aria-label", title);
      }
    });
  } else {
    box.innerHTML = THEMES.map((theme) => {
      const open = themeOpen(theme, stats);
      const title = open ? t(theme.name) : t("{name} — {need}", { name: t(theme.name), need: t(theme.need) });
      return `<button type="button" data-act="theme" data-theme="${esc(theme.id)}" class="${ui.theme === theme.id ? "on" : ""}${open ? "" : " locked"}${theme.fade ? " fade" : ""}" title="${esc(title)}" aria-label="${esc(title)}"></button>`;
    }).join("");
  }
  box.title = locked ? t("{n} themes still locked", { n: locked }) : t("All themes unlocked");
}
let seenUnlocks = null;
function noteUnlocks() {
  if (!ui.snap) return;
  const stats = themeStats();
  const open = THEMES.filter((theme) => themeOpen(theme, stats)).map((theme) => theme.id);
  if (seenUnlocks) {
    open.filter((id) => seenUnlocks.indexOf(id) < 0).forEach((id) => {
      const theme = THEMES.find((item) => item.id === id);
      if (theme && theme.need) toast(t("{name} theme unlocked", { name: t(theme.name) }));
    });
  }
  seenUnlocks = open;
}

function hostChromeColor(value, fallback) {
  const raw = String(value || "").trim();
  if (/^#[0-9a-fA-F]{6}$/.test(raw)) return raw;
  const rgb = raw.match(/^rgba?\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)/i);
  if (!rgb) return fallback;
  return "#" + [rgb[1], rgb[2], rgb[3]].map((part) => Number(part).toString(16).padStart(2, "0")).join("");
}

function syncHostChrome() {
  const style = getComputedStyle(document.documentElement);
  const bg = hostChromeColor(style.getPropertyValue("--bg"), "#060a18");
  const text = hostChromeColor(style.getPropertyValue("--text"), "#eef3ff");
  const dark = (style.colorScheme || "dark").indexOf("light") < 0;
  document.documentElement.style.background = bg;
  const payload = { type: "chrome", dark: dark, bg: bg, text: text };
  try {
    if (window.chrome && window.chrome.webview && typeof window.chrome.webview.postMessage === "function") {
      window.chrome.webview.postMessage(payload);
    }
  } catch (_) {}
}

function applyTheme(name) {
  const match = THEMES.find((theme) => theme.id === name);
  const theme = match && themeOpen(match) ? match.id : "ink";
  const same = ui.theme === theme && document.documentElement.dataset.theme === theme;
  ui.theme = theme;
  document.documentElement.dataset.theme = theme;
  localStorage.setItem("playlog-theme", theme);
  if (!same) paintThemes();
  syncHostChrome();
}
applyTheme(localStorage.getItem("playlog-theme") || "ink");

let lastSnapCacheFp = "";
function cacheSnapshot(snap) {
  if (!snap || !snap.games) return;
  const fp = structureFingerprint(snap) + "|" + (snap.activeGameId || "") + "|" + arr(snap.closedProcessGameIds).join(",");
  if (fp && fp === lastSnapCacheFp) return;
  try {
    localStorage.setItem(SNAP_CACHE_KEY, JSON.stringify({ at: Date.now(), snap }));
    lastSnapCacheFp = fp;
  } catch (_) {
    try { localStorage.removeItem(SNAP_CACHE_KEY); } catch (__) {}
  }
}

function loadCachedSnapshot() {
  try {
    const raw = JSON.parse(localStorage.getItem(SNAP_CACHE_KEY) || "null");
    if (!raw || !raw.snap || !Array.isArray(raw.snap.games)) return null;
    return raw.snap;
  } catch (_) {
    return null;
  }
}

function apply(snap, force) {
  if (!snap || !snap.games) return;
  snap.games = arr(snap.games).map((game) => ({ ...game, tags: arr(game.tags), exeNames: arr(game.exeNames) }));
  snap.sessions = arr(snap.sessions);
  // Keep client-ahead open clocks so a 4s poll does not rewind the 1s live timer.
  const prevOpen = Object.create(null);
  if (ui.snap) {
    arr(ui.snap.sessions).forEach((session) => {
      if (!session || session.endedAt || session.source !== "auto") return;
      prevOpen[String(session.id)] = Math.max(0, Math.floor(Number(session.seconds) || 0));
    });
  }
  arr(snap.sessions).forEach((session) => {
    if (!session || session.endedAt || session.source !== "auto") return;
    const prior = prevOpen[String(session.id)];
    if (prior == null) return;
    const server = Math.max(0, Math.floor(Number(session.seconds) || 0));
    if (prior <= server) return;
    const delta = prior - server;
    session.seconds = prior;
    const game = arr(snap.games).find((item) => item && String(item.id) === String(session.gameId));
    if (game) game.playtimeSeconds = Math.max(0, Math.floor(Number(game.playtimeSeconds) || 0) + delta);
  });
  const nextFp = structureFingerprint(snap);
  const sameStructure = !force && nextFp && nextFp === ui.structFp;
  const cloudFp = cloudLibraryFingerprint(snap);
  const cloudChanged = !!(cloudFp && cloudFp !== ui.online.libraryCloudFp);
  ui.snap = snap;
  // A snapshot poll that started before Keep this PC can still carry the old
  // revision. Never rewind a newer in-memory revision from that stale copy.
  const keptRev = newerLibraryRevision(ui.online.libraryPushRevision, snap.libraryPushRevision);
  if (keptRev) {
    ui.online.libraryPushRevision = keptRev;
    snap.libraryPushRevision = keptRev;
  }
  ui.liveAnchorAt = Date.now();
  rebuildGameIndex();
  ui.offline = false;
  if (ui.discordHold !== null && ui.discordHold !== undefined) {
    if (!snap.discord) snap.discord = {};
    if (!!snap.discord.enabled === !!ui.discordHold) ui.discordHold = null;
    else snap.discord.enabled = !!ui.discordHold;
  }
  if (ui.themeHold) {
    if (snap.theme === ui.themeHold) ui.themeHold = "";
    else snap.theme = ui.themeHold;
    paintThemes();
  } else if (snap.theme && snap.theme !== ui.theme) {
    applyTheme(snap.theme);
  } else if (!sameStructure) {
    paintThemes();
  }
  if (cloudChanged) ui.online.libraryCloudFp = cloudFp;
  if (sameStructure) {
    // Live clocks / week totals only — skip full HTML rebuilds on quiet polls.
    patchLive();
    syncDrawer(false);
    syncLiveActivity(false);
    if (cloudChanged && !ui.online.libraryAutosyncPaused && !(ui.snap && ui.snap.activeGameId)) scheduleLibraryAutosync("hours");
    cacheSnapshot(snap);
    return;
  }
  ui.structFp = nextFp;
  noteUnlocks();
  warmLibraryCovers();
  render(!!force);
  syncLiveActivity(false);
  if (cloudChanged && !ui.online.libraryAutosyncPaused && !(ui.snap && ui.snap.activeGameId)) scheduleLibraryAutosync("change");
  cacheSnapshot(snap);
}

function snapshotPollMs() {
  if (document.hidden) return 20000;
  if (typeof document.hasFocus === "function" && !document.hasFocus()) return 12000;
  if (ui.snap && ui.snap.activeGameId) return 10000;
  return 8000;
}

let snapshotPollTimer = 0;
function scheduleSnapshotPoll() {
  clearTimeout(snapshotPollTimer);
  snapshotPollTimer = setTimeout(() => {
    Promise.resolve(refresh()).finally(scheduleSnapshotPoll);
  }, snapshotPollMs());
}

async function refresh() {
  if (inflight || ui.exiting || snapshotInFlight || document.hidden) return;
  snapshotInFlight = true;
  const showBar = firstSnapshotBusy;
  if (showBar) {
    firstSnapshotBusy = false;
    showBusy();
  }
  try {
    const headers = {};
    if (snapshotEtag) headers["If-None-Match"] = snapshotEtag;
    const snapCtrl = typeof AbortController !== "undefined" ? new AbortController() : null;
    const snapTimer = snapCtrl ? setTimeout(() => { try { snapCtrl.abort(); } catch (_) {} }, 30000) : 0;
    let res;
    try {
      res = await fetch("/api/snapshot", { headers, signal: snapCtrl ? snapCtrl.signal : undefined });
    } finally {
      if (snapTimer) clearTimeout(snapTimer);
    }
    if (res.status === 304) {
      ui.offline = false;
      setBanner("");
      markBootReady();
      // Keep Online "playing now" heartbeats warm without another full local snapshot.
      syncLiveActivity(false);
      return;
    }
    const text = await res.text();
    let snap = null;
    try { snap = text ? JSON.parse(text) : null; } catch (_) { snap = null; }
    if (!res.ok) throw new Error((snap && (snap.error || snap.message)) || res.statusText);
    const etag = res.headers.get("ETag");
    if (etag) snapshotEtag = etag;
    if (inflight || ui.exiting) return;
    apply(snap);
    setBanner("");
    markBootReady();
  } catch (error) {
    const timedOut = error && (error.name === "AbortError" || /abort/i.test(String(error.message || "")));
    if (!ui.snap) {
      setBanner(timedOut
        ? t("Playlog took too long to load. Retrying…")
        : t("Playlog stopped responding. Keep the Playlog window open."));
      clearTimeout(snapshotRetryTimer);
      snapshotRetryTimer = setTimeout(refresh, timedOut ? 800 : 400);
    } else if (timedOut) {
      clearTimeout(snapshotRetryTimer);
      snapshotRetryTimer = setTimeout(refresh, 800);
    }
  } finally {
    snapshotInFlight = false;
    if (showBar) hideBusy();
  }
}

async function mutate(path, opts) {
  inflight += 1;
  try {
    const snap = await api(path, Object.assign({ timeoutMs: 30000 }, opts || {}));
    // Mutations return a fresh snapshot; drop ETag so the next poll revalidates.
    snapshotEtag = "";
    apply(snap, true);
    return snap;
  } catch (error) {
    toast(error.message);
    return null;
  } finally {
    inflight -= 1;
  }
}

function mutateBackground(path, opts) {
  return mutate(path, Object.assign({}, opts || {}, { quiet: true })).catch(() => null);
}

function privacyValueOn(privacy, key) {
  if (!privacy) return false;
  if (key === "showLibrary") return !!privacy[key];
  return privacy[key] !== false;
}

function paintPrivacySwitches() {
  const privacy = Object.assign({}, ui.online.privacy || {}, ui.privacyHold || {});
  document.querySelectorAll('[data-act="online-privacy"]').forEach((el) => {
    const key = el.dataset.key;
    if (!key) return;
    const on = privacyValueOn(privacy, key);
    el.classList.toggle("on", on);
    el.setAttribute("aria-pressed", on ? "true" : "false");
  });
}

function toast(message) {
  const el = document.getElementById("toast");
  el.textContent = message;
  el.classList.add("show");
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => el.classList.remove("show"), 2400);
}

function closeAskDialog(result) {
  const layer = document.getElementById("ask");
  if (layer) layer.hidden = true;
  const alt = document.getElementById("ask-alt");
  if (alt) alt.hidden = true;
  const pending = askDialogState;
  askDialogState = null;
  if (pending) pending(result);
}

function askDialog(opts) {
  const options = opts || {};
  return new Promise((resolve) => {
    if (askDialogState) closeAskDialog(false);
    askDialogState = resolve;
    const layer = document.getElementById("ask");
    const title = document.getElementById("ask-title");
    const body = document.getElementById("ask-body");
    const ok = document.getElementById("ask-ok");
    const cancel = document.getElementById("ask-cancel");
    const alt = document.getElementById("ask-alt");
    if (!layer || !title || !body || !ok || !cancel) {
      askDialogState = null;
      resolve(false);
      return;
    }
    title.textContent = options.title || t("Playlog");
    body.textContent = options.body || "";
    ok.textContent = options.confirmLabel || t("OK");
    cancel.textContent = options.cancelLabel || t("Cancel");
    cancel.hidden = options.cancel === false;
    if (alt) {
      alt.hidden = !options.altLabel;
      alt.textContent = options.altLabel || "";
    }
    layer.hidden = false;
    ok.focus();
  });
}

function askConfirm(body, opts) {
  const options = opts || {};
  return askDialog({
    title: options.title || t("Playlog"),
    body: body,
    confirmLabel: options.confirmLabel || t("Continue"),
    cancelLabel: options.cancelLabel || t("Cancel"),
    cancel: true
  }).then((result) => result === true);
}
function setBanner(text) {
  const el = document.getElementById("banner");
  el.hidden = !text;
  el.textContent = text || "";
}

function hue(name) {
  let hash = 0;
  const text = name || "";
  for (let i = 0; i < text.length; i += 1) hash = (hash * 31 + text.charCodeAt(i)) >>> 0;
  return hash % 360;
}
function formatHours(seconds) {
  const total = Math.max(0, Number(seconds) || 0);
  const hours = total / 3600;
  if (total < 30) return t("0m");
  if (total < 3600) return t("{n}m", { n: Math.round(total / 60) });
  const shown = Math.round(hours * 10) / 10;
  return t("{n}h", { n: shown.toFixed(1).replace(/\.0$/, "") });
}
function importBaselineSeconds(gameId) {
  let best = null;
  sessions().forEach((session) => {
    if (!session || session.gameId !== gameId || session.source !== "import") return;
    const sec = Math.max(0, Math.floor(Number(session.seconds) || 0));
    if (best == null || sec > best) best = sec;
  });
  return best;
}
function steamCacheSeconds(game) {
  if (!game || game.platform !== "steam" || !game.appId) return null;
  if (game.steamPlaytimeSeconds != null && game.steamPlaytimeSeconds !== "") {
    const n = Number(game.steamPlaytimeSeconds);
    if (Number.isFinite(n)) return Math.max(0, Math.floor(n));
  }
  return importBaselineSeconds(game.id);
}
function displayPlaytimeSeconds(game) {
  if (!game) return 0;
  const steam = steamCacheSeconds(game);
  // Steam games show the signed-in Steam cache. A missing cache is not filled in.
  if (steam != null) return steam;
  return Math.max(0, Math.floor(Number(game.playtimeSeconds) || 0));
}
function formatHoursLong(seconds) {
  const total = Math.max(0, Math.floor(Number(seconds) || 0));
  const hours = Math.floor(total / 3600);
  const minutes = Math.floor((total % 3600) / 60);
  if (hours <= 0) return t("{n}m", { n: minutes });
  return t("{h}h {m}m", { h: hours, m: minutes });
}
function formatClock(seconds) {
  const total = Math.max(0, Math.floor(Number(seconds) || 0));
  const hours = Math.floor(total / 3600);
  const minutes = Math.floor((total % 3600) / 60);
  const secs = total % 60;
  const pad = (n) => String(n).padStart(2, "0");
  if (hours > 0) return hours + ":" + pad(minutes) + ":" + pad(secs);
  return minutes + ":" + pad(secs);
}
function formatWhen(iso) {
  if (!iso) return t("Never played");
  const date = new Date(iso);
  if (Number.isNaN(date.getTime())) return t("Never played");
  const now = new Date();
  const today = new Date(now.getFullYear(), now.getMonth(), now.getDate());
  const that = new Date(date.getFullYear(), date.getMonth(), date.getDate());
  const diff = Math.round((today - that) / 86400000);
  const time = date.toLocaleTimeString(uiLocale(), { hour: "numeric", minute: "2-digit" });
  if (diff <= 0) return t("Today {time}", { time: time });
  if (diff === 1) return t("Yesterday {time}", { time: time });
  if (diff < 7) return t("{n} days ago", { n: diff });
  return date.toLocaleDateString(uiLocale(), { month: "short", day: "numeric" });
}
function formatLastSeen(iso, live) {
  if (isPlayingLive(live) || isIdleLive(live)) return t("Last seen just now");
  if (!iso) return "";
  const date = new Date(iso);
  if (Number.isNaN(date.getTime())) return "";
  const ageMs = Date.now() - date.getTime();
  if (!isOffline() && ageMs >= 0 && ageMs < 2 * 60 * 1000) return t("Last seen just now");
  const now = new Date();
  const today = new Date(now.getFullYear(), now.getMonth(), now.getDate());
  const that = new Date(date.getFullYear(), date.getMonth(), date.getDate());
  const diff = Math.round((today - that) / 86400000);
  const time = date.toLocaleTimeString(uiLocale(), { hour: "numeric", minute: "2-digit" });
  if (diff <= 0) return t("Last seen today at {time}", { time: time });
  if (diff === 1) return t("Last seen yesterday at {time}", { time: time });
  if (diff < 7) return t("Last seen {n} days ago", { n: diff });
  return t("Last seen {date}", { date: date.toLocaleDateString(uiLocale(), { month: "short", day: "numeric" }) });
}
function onlineLastSeenHtml(item) {
  if (!item) return "";
  const label = formatLastSeen(item.lastSeenAt, item.live);
  return label ? `<p class="meta online-last-seen">${esc(label)}</p>` : "";
}
function dayKey(date) {
  return date.getFullYear() + "-" + (date.getMonth() + 1) + "-" + date.getDate();
}
function last7() {
  const days = [];
  const now = new Date();
  for (let i = 6; i >= 0; i -= 1) days.push(new Date(now.getFullYear(), now.getMonth(), now.getDate() - i));
  return days;
}
function savedStats() {
  return (ui.snap && ui.snap.stats) || null;
}
function statsSessionsIncomplete() {
  const stats = savedStats();
  if (!stats) return false;
  const saved = Math.max(0, Math.floor(Number(stats.sessionCount) || 0));
  return saved > 0 && sessions().length < saved;
}
/** Wall-clock length of an ended auto session; 0 when it cannot be known. */
function sessionSpanSeconds(session) {
  if (session.source !== "auto" || !session.endedAt || !session.startedAt) return 0;
  const span = Math.floor((new Date(session.endedAt) - new Date(session.startedAt)) / 1000);
  return span > 0 ? span : 0;
}
/** `seconds` drops once a launcher total covers the session. Add back what was folded into that total. */
function playedSeconds(session) {
  const seconds = Math.max(0, Number(session.seconds) || 0);
  const folded = Math.max(0, Number(session.foldedSeconds) || 0);
  if (!folded) return seconds;
  const span = sessionSpanSeconds(session);
  return span ? Math.max(seconds, Math.min(seconds + folded, span)) : seconds + folded;
}
/** Older libraries folded sessions without recording it; their clock times still prove the game was played. */
function playedAtLeast(session, minimum) {
  return playedSeconds(session) >= minimum || sessionSpanSeconds(session) >= minimum;
}
/** Local midnights of every day with at least a minute of play, including the far side of midnight. */
function playedDays() {
  const days = new Set();
  sessions().forEach((session) => {
    if (!session || session.source === "import" || !session.startedAt || !playedAtLeast(session, 60)) return;
    const began = new Date(session.startedAt);
    if (Number.isNaN(began.getTime())) return;
    const finished = began.getTime() + playedSeconds(session) * 1000;
    const day = new Date(began.getFullYear(), began.getMonth(), began.getDate());
    days.add(day.getTime());
    day.setDate(day.getDate() + 1);
    while (finished - day.getTime() >= 60000) {
      days.add(day.getTime());
      day.setDate(day.getDate() + 1);
    }
  });
  return days;
}
function liveSecondsOnDay(day) {
  const start = day.getTime();
  const end = start + 86400000;
  let total = 0;
  sessions().forEach((session) => {
    if (session.source === "import" || !session.startedAt) return;
    const began = new Date(session.startedAt).getTime();
    const finished = began + playedSeconds(session) * 1000;
    const overlap = Math.min(finished, end) - Math.max(began, start);
    if (overlap > 0) total += overlap / 1000;
  });
  return total;
}
function secondsOnDay(day) {
  const stats = savedStats();
  const key = dayKey(day);
  const today = dayKey(new Date());
  if (stats && stats.days && !statsSessionsIncomplete()) {
    let total = Math.max(0, Number(stats.days[key]) || 0);
    if (key === today) total = Math.max(total, liveSecondsOnDay(day), Math.max(0, Number(stats.todaySeconds) || 0));
    return total;
  }
  let total = liveSecondsOnDay(day);
  if (statsSessionsIncomplete() && stats && stats.days && stats.days[key] != null) {
    total = Math.max(total, Math.max(0, Number(stats.days[key]) || 0));
  } else if (stats && stats.dayKey === key && Number(stats.todaySeconds) > total && statsSessionsIncomplete()) {
    total = Number(stats.todaySeconds) || total;
  }
  return total;
}
function weekSeconds() {
  const stats = savedStats();
  if (stats && stats.dayKey === dayKey(new Date()) && !statsSessionsIncomplete()) {
    return Math.max(Math.max(0, Number(stats.weekSeconds) || 0), last7().reduce((sum, day) => sum + secondsOnDay(day), 0));
  }
  const live = last7().reduce((sum, day) => sum + secondsOnDay(day), 0);
  if (statsSessionsIncomplete() && stats && stats.dayKey === dayKey(new Date())) {
    return Math.max(live, Math.max(0, Number(stats.weekSeconds) || 0));
  }
  return live;
}
function streak() {
  const stats = savedStats();
  const played = playedDays();
  let count = 0;
  const cursor = new Date();
  cursor.setHours(0, 0, 0, 0);
  const today = dayKey(cursor);
  const yesterdayDate = new Date(cursor);
  yesterdayDate.setDate(yesterdayDate.getDate() - 1);
  if (!played.has(cursor.getTime())) cursor.setDate(cursor.getDate() - 1);
  while (played.has(cursor.getTime())) {
    count += 1;
    cursor.setDate(cursor.getDate() - 1);
  }
  // Saved stats lag while a game is open, so they can only raise the count.
  if (stats && (stats.dayKey === today || (statsSessionsIncomplete() && stats.dayKey === dayKey(yesterdayDate)))) {
    count = Math.max(count, Math.max(0, Math.floor(Number(stats.streak) || 0)));
  }
  return count;
}
function totalSeconds() {
  return games().filter((game) => !game.hidden).reduce((sum, game) => sum + displayPlaytimeSeconds(game), 0);
}
function openSession(id) {
  return sessions().find((session) => session.gameId === id && session.source === "auto" && !session.endedAt) || null;
}
function dropWarmCover(img) {
  if (!img) return;
  try { img.src = ""; } catch (_) {}
}
function warmCover(url) {
  if (!url) return null;
  if (coverWarm.has(url)) {
    const held = coverWarm.get(url);
    coverWarm.delete(url);
    coverWarm.set(url, held);
    return held;
  }
  while (coverWarm.size >= COVER_WARM_LIMIT) {
    const oldest = coverWarm.keys().next().value;
    dropWarmCover(coverWarm.get(oldest));
    coverWarm.delete(oldest);
  }
  const img = new Image();
  img.decoding = "async";
  img.src = url;
  coverWarm.set(url, img);
  return img;
}
function coverReady(url) {
  const img = url && coverWarm.get(url);
  return !!(img && img.complete && img.naturalWidth > 0);
}
function warmLibraryCovers() {
  const ids = new Set();
  const take = (game) => {
    if (!game || !game.cover || ids.has(game.id)) return;
    ids.add(game.id);
    warmCover(game.cover);
  };
  sortedGames(games().filter((game) => game && !game.hidden && game.lastPlayed), "recent").slice(0, 4).forEach(take);
  (ui.queue || []).slice(0, 3).forEach((id) => take(gameById(id)));
  take(selected());
  if (ui.snap && ui.snap.activeGameId) take(gameById(ui.snap.activeGameId));
  if (ui.coverHits && arr(ui.coverHits.matches).length) {
    ui.coverHits.matches.slice(0, 8).forEach((hit) => {
      if (hit && hit.image) warmCover(hit.image);
    });
  }
}
function coverHtml(name, cover, tiny, defer) {
  const letter = esc((name || "?").trim().charAt(0).toUpperCase() || "?");
  let image = "";
  if (cover) {
    const ready = !defer && coverReady(cover);
    const src = defer ? ` data-cover="${esc(cover)}"` : ` src="${esc(cover)}"`;
    image = `<img alt=""${src} loading="lazy" decoding="async"${ready ? ' class="ready"' : ""} onload="this.classList.add('ready')" onerror="playlogCoverFailed(this)" />`;
  }
  return `<div class="cover${tiny ? " tiny" : ""}${cover ? " has-cover" : ""}" style="--hue:${hue(name)}"><span>${letter}</span>${image}</div>`;
}

function notInstalled(game) {
  if (!game || game.platform === "manual") return false;
  return !(game.exeExists || game.installExists);
}
function visibleGames() {
  const query = ui.query.trim().toLowerCase();
  return games().filter((game) => {
    if (game.hidden && !ui.showHidden) return false;
    if (ui.onlyFav && !game.favorite) return false;
    if (ui.onlyOff && !notInstalled(game)) return false;
    if (ui.status !== "all" && game.status !== ui.status) return false;
    if (ui.platform !== "all" && game.platform !== ui.platform) return false;
    if (!query) return true;
    const blob = [game.name, game.platform, game.appId, ...(game.tags || []), game.notes || ""].join(" ").toLowerCase();
    return blob.includes(query);
  });
}
function lastPlayedTime(game) {
  const time = game.lastPlayed ? new Date(game.lastPlayed).getTime() : 0;
  return Number.isFinite(time) ? time : 0;
}
function sortedGames(list, mode = ui.sort) {
  const copy = list.slice();
  const recent = lastPlayedTime;
  const byName = (a, b) => String(a.name || "").localeCompare(String(b.name || ""), uiLocale(), { sensitivity: "base", numeric: true });
  copy.sort((a, b) => {
    const pin = (b.pinned ? 1 : 0) - (a.pinned ? 1 : 0);
    if (pin) return pin;
    if (mode === "name") return byName(a, b);
    if (mode === "playtime") return displayPlaytimeSeconds(b) - displayPlaytimeSeconds(a) || byName(a, b);
    if (mode === "rating") return (b.rating || 0) - (a.rating || 0) || byName(a, b);
    if (mode === "added") return new Date(b.addedAt || 0) - new Date(a.addedAt || 0);
    return recent(b) - recent(a) || displayPlaytimeSeconds(b) - displayPlaytimeSeconds(a) || byName(a, b);
  });
  return copy;
}

function closedProcessWarningIds() {
  const result = new Set();
  if (!ui.snap) return result;
  const closed = new Set(arr(ui.snap.closedProcessGameIds).map(String));
  if (!closed.size) return result;
  sessions().forEach((session) => {
    if (session && session.source === "auto" && !session.endedAt && closed.has(String(session.gameId))) {
      result.add(String(session.gameId));
    }
  });
  return result;
}
function hasClosedProcessWarning(game) {
  if (!game || !ui.snap || game.hidden) return false;
  const id = String(game.id);
  if (!arr(ui.snap.closedProcessGameIds).some((item) => String(item) === id)) return false;
  return sessions().some((session) => session && String(session.gameId) === id && session.source === "auto" && !session.endedAt);
}
function closedProcessWarningHtml(game, detailed = false) {
  if (!hasClosedProcessWarning(game)) return "";
  const text = detailed
    ? t("Playlog still has an open tracking session for this game, but its process is closed.")
    : t("Tracking session still open, but the game is closed");
  return `<span class="closed-process-warning${detailed ? " detailed" : ""}">${esc(text)}</span>`;
}
function closedProcessSummaryHtml() {
  const warningIds = closedProcessWarningIds();
  const affected = warningIds.size ? games().filter((game) => game && !game.hidden && warningIds.has(String(game.id))) : [];
  if (!affected.length) return "";
  return `<details class="panel closed-process-summary">
    <summary>${esc(t("Open tracking sessions after the game closed: {n}", { n: affected.length }))}</summary>
    <p class="muted">${esc(t("Open a game to review its sessions."))}</p>
    <div class="closed-process-list">${affected.map((game) => `<button type="button" class="ghost" data-act="open" data-id="${esc(game.id)}">${esc(game.name)}</button>`).join("")}</div>
  </details>`;
}

function bestStreak() {
  const stats = savedStats();
  let best = streak();
  let run = 0;
  let prev = null;
  [...playedDays()].sort((a, b) => a - b).forEach((time) => {
    run = prev != null && Math.round((time - prev) / 86400000) === 1 ? run + 1 : 1;
    if (run > best) best = run;
    prev = time;
  });
  return Math.max(best, Math.max(0, Math.floor(Number(stats && stats.bestStreak) || 0)));
}
function trackers() {
  const empty = { goals: [], missions: [], achievements: [], records: [], counters: [] };
  if (!ui.snap || !ui.snap.trackers) return empty;
  const source = ui.snap.trackers;
  empty.goals = arr(source.goals);
  empty.missions = arr(source.missions);
  empty.achievements = arr(source.achievements);
  empty.records = arr(source.records);
  empty.counters = arr(source.counters);
  return empty;
}
function trackedSessions() {
  return sessions().filter((session) => session.source !== "import");
}
function gameName(id) {
  const game = id && gameById(id);
  return game ? game.name : "";
}
function gameSelect(id) {
  const options = games().slice().sort((a, b) => a.name.localeCompare(b.name)).map((game) => (
    `<option value="${esc(game.id)}">${esc(game.name)}</option>`
  )).join("");
  return `<select id="${id}"><option value="">${esc(t("No game"))}</option>${options}</select>`;
}
function matchesQuery(text) {
  const query = ui.query.trim().toLowerCase();
  if (!query) return true;
  return String(text || "").toLowerCase().indexOf(query) >= 0;
}

function viewKey(viewName) {
  const view = viewName || ui.view;
  const lang = currentLang();
  if (view === "add") return lang + "|add";
  if (view === "feedback") return lang + "|feedback";
  if (view === "settings") return lang + "|settings|" + games().filter((game) => !game.cover).length;
  if (view === "online") {
    const o = ui.online;
    const privacy = o.privacy || {};
    // Structure only — live clocks tick via patchOnlineLive, not full rebuilds.
    const liveFp = arr(o.live).map((item) => [
      item.isSelf ? 1 : 0,
      item.user && item.user.username || "",
      item.gameKey || "",
      item.detail || ""
    ].join("~")).join(",");
    const friendsFp = arr(o.friends).map((item) => [
      item.id || "",
      item.user && item.user.username || "",
      item.user && item.user.displayName || "",
      item.user && item.user.avatarUrl || "",
      item.live && item.live.gameKey || "",
      item.live && item.live.status || "",
      item.live && item.live.detail || "",
      item.lastSeenAt || "",
      item.appVersion || "",
      item.playtime && item.playtime.totalSeconds || 0,
      item.playtime && item.playtime.gameCount || 0
    ].join("~")).join(",");
    return [
      lang,
      "online",
      isOffline() ? 1 : 0,
      ui.onlineTab,
      ui.onlineScope,
      ui.onlineBoard || "hours",
      ui.onlineAuthMode,
      ui.onlineError || "",
      o.token ? 1 : 0,
      o.user && o.user.id || "",
      o.profile && o.profile.username || "",
      o.profile && o.profile.displayName || "",
      o.profile && o.profile.bio || "",
      o.profile && o.profile.avatarUrl || "",
      o.profile && o.profile.discordUrl || "",
      o.profile && o.profile.steamUrl || "",
      ui.onlineFriendStatus || "all",
      ui.onlineFriendCompare || "hours",
      ui.snap && ui.snap.activeGameDetail || "",
      ui.snap && ui.snap.steamId || "",
      ui.snap && ui.snap.discord && ui.snap.discord.userId || "",
      o.friends.length,
      o.friendsLoaded ? 1 : 0,
      arr(o.steamKnown).map((user) => [user.username || "", user.displayName || "", user.avatarUrl || ""].join("~")).join(","),
      friendsFp,
      arr(o.pending).map((item) => [
        item.id || "",
        item.direction || "",
        item.user && item.user.username || "",
        item.user && item.user.displayName || "",
        item.user && item.user.avatarUrl || ""
      ].join("~")).join(","),
      arr(o.ofFriends).map((user) => [user.username || "", user.displayName || "", user.avatarUrl || ""].join("~")).join(","),
      o.friendSearchQuery || "",
      o.friendSearchStatus || "",
      arr(o.friendSearchResults).map((user) => [user.username || "", user.displayName || "", user.relation || ""].join("~")).join(","),
      o.leaderboard.length,
      Object.keys(o.leaderboards || {}).join(","),
      o.feed.length,
      liveFp,
      o.lookedUp && o.lookedUp.profile && o.lookedUp.profile.username || "",
      o.lookedUp && o.lookedUp.lastSeenAt || "",
      o.lastSyncAt || "",
      o.sync && o.sync.libraryRevision || "",
      o.preferences && o.preferences.syncEnabled === false ? 0 : 1,
      // Autosync status only affects Account chrome — keep other Online tabs stable.
      ui.onlineTab === "account" ? (o.libraryAutosyncStatus || "") : "",
      o.libraryAutosyncConflict ? 1 : 0,
      ui.onlineTab === "account" && o.libraryDirty ? 1 : 0,
      ui.onlineTab === "account" && o.libraryAutosyncInFlight ? 1 : 0,
      privacy.showPlaytime ? 1 : 0,
      privacy.showLibrary ? 1 : 0,
      privacy.showActivity ? 1 : 0,
      privacy.showOnLeaderboards ? 1 : 0,
      privacy.allowFriendRequests ? 1 : 0,
      privacy.showLinks === false ? 0 : 1
    ].join("|");
  }
  if (view === "board") {
    const pack = trackers();
    const blob = ["goals", "missions", "achievements", "records", "counters"].map((key) => (
      pack[key].map((item) => [item.id, item.done ? 1 : 0, item.progress, item.count, item.value, item.target, item.title].join("~")).join(",")
    )).join("|");
    const unlocks = weeklyUnlocks();
    const linked = games().filter((game) => game.goalHours).map((game) => game.id + ":" + game.goalHours + ":" + Math.floor((game.playtimeSeconds || 0) / 60)).join(",");
    return [lang, "board", ui.board, ui.query, blob, linked, weekStart(0).getTime(), unlocks.goal ? 1 : 0, unlocks.spread, bestStreak(), Math.floor(weekSeconds() / 60), games().map((game) => game.id + ":" + Math.floor((game.playtimeSeconds || 0) / 60) + ":" + game.status).join(",")].join("§");
  }
  if (view === "activity") {
    const ids = sessions().map((session) => session.id + ":" + (session.endedAt || "open")).join(",");
    return [lang, "activity", new Date().getFullYear(), ui.query, ids].join("|");
  }
  const list = sortedGames(visibleGames());
  const structural = list.map((game) => [
    game.id, game.name, game.status, game.favorite ? 1 : 0, game.pinned ? 1 : 0, game.hidden ? 1 : 0,
    game.rating || 0, game.cover || "", game.goalHours || "", (game.tags || []).join(","),
    game.exePath || "", game.installDir || "",
    game.steamPlaytimeSeconds == null ? "" : String(game.steamPlaytimeSeconds)
  ].join("~")).join("|");
  return [lang, "library", arr(ui.snap && ui.snap.closedProcessGameIds).join(","), [...closedProcessWarningIds()].join(","), ui.query, ui.status, ui.platform, ui.sort, ui.layout, ui.onlyFav ? 1 : 0, ui.onlyOff ? 1 : 0, ui.showHidden ? 1 : 0, structural].join("§");
}

function weekHtml() {
  const days = last7();
  const values = days.map(secondsOnDay);
  const max = Math.max(1, ...values);
  const scale = (value) => value > 0 ? Math.max(value / max, 0.14) : 0;
  const labels = [t("Sun"), t("Mon"), t("Tue"), t("Wed"), t("Thu"), t("Fri"), t("Sat")];
  const today = dayKey(new Date());
  return `<div class="bars">${days.map((day, index) => `
    <div class="bar${dayKey(day) === today ? " today" : ""}" data-day="${dayKey(day)}" title="${esc(formatHoursLong(values[index]))}">
      <span style="--v:${scale(values[index])}"></span>
      <i>${labels[day.getDay()]}</i>
    </div>`).join("")}</div>`;
}

function heatmapHtml() {
  const end = new Date();
  end.setHours(0, 0, 0, 0);
  const start = new Date(end);
  start.setDate(start.getDate() - (52 * 7 + end.getDay()));
  const totals = {};
  const stats = savedStats();
  if (stats && stats.days && !statsSessionsIncomplete()) {
    Object.keys(stats.days).forEach((key) => {
      totals[key] = Math.max(0, Number(stats.days[key]) || 0);
    });
  } else {
    sessions().forEach((session) => {
      if (!session || session.source === "import" || !session.startedAt) return;
      const began = new Date(session.startedAt);
      const finished = began.getTime() + playedSeconds(session) * 1000;
      const day = new Date(began.getFullYear(), began.getMonth(), began.getDate());
      while (day.getTime() < finished) {
        const key = dayKey(day);
        const from = Math.max(began.getTime(), day.getTime());
        day.setDate(day.getDate() + 1);
        totals[key] = (totals[key] || 0) + (Math.min(finished, day.getTime()) - from) / 1000;
      }
    });
  }
  const cells = [];
  const cursor = new Date(start);
  while (cursor <= end) {
    const key = dayKey(cursor);
    cells.push({ key, seconds: totals[key] || 0 });
    cursor.setDate(cursor.getDate() + 1);
  }
  const max = Math.max(1, ...cells.map((cell) => cell.seconds));
  return `<div class="heat">${cells.map((cell) => {
    const level = cell.seconds <= 0 ? 0 : Math.min(4, Math.ceil((cell.seconds / max) * 4));
    return `<i class="h${level}" title="${esc(cell.key)} · ${esc(formatHoursLong(cell.seconds))}"></i>`;
  }).join("")}</div>`;
}
function overviewHtml(note) {
  return `<section class="overview">
    <div class="overview-week"><div class="week-total" data-week-total>${esc(formatHoursLong(weekSeconds()))}</div><p>${esc(note)}</p></div>
    ${weekHtml()}
    <div class="heat-wrap"><p>${esc(t("Last year"))}</p>${heatmapHtml()}</div>
  </section>`;
}
function backlogPool() {
  return games().filter((game) => game && !game.hidden && game.status === "backlog");
}
function shuffleGames(list) {
  const copy = list.slice();
  for (let index = copy.length - 1; index > 0; index -= 1) {
    const swap = Math.floor(Math.random() * (index + 1));
    const item = copy[index];
    copy[index] = copy[swap];
    copy[swap] = item;
  }
  return copy;
}
function ensureQueue() {
  const pool = backlogPool();
  const ids = new Set(pool.map((game) => game.id));
  ui.queue = (ui.queue || []).filter((id) => ids.has(id));
  if (!ui.queue.length) ui.queue = shuffleGames(pool).slice(0, 6).map((game) => game.id);
}
function queueHtml() {
  ensureQueue();
  const current = gameById(ui.queue[0]);
  if (!current) return "";
  const later = ui.queue.slice(1, 3).map(gameById).filter(Boolean);
  return `<section class="queue">
    <div class="section-label">${esc(t("Up next from the backlog"))}</div>
    <div class="queue-body">
      ${coverHtml(current.name, current.cover, true)}
      <div class="queue-copy">
        <h2>${esc(current.name)}</h2>
        <p>${esc(formatHours(displayPlaytimeSeconds(current)))}${later.length ? esc(t(" · then {names}", { names: later.map((game) => game.name).join(", ") })) : ""}</p>
      </div>
      <div class="actions">
        <button type="button" class="primary" data-act="open" data-id="${esc(current.id)}">${esc(t("Open"))}</button>
        <button type="button" class="ghost" data-act="queue-next">${esc(t("Next"))}</button>
        <button type="button" class="ghost" data-act="queue-shuffle">${esc(t("Shuffle"))}</button>
      </div>
    </div>
  </section>`;
}

function libraryHtml() {
  const owned = games().filter((game) => !game.hidden || ui.showHidden);
  if (!ui.snap) return `<p class="muted">${esc(t("Loading library…"))}</p>`;
  if (owned.length === 0) {
    return `<div class="empty">
      <h2>${esc(t("Nothing on the shelf yet."))}</h2>
      <p>${esc(t("Scan Steam, Epic, GOG, Riot, and Xbox folders, or add a game by name, App ID, or exe."))}</p>
      <div class="actions">
        <button type="button" class="primary" data-act="goto-scan">${esc(t("Scan this PC"))}</button>
        <button type="button" class="ghost" data-act="find-missing-games" ${ui.missingGamesBusy ? "disabled" : ""}>${ui.missingGamesBusy ? t("Searching…") : t("Search for missing games")}</button>
      </div>
    </div>`;
  }
  const list = sortedGames(visibleGames());
  const platforms = [...new Set(games().map((game) => game.platform))].sort();
  const showContinue = !ui.query && ui.status === "all" && ui.platform === "all" && !ui.onlyFav && !ui.onlyOff;
  const recent = sortedGames(games().filter((game) => !game.hidden && game.lastPlayed), "recent").slice(0, 4);
  const hiddenCount = games().filter((game) => game.hidden).length;
  const jump = showContinue && recent.length
    ? `<section class="jump"><div class="section-label">${esc(t("Jump back in"))}</div><div class="continue">${recent.map(miniHtml).join("")}</div></section>` : "";
  const queue = (ui.status === "all" || ui.status === "backlog") && !ui.query ? queueHtml() : "";
  return `
    ${overviewHtml(t("this week · {n}-day streak", { n: streak() }))}
    <div class="toolbar">
      <div class="filters">
        ${["all", "playing", "backlog", "completed", "dropped", "wishlist"].map((status) =>
          `<button type="button" data-act="status" data-status="${status}" class="${ui.status === status ? "on" : ""}">${status === "all" ? t("All") : t(statusLabel[status])}</button>`
        ).join("")}
        <span class="filters-split" aria-hidden="true"></span>
        <button type="button" data-act="fav-filter" class="${ui.onlyFav ? "on" : ""}">${esc(t("Favorites"))}</button>
        ${games().some(notInstalled) ? `<button type="button" data-act="off-filter" class="${ui.onlyOff ? "on" : ""}">${esc(t("Not installed"))}</button>` : ""}
      </div>
      <div class="inline">
        <select id="platform" aria-label="${esc(t("Platform"))}">
          <option value="all">${esc(t("All platforms"))}</option>
          ${platforms.map((platform) => `<option value="${esc(platform)}" ${ui.platform === platform ? "selected" : ""}>${esc(platformText(platform))}</option>`).join("")}
        </select>
        <label class="library-sort"><span>${esc(t("Sort"))}</span><select id="sort" aria-label="${esc(t("Sort"))}">
          ${[["recent", t("Last played")], ["playtime", t("Most played")], ["name", t("Name")], ["rating", t("Rating")], ["added", t("Recently added")]].map(([value, label]) =>
            `<option value="${value}" ${ui.sort === value ? "selected" : ""}>${esc(label)}</option>`).join("")}
        </select></label>
        <div class="seg seg-icons">
          ${[["grid", t("Grid")], ["list", t("List")]].map(([layout, label]) =>
            `<button type="button" data-act="layout" data-layout="${layout}" class="${ui.layout === layout ? "on" : ""}" title="${esc(label)}" aria-label="${esc(label)}" aria-pressed="${ui.layout === layout}">${icon(layout)}</button>`).join("")}
        </div>
      </div>
    </div>
    ${closedProcessSummaryHtml()}
    ${jump || queue ? `<div class="home-row${jump && queue ? " both" : ""}">${jump}${queue}</div>` : ""}
    <div class="shelf-head">
      <div class="section-label">${esc(t("{n} shown · {hours} logged", { n: list.length, hours: formatHoursLong(totalSeconds()) }))}</div>
      <div class="shelf-tools">
        ${hiddenCount ? `<label class="check"><input id="show-hidden" type="checkbox" ${ui.showHidden ? "checked" : ""} /> ${esc(t("Hidden ({n})", { n: hiddenCount }))}</label>` : ""}
        <button type="button" class="texty" data-act="find-missing-games" ${ui.missingGamesBusy ? "disabled" : ""}>${ui.missingGamesBusy ? t("Searching…") : t("Search for missing games")}</button>
        <button type="button" class="texty" data-act="fill-covers" ${ui.coverSearchBusy ? "disabled" : ""}>${ui.coverSearchBusy ? t("Searching…") : t("Search for missing covers")}</button>
      </div>
    </div>
    ${list.length === 0 ? `<div class="empty"><h2>${esc(t("No games match."))}</h2><p>${esc(t("Try another filter or clear the search."))}</p></div>` : libraryShelfHtml(list)}
  `;
}

function libraryShelfHtml(list) {
  const layout = ui.layout === "list" ? "list" : "grid";
  const render = layout === "list" ? rowHtml : cardHtml;
  return `<div class="${layout}" data-library-window="${layout}">${list.map(render).join("")}</div>`;
}
function libraryCoverMargin(host) {
  const layout = host.dataset.libraryWindow === "list" ? "list" : "grid";
  const sample = host.querySelector(layout === "list" ? ".row-card" : "article.card");
  const itemH = sample ? Math.max(1, sample.getBoundingClientRect().height) : (layout === "list" ? 64 : 220);
  const gap = layout === "list" ? 0 : 18;
  return Math.max(480, (itemH + gap) * LIBRARY_OVERSCAN_ROWS);
}
function setLibraryCover(img, on) {
  if (!img) return;
  const url = img.getAttribute("data-cover") || "";
  if (!url) return;
  if (img.classList.contains("net-failed")) return;
  if (on) {
    if (img.getAttribute("src") !== url) img.setAttribute("src", url);
    if (img.complete && img.naturalWidth > 0) img.classList.add("ready");
    return;
  }
  if (!img.getAttribute("src")) return;
  img.classList.remove("ready");
  img.removeAttribute("src");
}
function syncLibraryWindow() {
  if (ui.view !== "library" || !ui.snap) return;
  const host = document.querySelector("[data-library-window]");
  if (!host) return;
  const margin = libraryCoverMargin(host);
  const top = -margin;
  const bottom = (window.innerHeight || 800) + margin;
  host.querySelectorAll(host.dataset.libraryWindow === "list" ? ".row-card" : "article.card").forEach((card) => {
    const rect = card.getBoundingClientRect();
    const near = rect.bottom >= top && rect.top <= bottom && rect.height > 0;
    setLibraryCover(card.querySelector(".cover img"), near);
  });
}
function queueLibraryWindow() {
  if (libraryWindowQueued) return;
  libraryWindowQueued = requestAnimationFrame(() => {
    libraryWindowQueued = 0;
    syncLibraryWindow();
  });
}
function cardHtml(game) {
  const live = ui.snap && ui.snap.activeGameId === game.id;
  const goal = game.goalHours ? Math.min(100, ((game.playtimeSeconds || 0) / 3600) / game.goalHours * 100) : 0;
  const liveTag = `<span class="live-tag" data-live="${esc(game.id)}">${live ? esc(t("Live {clock}", { clock: formatClock((openSession(game.id) || {}).seconds || 0) })) : ""}</span>`;
  return `<article class="card${live ? " is-live" : ""}" data-game="${esc(game.id)}">
    <button type="button" class="card" data-act="open" data-id="${esc(game.id)}">
      <div class="cover-frame">${coverHtml(game.name, game.cover, false, true)}${liveTag}${game.pinned ? `<span class="pin-mark" title="${esc(t("Pinned"))}">${icon("pin")}<span class="sr">${esc(t("Pinned"))}</span></span>` : ""}</div>
      <div class="card-body">
        <h3>${esc(game.name)}</h3>
        <div class="meta"><span class="tag ${esc(game.status)}">${esc(t(statusLabel[game.status] || game.status))}</span><span>${esc(platformText(game.platform))}</span>${notInstalled(game) ? `<span>${esc(t("Not installed"))}</span>` : ""}</div>
        ${closedProcessWarningHtml(game)}
        <div class="card-foot">
          <span class="hours" data-pt="${esc(game.id)}">${esc(formatHours(displayPlaytimeSeconds(game)))}</span>
          ${ui.sort === "recent" ? `<span class="meta card-last-played">${esc(formatWhen(game.lastPlayed))}</span>` : ""}
        </div>
      </div>
      ${game.goalHours ? `<div class="goal" title="${esc(t("Goal {n}h", { n: game.goalHours }))}"><i class="goal-fill" data-goal="${esc(game.id)}" style="width:${goal}%"></i></div>` : ""}
    </button>
  </article>`;
}
function miniHtml(game) {
  return `<button type="button" class="mini" data-act="open" data-id="${esc(game.id)}">
    <div class="cover-frame">${coverHtml(game.name, game.cover)}</div>
    <div class="mini-body"><h3>${esc(game.name)}</h3><div class="meta">${esc(formatHours(displayPlaytimeSeconds(game)))} · ${esc(formatWhen(game.lastPlayed))}</div></div>
  </button>`;
}
function rowHtml(game) {
  const live = ui.snap && ui.snap.activeGameId === game.id;
  return `<button type="button" class="row-card${live ? " is-live" : ""}" data-act="open" data-id="${esc(game.id)}" data-game="${esc(game.id)}">
    ${coverHtml(game.name, game.cover, false, true)}
    <div class="row-main"><div class="row-name"><h3>${esc(game.name)}</h3><span class="live-tag" data-live="${esc(game.id)}">${live ? t("Live") : ""}</span></div>${closedProcessWarningHtml(game)}</div>
    <div class="meta row-meta"><span class="tag ${esc(game.status)}">${esc(t(statusLabel[game.status] || game.status))}</span><span>${esc(platformText(game.platform))}</span><span>${esc(formatWhen(game.lastPlayed))}</span></div>
    <strong class="hours" data-pt="${esc(game.id)}">${esc(formatHours(displayPlaytimeSeconds(game)))}</strong>
  </button>`;
}

function yearlyRecapData(now = new Date()) {
  const year = now.getFullYear();
  const start = new Date(year, 0, 1).getTime();
  const end = new Date(year + 1, 0, 1).getTime();
  const totals = new Map();
  let total = 0;
  let count = 0;
  sessions().forEach((session) => {
    if (!session || session.source === "import" || !session.startedAt) return;
    const began = new Date(session.startedAt).getTime();
    const seconds = playedSeconds(session);
    if (!Number.isFinite(began) || seconds <= 0) return;
    const overlap = Math.min(began + seconds * 1000, end) - Math.max(began, start);
    if (overlap <= 0) return;
    const id = String(session.gameId || "");
    const played = overlap / 1000;
    totals.set(id, (totals.get(id) || 0) + played);
    total += played;
    count += 1;
  });
  const ranked = [...totals].map(([id, seconds]) => {
    const game = gameById(id);
    return { id, game, name: game ? game.name : t("Removed game"), seconds };
  }).sort((a, b) => b.seconds - a.seconds || String(a.name).localeCompare(String(b.name)));
  return { year, total, count, ranked };
}
function yearlyHours(seconds) {
  const value = Math.max(0, Number(seconds) || 0);
  if (value > 0 && value < 3600) return t("{n}m", { n: Math.max(1, Math.round(value / 60)) });
  const hours = value / 3600;
  return t(hours === 1 ? "{n} hour" : "{n} hours", { n: hours.toLocaleString(uiLocale(), { maximumFractionDigits: 1 }) });
}
function yearlyRecapHtml() {
  const data = yearlyRecapData();
  const top = data.ranked.slice(0, 5);
  const max = top.length ? top[0].seconds : 0;
  return `<section class="panel yearly-recap" data-yearly-recap aria-label="${esc(t("{year} yearly recap", { year: data.year }))}">
    <div class="yearly-head">
      <div><h2>${esc(t("{year} yearly recap", { year: data.year }))}</h2>
      <p class="muted">${esc(t("Tracked and manually logged sessions. Imported launcher history is excluded because it has no yearly breakdown."))}</p></div>
      <div class="yearly-total"><strong>${esc(yearlyHours(data.total))}</strong><span class="muted">${esc(t("Total hours in {year}", { year: data.year }))}</span></div>
    </div>
    ${top.length ? `<h3>${esc(t("Most played games"))}</h3><ol class="yearly-games">${top.map((item) => `
      <li><div class="yearly-game">
        ${item.game ? `<button type="button" class="texty" data-act="open" data-id="${esc(item.id)}">${esc(item.name)}</button>` : `<span>${esc(item.name)}</span>`}
        <strong>${esc(yearlyHours(item.seconds))}</strong>
      </div><div class="yearly-bar" aria-hidden="true"><i style="width:${max ? Math.max(1, item.seconds / max * 100).toFixed(1) : 0}%"></i></div></li>`).join("")}</ol>
      <p class="muted yearly-count">${esc(t("Games played: {games} · Sessions: {sessions}", { games: data.ranked.length, sessions: data.count }))}</p>`
      : `<p class="muted">${esc(t("No sessions recorded in {year}.", { year: data.year }))}</p>`}
  </section>`;
}
function patchYearlyRecap() {
  const host = document.querySelector("[data-yearly-recap]");
  if (!host) return;
  const data = yearlyRecapData();
  const key = [currentLang(), data.year, Math.floor(data.total / 60), data.count, data.ranked.slice(0, 5).map((item) => item.id + ":" + item.name + ":" + Math.floor(item.seconds / 60)).join("|")].join("§");
  if (host.dataset.recapKey === key) return;
  if (host.dataset.recapKey) {
    host.outerHTML = yearlyRecapHtml();
  }
  const next = document.querySelector("[data-yearly-recap]");
  if (next) next.dataset.recapKey = key;
}
function activityHtml() {
  return `${overviewHtml(t("played across the last 7 days"))}
    <div class="lane activity"><div>${activitySessionsHtml()}</div>${yearlyRecapHtml()}</div>`;
}
function activitySessionsHtml() {
  const query = ui.query.trim().toLowerCase();
  const items = sessions()
    .filter((session) => session.source !== "import")
    .filter((session) => {
      if (!query) return true;
      const game = gameById(session.gameId);
      return game && game.name.toLowerCase().includes(query);
    })
    .sort((a, b) => new Date(b.startedAt) - new Date(a.startedAt));
  const shown = items.slice(0, 150);
  const imported = sessions().filter((session) => session.source === "import").reduce((sum, session) => sum + (session.seconds || 0), 0);
  if (items.length === 0) {
    return `<div class="empty"><h2>${esc(t("No sessions yet."))}</h2><p>${esc(t("Play a linked game, or log time from its page. Launcher history stays on the game and is kept out of this list."))}</p>${imported ? `<p>${esc(t("{hours} imported from launchers.", { hours: formatHoursLong(imported) }))}</p>` : ""}</div>`;
  }
  const groups = [];
  shown.forEach((session) => {
    const label = new Date(session.startedAt).toLocaleDateString(uiLocale(), { weekday: "long", month: "short", day: "numeric" });
    let group = groups.find((item) => item.label === label);
    if (!group) { group = { label, items: [] }; groups.push(group); }
    group.items.push(session);
  });
  return `
    ${groups.map((group) => `<section class="day-group"><h3>${esc(group.label)}</h3><div class="sessions">${group.items.map((session) => sessionHtml(session)).join("")}</div></section>`).join("")}
    ${items.length > shown.length ? `<p class="muted">${esc(t("Showing the latest {shown} of {total} sessions.", { shown: shown.length, total: items.length }))}</p>` : ""}
    ${imported ? `<p class="muted">${esc(t("{hours} of launcher history is stored on the games and hidden here.", { hours: formatHoursLong(imported) }))}</p>` : ""}
  `;
}
function sessionHtml(session, dated) {
  const game = gameById(session.gameId);
  const name = game ? game.name : t("Removed game");
  const start = new Date(session.startedAt);
  const played = playedSeconds(session);
  const end = new Date(start.getTime() + played * 1000);
  const a = start.toLocaleTimeString(uiLocale(), { hour: "numeric", minute: "2-digit" });
  const b = session.endedAt ? end.toLocaleTimeString(uiLocale(), { hour: "numeric", minute: "2-digit" }) : t("now");
  const title = dated ? start.toLocaleDateString(uiLocale(), { weekday: "short", month: "short", day: "numeric" }) : name;
  return `<article class="session">
    <div class="who">${game && !dated ? coverHtml(game.name, game.cover, true) : ""}<div><strong>${esc(title)}</strong><p>${esc(a)} – ${esc(b)} · ${session.source === "auto" ? t("Tracked") : t("Logged")}</p></div></div>
    <div class="actions"><strong data-sec="${esc(session.id)}">${esc(formatHoursLong(played))}</strong><button type="button" class="texty" data-act="delete-session" data-id="${esc(session.id)}">${esc(t("Remove"))}</button></div>
  </article>`;
}

function addHtml() {
  return `
    <div class="add-grid">
      <div class="add-stack">
        <section class="panel">
          <h2>${esc(t("Scan this PC"))}</h2>
          <p>${esc(t("Looks through Steam, Epic, GOG, Riot, and Xbox folders. Steam playtime can come along."))}</p>
          <button type="button" class="primary" id="scan-btn" data-act="scan">${esc(t("Scan installed games"))}</button>
        </section>
        <section class="panel">
          <h2>${esc(t("Find by name or App ID"))}</h2>
          <p>${esc(t("Matches installed games and a built-in list. A numeric id is looked up on Steam when you're online."))}</p>
          <label class="field"><span>${esc(t("Name or App ID"))}</span><input id="find-q" placeholder="Hades, Elden Ring, 1245620" /></label>
          <div id="hits" class="hits"></div>
        </section>
      </div>
      <section class="panel">
        <h2>${esc(t("Add it yourself"))}</h2>
        <p>${esc(t("Pick the exe and Playlog will try to name it. A shortcut works too."))}</p>
        <label class="field"><span>${esc(t("Name"))}</span><input id="m-name" /></label>
        <div class="field"><label for="m-exe">${esc(t("Executable"))}</label>
          <div class="field-join"><input id="m-exe" placeholder="D:\\Games\\...\\game.exe" /><button type="button" class="ghost" data-act="browse-manual">${esc(t("Browse exe"))}</button></div>
        </div>
        <div class="field-pair">
          <label class="field"><span>${esc(t("Platform"))}</span>
            <select id="m-platform">${Object.keys(platformLabel).map((key) => `<option value="${key}">${esc(platformText(key))}</option>`).join("")}</select>
          </label>
          <label class="field"><span>${esc(t("Steam App ID"))}</span><input id="m-app" inputmode="numeric" /></label>
          <label class="field"><span>${esc(t("Status"))}</span>
            <select id="m-status"><option value="backlog">${esc(t("Backlog"))}</option><option value="playing">${esc(t("Playing"))}</option><option value="completed">${esc(t("Completed"))}</option><option value="wishlist">${esc(t("Wishlist"))}</option></select>
          </label>
          <label class="field"><span>${esc(t("Hours already played"))}</span><input id="m-hours" type="number" min="0" step="0.5" placeholder="0" /></label>
        </div>
        <label class="field"><span>${esc(t("Tags"))}</span><input id="m-tags" placeholder="rpg, co-op" /></label>
        <div id="identify"></div>
        <button type="button" class="primary" data-act="add-manual">${esc(t("Add game"))}</button>
      </section>
    </div>
    <div id="scan-slot"></div>
    <div class="lane-head"><div><h2>${esc(t("Running programs"))}</h2><p>${esc(t("Programs that look like games. Add one to start tracking it."))}</p></div><button type="button" class="ghost" data-act="refresh-procs">${esc(t("Refresh"))}</button></div>
    <div id="proc-slot" class="proc-list"></div>
  `;
}

function keyOf(candidate) {
  return [candidate.platform || "", candidate.appId || "", candidate.name || "", candidate.exePath || ""].join("|");
}
function mountScan() {
  const slot = document.getElementById("scan-slot");
  if (!slot) return;
  if (!ui.scanGames.length) { slot.innerHTML = ""; return; }
  const fresh = ui.scanGames.filter((game) => !game.already);
  slot.innerHTML = `
    <div class="section-label">${esc(t("{n} found", { n: ui.scanGames.length }))}${ui.scanCounts ? " · " + esc(Object.entries(ui.scanCounts).map(([key, count]) => platformText(key) + " " + count).join(", ")) : ""}</div>
    <div class="actions" style="margin-bottom:10px">
      <button type="button" class="ghost" data-act="pick-all">${esc(t("Select new ({n})", { n: fresh.length }))}</button>
      <button type="button" class="ghost" data-act="pick-none">${esc(t("Clear"))}</button>
      <button type="button" class="primary" id="import-btn" data-act="import">${esc(t("Add selected ({n})", { n: ui.picked.size }))}</button>
    </div>
    <div class="scan-list">${ui.scanGames.map((game) => `
      <label class="cand">
        <input type="checkbox" data-act="toggle-cand" data-key="${esc(keyOf(game))}" ${ui.picked.has(keyOf(game)) ? "checked" : ""} ${game.already ? "disabled" : ""} />
        ${coverHtml(game.name, game.cover, true)}
        <div class="grow"><strong>${esc(game.name)}</strong><p>${esc(platformText(game.platform))}${game.playtimeMinutes ? esc(t(" · {hours} on Steam", { hours: formatHours(game.playtimeMinutes * 60) })) : ""}${game.exePath || game.installDir ? "" : t(" · link exe later")}${game.already ? t(" · in library") : ""}</p></div>
      </label>`).join("")}</div>`;
}
function mountProcs() {
  const slot = document.getElementById("proc-slot");
  if (!slot) return;
  if (!ui.processes.length) {
    slot.innerHTML = `<p class="muted">${esc(t("No extra game-like programs are running."))}</p>`;
    return;
  }
  slot.innerHTML = ui.processes.map((proc, index) => `
    <article class="proc">
      ${coverHtml(proc.name, proc.cover, true)}
      <div class="grow"><strong>${esc(proc.name)}</strong><p>${esc(proc.exeName || "")} · ${esc(proc.exePath || "")}</p></div>
      <button type="button" class="ghost" data-act="ignore-proc" data-name="${esc(proc.exeName || "")}">${esc(t("Ignore"))}</button>
      <button type="button" class="primary" data-act="add-proc" data-index="${index}">${esc(t("Add"))}</button>
    </article>`).join("");
}
function hitsHtml(list) {
  if (!list.length) return `<p class="muted">${esc(t("No matches."))}</p>`;
  return list.map((game, index) => `
    <article class="hit">
      ${coverHtml(game.name, game.cover, true)}
      <div class="grow"><strong>${esc(game.name)}</strong><p>${esc(platformText(game.platform))}${game.installed ? " · " + t("installed") : " · " + t("not installed")}${game.already ? t(" · in library") : ""}${game.playtimeMinutes ? " · " + esc(formatHours(game.playtimeMinutes * 60)) : ""}</p></div>
      <button type="button" class="primary" data-act="add-hit" data-index="${index}" ${game.already ? "disabled" : ""}>${game.already ? t("Added") : t("Add")}</button>
    </article>`).join("");
}

function loadGameInfo(id) {
  const seq = (ui.infoSeq = (ui.infoSeq || 0) + 1);
  api("/api/games/" + encodeURIComponent(id) + "/info").then((data) => {
    if (seq !== ui.infoSeq || ui.selectedId !== id) return;
    data.gameId = id;
    ui.info = data;
    syncDrawer();
  }).catch((error) => {
    if (seq !== ui.infoSeq) return;
    ui.info = { gameId: id, note: error.message, achievements: [], available: false };
    syncDrawer();
  });
}

function coverPicksHtml(game) {
  if (!ui.coverHits || ui.coverHits.id !== game.id) return "";
  if (ui.coverHits.token === "loading") return `<p class="muted">${esc(t("Searching Steam, Epic, GOG, and the web…"))}</p>`;
  const hits = arr(ui.coverHits.matches);
  if (!hits.length) return `<p class="muted">${esc(t("No cover matched. Change the search name and try again."))}</p>`;
  return `<div class="cover-picks">${hits.map((hit) => `<button type="button" class="cover-pick" data-act="use-cover" data-id="${esc(game.id)}" data-app="${esc(hit.appId)}" data-url="${esc(hit.image)}"><img alt="" src="${esc(hit.image)}" /><span>${esc(hit.name)}</span></button>`).join("")}</div>`;
}

function settingsHtml() {
  const discord = (ui.snap && ui.snap.discord) || {};
  return `<div class="settings">
    <section class="setting">
      <h2>${esc(t("Language"))}</h2>
      <div class="setting-body">
        <p>${esc(t("Choose the language for Playlog. The choice is saved on this PC."))}</p>
        <div id="lang-settings">${languageMenuHtml("settings")}</div>
      </div>
    </section>
    <section class="setting">
      <h2>${esc(t("Discord"))}</h2>
      <div class="setting-body">
        <p>${esc(t("Shows the game you are playing in your Discord status. Playlog already uses its own application."))}</p>
        <button type="button" class="switch${discord.enabled ? " on" : ""}" data-act="discord-toggle" aria-pressed="${discord.enabled ? "true" : "false"}"><span>${esc(t("Discord presence"))}</span></button>
        <p class="meta" data-discord-status>${discord.connected ? t("Connected") : esc(discord.error || t("Not connected yet"))}</p>
      </div>
    </section>
    <section class="setting">
      <h2>${esc(t("Covers"))}</h2>
      <div class="setting-body">
        <p>${esc(t("Missing art is looked up on Steam, Epic, GOG, and the web. A started lookup finishes those sources. Games that already have a cover are skipped. Search again to retry titles that missed. Timeouts are retried. Tools with no art stay blank."))}</p>
        <div class="actions">
          <button type="button" class="primary" data-act="fill-covers" ${ui.coverSearchBusy ? "disabled" : ""}>${ui.coverSearchBusy ? t("Searching…") : t("Search for missing covers")}</button>
          <button type="button" class="ghost" data-act="find-missing-games" ${ui.missingGamesBusy ? "disabled" : ""}>${ui.missingGamesBusy ? t("Searching…") : t("Search for missing games")}</button>
        </div>
      </div>
    </section>
    <section class="setting">
      <h2>${esc(t("Library"))}</h2>
      <div class="setting-body">
        <p>${esc(t("If the same game appears twice (for example after a reinstall + cloud pull), merge matching titles by app id, launch URL, path, exe name, or title."))}</p>
        <div class="actions">
          <button type="button" class="ghost" data-act="fix-duplicates" ${ui.libraryBusy ? "disabled" : ""}>${ui.libraryBusy ? t("Fixing duplicates…") : t("Fix duplicates")}</button>
          <button type="button" class="danger" data-act="clear-library">${esc(t("Clear library"))}</button>
        </div>
        <p class="meta">${esc(t("Clear library removes every local game and session on this PC. Launcher scan can refill afterward. Cloud copy is unchanged until you push."))}</p>
      </div>
    </section>
    <section class="setting">
      <h2>${esc(t("Online"))}</h2>
      <div class="setting-body">
        <p>${esc(t("Accounts, friends, and leaderboards live on PlayLog Online. Local tracking stays on this PC."))}</p>
        <button type="button" class="primary" data-act="goto-online">${onlineSignedIn() ? t("Open online account") : t("Sign in online")}</button>
      </div>
    </section>
    <section class="setting">
      <h2>${esc(t("Legal"))}</h2>
      <div class="setting-body">
        <p>${esc(t("Privacy, terms, licenses, and data handling for the desktop app and Playlog Online."))}</p>
        <div class="actions">
          <a class="texty" href="/legal/privacy">${esc(t("Privacy"))}</a>
          <a class="texty" href="/legal/terms">${esc(t("Terms"))}</a>
          <a class="texty" href="/legal/licenses">${esc(t("Licenses"))}</a>
          <a class="texty" href="/legal/data">${esc(t("Data handling"))}</a>
          <a class="texty" href="/legal/deletion">${esc(t("Account deletion"))}</a>
        </div>
      </div>
    </section>
  </div>`;
}

const FEEDBACK_EMAIL = "gaspermavretic@gmail.com";
// Chromium on Windows silently drops external links longer than 2048 characters.
const FEEDBACK_LINK_MAX = 2000;
// Subjects stay in English so the inbox can be filtered whatever language the app uses.
const FEEDBACK_KINDS = [
  { id: "bug", label: "Bug report", hint: "What happened, and what did you expect?" },
  { id: "suggestion", label: "Suggestion", hint: "What should Playlog add or change?" },
  { id: "contact", label: "Contact", hint: "What would you like to say?" }
];
const feedback = { kind: "bug", text: "", system: feedbackSystem(null) };

function feedbackSystem(facts) {
  const agent = navigator.userAgent || "";
  const major = facts ? parseInt(facts.platformVersion, 10) : NaN;
  let system = facts && facts.platform || "";
  if (/Windows/.test(agent)) {
    system = major >= 13 ? "Windows 11" : major >= 1 ? "Windows 10" : /Windows NT 10/.test(agent) ? "Windows 10/11" : "Windows";
  }
  const wide = facts && facts.bitness === "64";
  const chip = !facts || !facts.architecture ? "" : facts.architecture === "arm" ? (wide ? "ARM64" : "ARM") : (wide ? "x64" : facts.architecture);
  const brands = arr(facts && facts.fullVersionList);
  const engine = brands.find((item) => /WebView2/.test(item.brand)) || brands.find((item) => /Edge|Chrome/.test(item.brand));
  return [(system || navigator.platform || "Unknown system") + (chip ? " (" + chip + ")" : ""), engine ? engine.brand + " " + engine.version : ""].filter(Boolean);
}
if (navigator.userAgentData && navigator.userAgentData.getHighEntropyValues) {
  navigator.userAgentData.getHighEntropyValues(["platformVersion", "architecture", "bitness", "fullVersionList"]).then((facts) => {
    feedback.system = feedbackSystem(facts);
    paintFeedback();
  }).catch(() => {});
}
function feedbackKind() {
  return FEEDBACK_KINDS.find((item) => item.id === feedback.kind) || FEEDBACK_KINDS[0];
}
function feedbackDetails() {
  return ["Playlog " + installedVersion()].concat(feedback.system, "Language: " + currentLang());
}
function feedbackMail() {
  const subject = "Playlog: " + feedbackKind().label;
  const compose = (message) => [message, "", "---"].concat(feedbackDetails()).join("\n");
  const link = (body) => "mailto:" + FEEDBACK_EMAIL + "?subject=" + encodeURIComponent(subject) + "&body=" + encodeURIComponent(body.replace(/\r?\n/g, "\r\n"));
  const body = compose(feedback.text.trim());
  const full = link(body);
  const tooLong = full.length > FEEDBACK_LINK_MAX;
  return {
    href: tooLong ? link(compose("[" + t("Paste your message here") + "]")) : full,
    tooLong,
    text: "To: " + FEEDBACK_EMAIL + "\nSubject: " + subject + "\n\n" + body
  };
}
function feedbackHtml() {
  const mail = feedbackMail();
  return `<div class="add-grid feedback">
    <section class="panel">
      <p>${esc(t("Pick a topic and write your message. Playlog opens your email app with it filled in. Nothing is sent until you send that email."))}</p>
      <div class="seg" role="group" aria-label="${esc(t("Feedback"))}">${FEEDBACK_KINDS.map((item) => `<button type="button" data-act="feedback-kind" data-kind-id="${item.id}" class="${item.id === feedback.kind ? "on" : ""}" aria-pressed="${item.id === feedback.kind}">${esc(t(item.label))}</button>`).join("")}</div>
      <label class="field"><span>${esc(t("Message"))}</span><textarea id="feedback-text" rows="9" dir="auto" placeholder="${esc(t(feedbackKind().hint))}">${esc(feedback.text)}</textarea></label>
      <p id="feedback-long" class="feedback-long" role="status" ${mail.tooLong ? "" : "hidden"}>${esc(t("This message is too long to fill in automatically. It is copied when the email opens, so you can paste it there."))}</p>
      <div class="actions">
        <a id="feedback-send" class="primary link" data-act="feedback-send" target="feedback-mail" href="${esc(mail.href)}">${esc(t("Open email"))}</a>
        <button type="button" class="ghost" data-act="feedback-copy">${esc(t("Copy message"))}</button>
      </div>
    </section>
    <section class="panel">
      <h2>${esc(t("Email"))}</h2>
      <p><strong class="feedback-address" dir="ltr">${esc(FEEDBACK_EMAIL)}</strong></p>
      <p>${esc(t("Messages go to this address. If no email app opens, copy the message and send it yourself."))}</p>
      <h2>${esc(t("Added to the email"))}</h2>
      <ul id="feedback-details" class="feedback-details" dir="ltr">${feedbackDetails().map((line) => `<li>${esc(line)}</li>`).join("")}</ul>
    </section>
  </div>`;
}
function paintFeedback() {
  const send = document.getElementById("feedback-send");
  if (!send) return;
  const mail = feedbackMail();
  send.href = mail.href;
  document.getElementById("feedback-long").hidden = !mail.tooLong;
  document.getElementById("feedback-text").placeholder = t(feedbackKind().hint);
  document.getElementById("feedback-details").innerHTML = feedbackDetails().map((line) => `<li>${esc(line)}</li>`).join("");
  document.querySelectorAll('[data-act="feedback-kind"]').forEach((button) => {
    const on = button.dataset.kindId === feedback.kind;
    button.classList.toggle("on", on);
    button.setAttribute("aria-pressed", String(on));
  });
}
function feedbackReady() {
  if (feedback.text.trim()) return true;
  toast(t("Write a message first"));
  document.getElementById("feedback-text").focus();
  return false;
}
function copyFeedback(text) {
  Promise.resolve().then(() => navigator.clipboard.writeText(text))
    .then(() => toast(t("Message copied")), () => toast(t("Could not copy the message")));
}
function sendFeedback(event) {
  if (!feedbackReady()) {
    event.preventDefault();
    return;
  }
  paintFeedback();
  const mail = feedbackMail();
  if (mail.tooLong) copyFeedback(feedback.text.trim());
  // Playlog.exe cancels any top-level navigation away from the app, mailto included,
  // and reloads. A link opened inside a frame reaches the email app without that.
  if (!document.querySelector('iframe[name="feedback-mail"]')) {
    const frame = document.createElement("iframe");
    frame.name = "feedback-mail";
    frame.hidden = true;
    document.body.appendChild(frame);
  }
}

function privacyToggle(key, label, on) {
  return `<button type="button" class="switch${on ? " on" : ""}" data-act="online-privacy" data-key="${esc(key)}" aria-pressed="${on ? "true" : "false"}"><span>${esc(label)}</span></button>`;
}

function savedTabEmptyHtml() {
  return `<p class="muted">${esc(t("Nothing is saved for this yet. It loads when you reconnect."))}</p>`;
}

function onlineAuthHtml() {
  if (isOffline() && ui.online.token) {
    return `<div class="online-auth panel">
      <h2>${esc(t("Your account loads when you reconnect"))}</h2>
      <p>${esc(t("You are still signed in on this PC. There is no saved copy of your Online data to show right now."))}</p>
    </div>`;
  }
  const mode = ui.onlineAuthMode === "sign-up" ? "sign-up" : "sign-in";
  const err = ui.onlineError ? `<p class="online-error">${esc(ui.onlineError)}</p>` : "";
  if (mode === "sign-up") {
    return `<div class="online-auth panel">
      <h2>${esc(t("Create account"))}</h2>
      <p>${esc(t("Email and password for PlayLog Online. Sessions use a bearer token stored only on this PC."))}</p>
      ${err}
      <label class="field"><span>${esc(t("Display name"))}</span><input id="online-name" autocomplete="nickname" /></label>
      <label class="field"><span>${esc(t("Email"))}</span><input id="online-email" type="email" autocomplete="email" /></label>
      <label class="field"><span>${esc(t("Password"))}</span><input id="online-password" type="password" autocomplete="new-password" /></label>
      <div class="actions">
        <button type="button" class="primary" data-act="online-signup" ${ui.onlineBusy ? "disabled" : ""}>${esc(t("Create account"))}</button>
        <button type="button" class="ghost" data-act="online-auth-mode" data-mode="sign-in">${esc(t("Have an account?"))}</button>
      </div>
      <p class="meta">${esc(t("Creating an account means you agree to the terms and privacy policy."))} <a href="/legal/terms">${esc(t("Terms"))}</a> · <a href="/legal/privacy">${esc(t("Privacy"))}</a>.</p>
    </div>`;
  }
  return `<div class="online-auth panel">
    <h2>${esc(t("Sign in"))}</h2>
    <p>${esc(t("Connect this Playlog window to PlayLog Online. Local library tracking keeps working either way."))}</p>
    ${err}
    <label class="field"><span>${esc(t("Email"))}</span><input id="online-email" type="email" autocomplete="email" /></label>
    <label class="field"><span>${esc(t("Password"))}</span><input id="online-password" type="password" autocomplete="current-password" /></label>
    <div class="actions">
      <button type="button" class="primary" data-act="online-signin" ${ui.onlineBusy ? "disabled" : ""}>${esc(t("Sign in"))}</button>
      <button type="button" class="ghost" data-act="online-auth-mode" data-mode="sign-up">${esc(t("Create account"))}</button>
    </div>
  </div>`;
}

function suggestedSteamUrl() {
  const id = ui.snap && ui.snap.steamId ? String(ui.snap.steamId) : "";
  return /^\d{17}$/.test(id) ? "https://steamcommunity.com/profiles/" + id : "";
}

function suggestedDiscordUrl() {
  const id = ui.snap && ui.snap.discord && ui.snap.discord.userId ? String(ui.snap.discord.userId) : "";
  return /^\d{15,22}$/.test(id) ? "https://discord.com/users/" + id : "";
}

function onlineProfileLinksHtml(profile) {
  const discord = profile && profile.discordUrl ? String(profile.discordUrl) : "";
  const steam = profile && profile.steamUrl ? String(profile.steamUrl) : "";
  if (!discord && !steam) return "";
  const bits = [];
  if (discord) bits.push(`<a class="online-profile-link" href="${esc(discord)}" target="_blank" rel="noopener noreferrer">${esc(t("Discord"))}</a>`);
  if (steam) bits.push(`<a class="online-profile-link" href="${esc(steam)}" target="_blank" rel="noopener noreferrer">Steam</a>`);
  return `<p class="online-profile-links">${bits.join("")}</p>`;
}

function onlineAccountHtml() {
  if (!onlineSignedIn()) return onlineAuthHtml();
  const profile = ui.online.profile || {};
  const privacy = Object.assign({}, ui.online.privacy || {}, ui.privacyHold || {});
  const user = ui.online.user || {};
  const sync = ui.online.sync || {};
  const err = ui.onlineError ? `<p class="online-error">${esc(ui.onlineError)}</p>` : "";
  const last = ui.online.lastSyncAt || sync.lastSyncedAt;
  const lastSeen = onlineLastSeenLabel(profile);
  const discordValue = profile.discordUrl || suggestedDiscordUrl();
  const steamValue = profile.steamUrl || suggestedSteamUrl();
  const discordHint = !profile.discordUrl && suggestedDiscordUrl()
    ? `<p class="meta">${esc(t("Filled from the Discord account connected on this PC. Save to show it on your profile."))}</p>`
    : (!suggestedDiscordUrl() ? `<p class="meta">${esc(t("Paste a Discord profile URL. Playlog fills this when Discord is connected and Rich Presence is on."))}</p>` : "");
  const steamHint = !profile.steamUrl && suggestedSteamUrl()
    ? `<p class="meta">${esc(t("Filled from the Steam account signed in on this PC. Save to show it on your profile."))}</p>`
    : "";
  return `<div class="online-account">
    <section class="panel">
      <div class="online-head">${onlineAvatar(profile)}<div><strong>${esc(profile.displayName || user.name || t("Player"))}</strong><p class="meta">@${esc(profile.username || "…")} · ${esc(user.email || "")}</p>${lastSeen ? `<p class="meta">${esc(t("Last seen {when}", { when: lastSeen }))}</p>` : ""}${onlineProfileLinksHtml(profile)}</div></div>
      ${err}
      <div class="online-avatar-actions">
        <input id="online-avatar-file" type="file" accept="image/jpeg,image/png,image/webp,image/gif" hidden />
        <button type="button" class="ghost" data-act="online-avatar-pick" ${ui.onlineBusy ? "disabled" : ""}>${esc(t("Change photo"))}</button>
        <button type="button" class="ghost" data-act="online-avatar-reset" ${ui.onlineBusy || !profile.avatarUrl ? "disabled" : ""}>${esc(t("Use default"))}</button>
      </div>
      <label class="field"><span>${esc(t("Username"))}</span><input id="online-username" value="${esc(profile.username || "")}" /></label>
      <label class="field"><span>${esc(t("Display name"))}</span><input id="online-display" value="${esc(profile.displayName || "")}" /></label>
      <label class="field"><span>${esc(t("Bio"))}</span><textarea id="online-bio" rows="3">${esc(profile.bio || "")}</textarea></label>
      <label class="field"><span>${esc(t("Discord link"))}</span><input id="online-discord" value="${esc(discordValue)}" placeholder="https://discord.com/users/…" /></label>
      ${discordHint}
      <label class="field"><span>${esc(t("Steam link"))}</span><input id="online-steam" value="${esc(steamValue)}" placeholder="https://steamcommunity.com/profiles/…" /></label>
      ${steamHint}
      <div class="actions">
        <button type="button" class="primary" data-act="online-save-profile" ${ui.onlineBusy ? "disabled" : ""}>${esc(t("Save profile"))}</button>
        <button type="button" class="ghost" data-act="online-refresh" ${ui.onlineBusy ? "disabled" : ""}>${esc(t("Refresh"))}</button>
        <button type="button" class="ghost" data-act="online-signout">${esc(t("Sign out"))}</button>
        <button type="button" class="ghost" data-act="online-export">${esc(t("Download my Online data"))}</button>
        <button type="button" class="danger" data-act="online-delete-account">${esc(t("Delete account"))}</button>
      </div>
      <button type="button" class="switch${ui.online.autoSignIn !== false ? " on" : ""}" data-act="online-autosignin" aria-pressed="${ui.online.autoSignIn !== false ? "true" : "false"}"><span>${esc(t("Auto sign-in when opening Playlog"))}</span></button>
      <p class="meta">${esc(t("When this is off, Playlog asks you to sign in again the next time the app opens. This session stays signed in."))}</p>
    </section>
    <div class="stack">
    <section class="panel">
      <h2>${esc(t("Find a player"))}</h2>
      <p>${esc(t("Look up a public profile by username."))}</p>
      <label class="field"><span>${esc(t("Username"))}</span><input id="online-lookup" placeholder="username" /></label>
      <div class="actions"><button type="button" class="ghost" data-act="online-lookup">${esc(t("View profile"))}</button></div>
      ${onlineLookedUpHtml()}
    </section>
    <section class="panel">
      <h2>${esc(t("Privacy"))}</h2>
      <p>${esc(t("Control what friends and leaderboards can see. Friends can see when you were last seen if activity is on. Last-seen IP and coarse city/country stay private to your account for security — they are never shown on public profiles, friends lists, or leaderboards."))}</p>
      ${privacyToggle("showPlaytime", t("Show playtime on profile"), privacy.showPlaytime !== false)}
      ${privacyToggle("showLibrary", t("Show library to friends"), !!privacy.showLibrary)}
      ${privacyToggle("showActivity", t("Show activity in feed"), privacy.showActivity !== false)}
      ${privacyToggle("showOnLeaderboards", t("Appear on leaderboards"), privacy.showOnLeaderboards !== false)}
      ${privacyToggle("allowFriendRequests", t("Allow friend requests"), privacy.allowFriendRequests !== false)}
      ${privacyToggle("showLinks", t("Show Discord and Steam links"), privacy.showLinks !== false)}
      ${profile.lastSeenIp ? `<p class="meta">${esc(t("Stored last-seen IP (private): {ip}", { ip: profile.lastSeenIp }))}</p>` : ""}
    </section>
    <section class="panel">
      <h2>${esc(t("Cloud library sync"))}</h2>
      <p>${esc(t("While signed in, Playlog autosyncs a compact library snapshot (games, hours, sessions, tags, notes, favorites, board items, theme) in the background. Covers sync as Steam/remote URLs — not local image files. Install paths and Discord IDs stay on this PC. Pull merges by identity (cloud wins) so reinstalls do not double the library. Conflicts keep revision last-write-wins (pull first, or force push)."))}</p>
      <button type="button" class="switch${!(ui.online.preferences && ui.online.preferences.syncEnabled === false) ? " on" : ""}" data-act="online-sync-enabled" aria-pressed="${!(ui.online.preferences && ui.online.preferences.syncEnabled === false) ? "true" : "false"}"><span>${esc(t("Autosync library to Online"))}</span></button>
      <p class="meta">${esc(t("{n} cloud games", { n: sync.gameCount != null ? sync.gameCount : "—" }))} · rev ${esc(String(sync.libraryRevision != null ? sync.libraryRevision : "0"))}${sync.deviceLabel ? " · " + esc(sync.deviceLabel) : ""} · ${last ? t("Last sync {when}", { when: formatWhen(last) }) : t("Not synced yet")} · ${esc(libraryAutosyncStatusLabel())}</p>
      <div class="actions">
        <button type="button" class="primary" data-act="online-library-push" ${ui.onlineBusy ? "disabled" : ""}>${esc(t("Push library"))}</button>
        <button type="button" class="ghost" data-act="online-library-pull" ${ui.onlineBusy ? "disabled" : ""}>${esc(t("Pull library"))}</button>
        <button type="button" class="ghost" data-act="fix-duplicates" ${ui.onlineBusy ? "disabled" : ""}>${esc(t("Fix duplicates"))}</button>
        <button type="button" class="ghost" data-act="online-sync" ${ui.onlineBusy ? "disabled" : ""}>${esc(t("Sync playtime only"))}</button>
      </div>
    </section>
    </div>
  </div>`;
}

function onlineLookedUpHtml() {
  const data = ui.online.lookedUp;
  if (!data || !data.profile) return "";
  const profile = data.profile;
  const play = data.playtime;
  const live = data.live;
  const games = play && arr(play.topGames).length
    ? `<div class="stack">${arr(play.topGames).slice(0, 5).map((game) => `<div class="tile online-tile"><strong>${esc(game.gameName)}</strong><span class="meta">${esc(formatHours(game.totalSeconds))}</span></div>`).join("")}</div>`
    : `<p class="muted">${esc(t("Playtime hidden or empty."))}</p>`;
  return `<div class="online-lookup">
    <div class="online-head">${onlineAvatar(profile, "lg")}<div><strong>${esc(profile.displayName || profile.username)}</strong><p class="meta">@${esc(profile.username)} · ${esc(data.relation || "")}</p>${onlineFriendStatusHtml(live)}${data.relation === "friend" || data.relation === "self" ? onlineLastSeenHtml({ lastSeenAt: data.lastSeenAt, live: live }) : ""}${onlineProfileLinksHtml(profile)}${onlineLiveGameHtml(live, false)}</div></div>
    ${profile.bio ? `<p>${esc(profile.bio)}</p>` : ""}
    ${play ? `<p class="online-friend-stats"><span class="online-friend-stat">${esc(formatHours(play.totalSeconds))}</span><span class="online-friend-stat">${esc(t("{n} games", { n: play.gameCount }))}</span></p>` : ""}
    ${games}
    ${data.relation === "other" ? `<div class="actions"><button type="button" class="primary" data-act="online-friend-request" data-username="${esc(profile.username)}">${esc(t("Add friend"))}</button></div>` : ""}
  </div>`;
}

function onlineClockAttrs(live) {
  if (!live) return "";
  const started = live.startedAt ? String(live.startedAt) : "";
  const seconds = Math.max(0, Math.floor(Number(live.sessionSeconds) || 0));
  const updated = live.updatedAt ? String(live.updatedAt) : "";
  return ` data-online-clock="${esc(started)}" data-online-sec="${esc(String(seconds))}" data-online-updated="${esc(updated)}"`;
}

function onlineFriendStatusHtml(live) {
  if (isPlayingLive(live)) return `<span class="online-status is-playing">${esc(t("In a game"))}</span>`;
  if (isIdleLive(live)) return `<span class="online-status is-idle">${esc(t("Idle"))}</span>`;
  return `<span class="online-status">${esc(isOffline() ? t("Status not updated") : t("Offline"))}</span>`;
}

function onlineFriendVersionHtml(item) {
  const version = String(item && item.appVersion || "").trim();
  return version ? `<span class="online-friend-version" title="Playlog ${esc(version)}">${esc(version)}</span>` : "";
}

function onlineLiveGameHtml(live, compact) {
  if (!isPlayingLive(live)) return "";
  const cover = live.coverUrl
    ? `<div class="online-live-cover"><img alt="" src="${esc(live.coverUrl)}" onerror="this.parentNode.style.display='none'" /></div>`
    : "";
  const clock = `<span class="online-live-line"${onlineClockAttrs(live)}>${esc(liveElapsedLabel(live))}</span>`;
  const detailText = live.detail ? String(live.detail).trim().slice(0, 200) : "";
  const detail = detailText ? `<p class="meta online-live-detail">${esc(detailText)}</p>` : "";
  if (compact) {
    return `<p class="meta online-live-line">${esc(t("Playing {game} · {clock}", { game: live.gameName || t("a game"), clock: liveElapsedLabel(live) }))}</p>${detail}`;
  }
  return `<div class="online-live-game">
    ${cover}
    <div class="grow">
      <strong>${esc(live.gameName || t("a game"))}</strong>
      <p class="meta">${esc(t("In session · {clock}", { clock: liveElapsedLabel(live) }))}</p>
      ${detail}
    </div>
  </div>`;
}

function onlinePersonRow(user, actions, live) {
  if (!user) return "";
  return `<article class="online-row${isPlayingLive(live) ? " is-live" : ""}">
    ${onlineAvatar(user, "md")}
    <div class="grow"><strong>${esc(user.displayName || user.username || t("Player"))}</strong><p class="meta">@${esc(user.username || "")}</p>${onlineLiveGameHtml(live, true)}</div>
    <div class="actions">${actions || ""}</div>
  </article>`;
}

function onlineFriendCompareValue(item) {
  const mode = ui.onlineFriendCompare || "hours";
  if (mode === "games") return item && item.playtime ? Number(item.playtime.gameCount) || 0 : -1;
  if (mode === "session") {
    if (!isPlayingLive(item && item.live)) return -1;
    return Math.max(0, Math.floor(Number(item.live.sessionSeconds) || 0));
  }
  return item && item.playtime ? Number(item.playtime.totalSeconds) || 0 : -1;
}

function onlineFriendStatusKey(item) {
  const live = item && item.live;
  if (isPlayingLive(live)) return "playing";
  if (isIdleLive(live)) return "idle";
  return "offline";
}

function onlineVisibleFriends() {
  const filter = ui.onlineFriendStatus || "all";
  const rows = arr(ui.online.friends).filter((item) => filter === "all" || onlineFriendStatusKey(item) === filter);
  const rank = { playing: 0, idle: 1, offline: 2 };
  rows.sort((a, b) => {
    const status = (rank[onlineFriendStatusKey(a)] ?? 9) - (rank[onlineFriendStatusKey(b)] ?? 9);
    if (status) return status;
    return onlineFriendCompareValue(b) - onlineFriendCompareValue(a);
  });
  return rows;
}

function onlineFriendCard(item) {
  const user = item && item.user;
  if (!user) return "";
  const live = item.live || null;
  const play = item.playtime || null;
  const compare = ui.onlineFriendCompare || "hours";
  const hours = play
    ? `<span class="online-friend-stat${compare === "hours" ? " is-compare" : ""}"><small>${esc(t("Hours"))}</small><b>${esc(formatHours(play.totalSeconds))}</b></span>`
    : "";
  const games = play && play.gameCount
    ? `<span class="online-friend-stat${compare === "games" ? " is-compare" : ""}"><small>${esc(t("Games"))}</small><b>${esc(t("{n} games", { n: play.gameCount }))}</b></span>`
    : "";
  const session = isPlayingLive(live)
    ? `<span class="online-friend-stat${compare === "session" ? " is-compare" : ""}"><small>${esc(t("Session"))}</small><b${onlineClockAttrs(live)}>${esc(liveElapsedLabel(live))}</b></span>`
    : "";
  const stats = hours || games || session
    ? `<p class="online-friend-stats">${hours}${games}${session}</p>`
    : `<p class="meta online-friend-stats">${esc(t("Playtime hidden or not synced yet"))}</p>`;
  return `<article class="online-friend${isPlayingLive(live) ? " is-live" : ""}${isIdleLive(live) ? " is-idle" : ""}">
    ${onlineAvatar(user, "lg")}
    <div class="grow">
      <div class="online-friend-head">
        <strong>${esc(user.displayName || user.username || t("Player"))}</strong>
        ${onlineFriendVersionHtml(item)}
        ${onlineFriendStatusHtml(live)}
      </div>
      <p class="meta">@${esc(user.username || "")}</p>
      ${onlineLastSeenHtml(item)}
      ${stats}
      ${onlineLiveGameHtml(live, false)}
    </div>
    <div class="actions online-friend-actions">
      <button type="button" class="ghost" data-act="online-lookup-user" data-username="${esc(user.username || "")}">${esc(t("Profile"))}</button>
      <button type="button" class="ghost" data-act="online-friend-remove" data-id="${esc(item.id)}">${esc(t("Remove"))}</button>
    </div>
  </article>`;
}

function onlineLiveStripHtml() {
  const live = arr(ui.online.live).filter((item) => isPlayingLive(item));
  if (!live.length) return "";
  const rows = live.map((item) => {
    const who = item.user ? (item.user.displayName || item.user.username) : (item.isSelf ? t("You") : t("Someone"));
    const user = item.user || { displayName: who, username: "" };
    return `<article class="online-row is-live">
      ${onlineAvatar(user, "md")}
      <div class="grow">
        <strong>${esc(who)}</strong>
        ${onlineLiveGameHtml(item, false)}
      </div>
      ${user.username ? `<button type="button" class="ghost" data-act="online-lookup-user" data-username="${esc(user.username)}">${esc(t("Profile"))}</button>` : ""}
    </article>`;
  }).join("");
  return `<section class="panel online-live-panel"><h2>${esc(t("Playing now"))}</h2><div class="stack">${rows}</div></section>`;
}

function onlineFriendSearchResultsHtml() {
  const query = String(ui.online.friendSearchQuery || "").trim();
  if (!query) return `<p class="muted">${esc(t("Type a name to find people."))}</p>`;
  if (isOffline()) return `<p class="muted">${esc(t("Search needs an internet connection."))}</p>`;
  if (ui.online.friendSearchStatus === "loading") return `<p class="muted">${esc(t("Searching…"))}</p>`;
  if (ui.online.friendSearchStatus === "error") return `<p class="muted">${esc(t("Could not search right now."))}</p>`;
  const results = arr(ui.online.friendSearchResults);
  if (!results.length) return `<p class="muted">${esc(t("No people match that name."))}</p>`;
  return results.map((user) => {
    const relation = user.relation || "other";
    let action = `<button type="button" class="primary" data-act="online-friend-request" data-username="${esc(user.username || "")}">${esc(t("Add"))}</button>`;
    if (relation === "friend") action = `<span class="meta">${esc(t("Friends"))}</span>`;
    else if (relation === "pending") action = `<span class="meta">${esc(t("Pending"))}</span>`;
    return onlinePersonRow(user, action);
  }).join("");
}

function paintFriendSearchResults() {
  const host = document.getElementById("online-friend-search-results");
  if (host) host.innerHTML = onlineFriendSearchResultsHtml();
}

function restoreFriendSearchInput() {
  const input = document.getElementById("online-friend-user");
  if (!input) return;
  const want = ui.online.friendSearchQuery || "";
  if (input.value !== want) input.value = want;
}

async function runFriendSearch(query) {
  const seq = ++friendSearchSeq;
  const trimmed = String(query || "").trim();
  ui.online.friendSearchQuery = query;
  if (!trimmed) {
    ui.online.friendSearchResults = [];
    ui.online.friendSearchStatus = "";
    paintFriendSearchResults();
    return;
  }
  ui.online.friendSearchStatus = "loading";
  paintFriendSearchResults();
  try {
    const data = await onlineApi("/api/users/search?q=" + encodeURIComponent(trimmed), { quiet: true });
    if (seq !== friendSearchSeq) return;
    ui.online.friendSearchResults = arr(data && data.users);
    ui.online.friendSearchStatus = "ready";
  } catch (_) {
    if (seq !== friendSearchSeq) return;
    ui.online.friendSearchResults = [];
    ui.online.friendSearchStatus = "error";
  }
  paintFriendSearchResults();
}

function scheduleFriendSearch(value) {
  ui.online.friendSearchQuery = value;
  clearTimeout(friendSearchTimer);
  const trimmed = String(value || "").trim();
  if (!trimmed) {
    friendSearchSeq += 1;
    ui.online.friendSearchResults = [];
    ui.online.friendSearchStatus = "";
    paintFriendSearchResults();
    return;
  }
  friendSearchTimer = setTimeout(() => { runFriendSearch(value); }, 180);
}

function onlineFriendsHtml() {
  if (!onlineSignedIn()) return onlineAuthHtml();
  const friends = onlineVisibleFriends();
  const allFriends = arr(ui.online.friends);
  const pending = ui.online.pending;
  const incoming = pending.filter((item) => item.direction === "incoming");
  const outgoing = pending.filter((item) => item.direction === "outgoing");
  const suggestions = ui.online.ofFriends;
  const steamKnown = arr(ui.online.steamKnown);
  const friendRows = friends.length
    ? friends.map((item) => onlineFriendCard(item)).join("")
    : (ui.online.friendsLoaded
      ? (allFriends.length
        ? `<p class="muted">${esc(t("No friends match this filter."))}</p>`
        : `<p class="muted">${esc(t("No friends yet. Search for a name to add someone."))}</p>`)
      : (isOffline() ? savedTabEmptyHtml() : `<p class="muted">${esc(t("Loading friends…"))}</p>`));
  const statusFilter = ui.onlineFriendStatus || "all";
  const compare = ui.onlineFriendCompare || "hours";
  const filterBar = `<div class="filters online-friend-filters">
      <div class="online-friend-filter-group" role="group" aria-label="${esc(t("Friends"))}">
        <button type="button" class="${statusFilter === "all" ? "on" : ""}" data-act="online-friend-status" data-status="all">${esc(t("All"))}</button>
        <button type="button" class="${statusFilter === "playing" ? "on" : ""}" data-act="online-friend-status" data-status="playing">${esc(t("In a game"))}</button>
        <button type="button" class="${statusFilter === "idle" ? "on" : ""}" data-act="online-friend-status" data-status="idle">${esc(t("Idle"))}</button>
        <button type="button" class="${statusFilter === "offline" ? "on" : ""}" data-act="online-friend-status" data-status="offline">${esc(t("Offline"))}</button>
      </div>
      <div class="online-friend-compare" role="group" aria-labelledby="online-friend-compare-label">
        <span id="online-friend-compare-label" class="online-friend-compare-label">${esc(t("Compare"))}</span>
        <button type="button" class="${compare === "hours" ? "on" : ""}" data-act="online-friend-compare" data-compare="hours">${esc(t("Hours"))}</button>
        <button type="button" class="${compare === "games" ? "on" : ""}" data-act="online-friend-compare" data-compare="games">${esc(t("Games"))}</button>
        <button type="button" class="${compare === "session" ? "on" : ""}" data-act="online-friend-compare" data-compare="session">${esc(t("Session"))}</button>
      </div>
    </div>`;
  const incomingRows = incoming.length
    ? incoming.map((item) => onlinePersonRow(item.user, `
        <button type="button" class="primary" data-act="online-friend-accept" data-id="${esc(item.id)}">${esc(t("Accept"))}</button>
        <button type="button" class="ghost" data-act="online-friend-remove" data-id="${esc(item.id)}">${esc(t("Decline"))}</button>`)).join("")
    : "";
  const outgoingRows = outgoing.length
    ? outgoing.map((item) => onlinePersonRow(item.user, `
        <button type="button" class="ghost" data-act="online-friend-remove" data-id="${esc(item.id)}">${esc(t("Cancel"))}</button>`)).join("")
    : "";
  const suggestRows = suggestions.length
    ? suggestions.map((user) => onlinePersonRow(user, `
        <span class="meta">${esc(t("{n} mutual", { n: user.mutualFriendCount || 0 }))}</span>
        <button type="button" class="primary" data-act="online-friend-request" data-username="${esc(user.username || "")}">${esc(t("Add"))}</button>`)).join("")
    : `<p class="muted">${esc(t("No suggestions yet."))}</p>`;
  const steamRows = steamKnown.length
    ? steamKnown.map((user) => onlinePersonRow(user, `
        <span class="meta">${esc(user.steamName ? user.steamName : t("Steam friend"))}</span>
        <button type="button" class="primary" data-act="online-friend-request" data-username="${esc(user.username || "")}">${esc(t("Add"))}</button>`)).join("")
    : "";
  return `<div class="online-friends-layout">
    ${onlineLiveStripHtml()}
    <section class="panel online-friends-panel">
      <h2>${esc(t("Friends"))}</h2>
      <p class="meta online-friends-lead">${allFriends.length ? t(allFriends.length === 1 ? "{n} friend" : "{n} friends", { n: allFriends.length }) : t("Add people to see playtime and live games here.")}</p>
      ${filterBar}
      <div class="stack online-friends-stack">${friendRows}</div>
    </section>
    <div class="online-grid">
      <section class="panel online-friend-search-panel">
        <h2>${esc(t("Add friend"))}</h2>
        <label class="search online-friend-search">
          <span class="sr">${esc(t("Search people"))}</span>
          <input id="online-friend-user" type="search" placeholder="${esc(t("Search by name"))}" autocomplete="off" value="${esc(ui.online.friendSearchQuery || "")}" />
        </label>
        <div id="online-friend-search-results" class="stack online-friend-search-results">${onlineFriendSearchResultsHtml()}</div>
      </section>
      ${incomingRows || outgoingRows ? `<section class="panel"><h2>${esc(t("Pending"))}</h2><div class="stack">${incomingRows}${outgoingRows}</div></section>` : ""}
      ${steamRows ? `<section class="panel"><h2>${esc(t("People you already know"))}</h2><p class="meta">${esc(t("Steam friends who already have a PlayLog account."))}</p><div class="stack">${steamRows}</div></section>` : ""}
      <section class="panel">
        <h2>${esc(t("People you may know"))}</h2>
        <div class="stack">${suggestRows}</div>
      </section>
    </div>
  </div>`;
}

function onlineBoardRows(kind) {
  const boards = ui.online.leaderboards || {};
  if (boards[kind] && Array.isArray(boards[kind])) return boards[kind];
  if (kind === "hours") return ui.online.leaderboard || [];
  return [];
}

function onlineRankValue(row, kind) {
  // The signed-in row uses the same local logged total as the sidebar.
  if (row && row.isSelf && kind === "hours") return formatHours(totalSeconds());
  if (kind === "hours" || kind === "top_game" || kind === "today" || kind === "week") {
    return formatHours(row.totalSeconds != null ? row.totalSeconds : row.value);
  }
  if (row.label) return row.label;
  if (row.value != null) return String(row.value);
  if (row.totalSeconds != null) return formatHours(row.totalSeconds);
  if (row.gameCount != null) return String(row.gameCount);
  return "—";
}

function onlineRankMeta(row, kind) {
  const bits = ["@" + (row.username || "")];
  if (row.detail) bits.push(row.detail);
  else if (row.gameName) bits.push(row.gameName);
  else if (kind === "hours" && row.gameCount != null) bits.push(t("{n} games", { n: row.gameCount }));
  return bits.filter(Boolean).join(" · ");
}

function onlineRanksHtml() {
  if (!onlineSignedIn()) return onlineAuthHtml();
  const kind = ui.onlineBoard || "hours";
  const rows = onlineBoardRows(kind);
  const list = rows.length
    ? rows.map((row) => `<article class="online-row${row.isSelf ? " self" : ""}">
        <span class="online-rank">${esc(String(row.rank))}</span>
        ${onlineAvatar(row, "md")}
        <div class="grow"><strong>${esc(row.displayName || row.username)}</strong><p class="meta">${esc(onlineRankMeta(row, kind))}</p></div>
        <em>${esc(onlineRankValue(row, kind))}</em>
        <button type="button" class="ghost" data-act="online-lookup-user" data-username="${esc(row.username)}">${esc(t("Open"))}</button>
      </article>`).join("")
    : isOffline() ? savedTabEmptyHtml() : `<p class="muted">${esc(t("No ranks for this board yet. Sync your library from Account, keep playtime privacy on, and appear on leaderboards."))}</p>`;
  return `<div class="online-board">
    <div class="board-nav">
      <button type="button" data-act="online-scope" data-scope="global" class="${ui.onlineScope === "global" ? "on" : ""}">${esc(t("Global"))}</button>
      <button type="button" data-act="online-scope" data-scope="friends" class="${ui.onlineScope === "friends" ? "on" : ""}">${esc(t("Friends"))}</button>
    </div>
    <div class="board-nav online-board-kinds">
      ${ONLINE_BOARD_KINDS.map(([id, label]) =>
        `<button type="button" data-act="online-board" data-board="${id}" class="${kind === id ? "on" : ""}">${esc(t(label))}</button>`
      ).join("")}
    </div>
    <section class="panel"><div class="stack">${list}</div></section>
  </div>`;
}

function onlineFeedLabel(item) {
  const who = item.user ? (item.user.displayName || item.user.username) : t("Someone");
  const payload = item.payload || {};
  if (item.type === "now_playing") return t("{who} started playing {game}", { who: who, game: payload.gameName || t("a game") });
  if (item.type === "playtime_sync") return t("{who} synced {n} games", { who: who, n: payload.gameCount || 0 });
  if (item.type === "library_sync") return t("{who} pushed a cloud library", { who: who });
  if (item.type === "friend_request_sent") return payload.username ? t("{who} sent a friend request to @{user}", { who: who, user: payload.username }) : t("{who} sent a friend request", { who: who });
  if (item.type === "friend_accepted") return t("{who} accepted a friend request", { who: who });
  return t("{who} · {type}", { who: who, type: item.type || t("activity") });
}

function onlineFeedHtml() {
  if (!onlineSignedIn()) return onlineAuthHtml();
  const feed = ui.online.feed;
  const rows = feed.length
    ? feed.map((item) => `<article class="online-row${item.type === "now_playing" ? " is-live" : ""}">
        ${onlineAvatar(item.user, "md")}
        <div class="grow"><strong>${esc(onlineFeedLabel(item))}</strong><p class="meta">${esc(formatWhen(item.createdAt))}</p></div>
        ${item.user && item.user.username ? `<button type="button" class="ghost" data-act="online-lookup-user" data-username="${esc(item.user.username)}">${esc(t("Profile"))}</button>` : ""}
      </article>`).join("")
    : isOffline() ? savedTabEmptyHtml() : `<p class="muted">${esc(t("No online activity yet. Play a game while signed in, sync playtime, or add friends to fill the feed."))}</p>`;
  return `<div class="online-feed">${onlineLiveStripHtml()}<section class="panel"><div class="stack">${rows}</div></section></div>`;
}

function onlineHtml() {
  const tabs = [
    ["account", t("Account")],
    ["friends", t("Friends")],
    ["ranks", t("Ranks")],
    ["feed", t("Feed")]
  ];
  const body = {
    account: onlineAccountHtml,
    friends: onlineFriendsHtml,
    ranks: onlineRanksHtml,
    feed: onlineFeedHtml
  }[ui.onlineTab] || onlineAccountHtml;
  return `<div class="online board">
    <div class="board-nav">${tabs.map(([id, label]) => `<button type="button" data-act="online-tab" data-tab="${id}" class="${ui.onlineTab === id ? "on" : ""}">${esc(label)}</button>`).join("")}</div>
    ${body()}
  </div>`;
}

const ICONS = {
  pin: '<path d="M9.5 4h5l-.8 5.2 3.3 3.3H7l3.3-3.3zM12 12.5V20"/>',
  heart: '<path d="M12 19.3C7.2 15.8 4.3 13 4.3 9.6A4 4 0 0 1 12 7.9a4 4 0 0 1 7.7 1.7c0 3.4-2.9 6.2-7.7 9.7z"/>',
  close: '<path d="M6.5 6.5l11 11M17.5 6.5l-11 11"/>',
  play: '<path d="M8.5 5.8v12.4L18.3 12z"/>',
  grid: '<path d="M4.5 4.5h6v6h-6zM13.5 4.5h6v6h-6zM4.5 13.5h6v6h-6zM13.5 13.5h6v6h-6z"/>',
  list: '<path d="M4.5 7h15M4.5 12h15M4.5 17h15"/>',
  search: '<circle cx="11" cy="11" r="6"/><path d="M15.5 15.5 20 20"/>',
  lock: '<rect x="6" y="11" width="12" height="8.5" rx="2"/><path d="M8.8 11V8.2a3.2 3.2 0 0 1 6.4 0V11"/>'
};
function icon(name) {
  return `<svg class="icon icon-${name}" viewBox="0 0 24 24" aria-hidden="true">${ICONS[name]}</svg>`;
}

const ACH_MARK_SVG = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M7 4h10v5a5 5 0 0 1-10 0z"/><path d="M7 5.5H4.2c0 3 1.2 4.7 3.2 5M17 5.5h2.8c0 3-1.2 4.7-3.2 5M12 14v3.5M8.5 20h7"/></svg>';

function infoHtml(game) {
  const steam = game.platform === "steam" || game.appId;
  if (!steam) {
    return `<div class="section-label">${esc(t("Game info"))}</div><p class="muted">${esc(t("Steam keeps achievements and store details on this PC. Other stores do not, so those games stay on the time you log here."))}</p>`;
  }
  const info = ui.info && ui.info.gameId === game.id ? ui.info : null;
  if (!info) return `<div class="section-label">${esc(t("Game info"))}</div><p class="muted">${esc(t("Reading the Steam cache…"))}</p>`;
  const about = info.about ? `<p class="about">${esc(info.about)}</p>` : "";
  const maker = [info.developer, info.publisher].filter((part, index, list) => part && list.indexOf(part) === index).join(" · ");
  const list = arr(info.achievements);
  const ordered = list.slice().sort((a, b) => (b.unlocked === true) - (a.unlocked === true) || (a.unlocked === false) - (b.unlocked === false));
  const shown = ui.achAll ? ordered : ordered.slice(0, 6);
  const rows = shown.map((item) => {
    const mark = item.unlocked === true ? t("Unlocked") : item.unlocked === false ? t("Locked") : t("Not cached");
    return `<article class="ach${item.unlocked === true ? " on" : ""}"><span class="ach-mark">${ACH_MARK_SVG}${item.icon ? `<img alt="" src="${esc(item.icon)}" />` : ""}</span><div><strong>${esc(item.name || t("Achievement"))}</strong><p>${esc(item.description || "")}</p><span class="meta">${mark}${item.percent ? esc(t(" · {n}% of players", { n: item.percent })) : ""}</span></div></article>`;
  }).join("");
  const more = ordered.length > 6 ? `<button type="button" class="ghost" data-act="ach-all">${ui.achAll ? t("Show fewer") : t("Show all {n}", { n: ordered.length })}</button>` : "";
  const count = info.total ? t("{unlocked} of {total} unlocked", { unlocked: info.unlocked || 0, total: info.total }) : t("No achievement list");
  return `<div class="section-label">${esc(t("From Steam"))}</div>${maker ? `<p class="meta">${esc(maker)}</p>` : ""}${about}<div class="section-label">${esc(t("Achievements"))}</div><p class="meta">${esc(count)}</p>${isOffline() && list.some((item) => item.icon) ? `<p class="meta">${esc(t("Pictures that are not saved on this PC load when you reconnect."))}</p>` : ""}${rows || `<p class="muted">${esc(info.note || t("Nothing cached yet."))}</p>`}${more}`;
}

function drawerHtml(game) {
  const recent = sessions().filter((session) => session.gameId === game.id && session.source !== "import").sort((a, b) => new Date(b.startedAt) - new Date(a.startedAt)).slice(0, 8);
  const goal = game.goalHours ? Math.min(100, ((game.playtimeSeconds || 0) / 3600) / game.goalHours * 100) : 0;
  const canLaunch = (game.platform === "steam" && game.appId) || game.launchUrl || game.exePath || /^roblox$/i.test(String(game.name || "").trim());
  const flag = (act, name, on, label) => `<button type="button" class="icon-btn${on ? " on" : ""}" data-act="${act}" data-id="${esc(game.id)}" aria-pressed="${on ? "true" : "false"}" title="${esc(label)}" aria-label="${esc(label)}">${icon(name)}</button>`;
  return `
    <div class="drawer-head">
      <div class="meta"><span>${esc(platformText(game.platform))}</span>${game.appId ? `<span>${esc(t("App {id}", { id: game.appId }))}</span>` : ""}</div>
      <div class="drawer-tools">
        ${flag("fav", "heart", game.favorite, game.favorite ? t("Favorited") : t("Favorite"))}
        ${flag("pin", "pin", game.pinned, game.pinned ? t("Unpin") : t("Pin"))}
        <button type="button" class="icon-btn" data-act="close" title="${esc(t("Close"))}" aria-label="${esc(t("Close"))}">${icon("close")}</button>
      </div>
    </div>
    <button type="button" class="cover-search" data-act="find-cover" data-id="${esc(game.id)}" title="${esc(t("Search for a new cover"))}">${coverHtml(game.name, game.cover)}</button>
    <details class="cover-tools" ${ui.coverHits && ui.coverHits.id === game.id ? "open" : ""}>
      <summary>${esc(t("Cover search"))}</summary>
      <input id="cover-query" aria-label="${esc(t("Cover search"))}" value="${esc(ui.coverQueryId === game.id && ui.coverQuery ? ui.coverQuery : game.name)}" />
      <div class="actions">
        <button type="button" class="ghost" data-act="find-cover" data-id="${esc(game.id)}">${esc(t("Search for a new cover"))}</button>
        <button type="button" class="ghost" data-act="cover" data-id="${esc(game.id)}">${esc(t("From a file"))}</button>
      </div>
      ${coverPicksHtml(game)}
    </details>
    <input class="drawer-name" data-field="name" data-id="${esc(game.id)}" value="${esc(game.name)}" aria-label="${esc(t("Name"))}" />
    <div class="stars" role="group" aria-label="${esc(t("Rating"))}">${[1, 2, 3, 4, 5].map((star) => `<button type="button" class="${star <= (game.rating || 0) ? "on" : ""}" data-act="rate" data-id="${esc(game.id)}" data-value="${star}" aria-label="${esc(t("{n} star", { n: star }))}">${star <= (game.rating || 0) ? "★" : "☆"}</button>`).join("")}</div>
    <div class="seg">
      ${Object.keys(statusLabel).map((status) => `<button type="button" data-act="set-status" data-id="${esc(game.id)}" data-status="${status}" class="${game.status === status ? "on" : ""}">${esc(t(statusLabel[status]))}</button>`).join("")}
    </div>
    ${closedProcessWarningHtml(game, true)}
    <section class="drawer-time">
      <div class="drawer-total">
        <div><p class="big-time" data-pt="${esc(game.id)}" data-pt-mode="long">${esc(formatHoursLong(displayPlaytimeSeconds(game)))}</p><p class="meta">${esc(formatWhen(game.lastPlayed))}</p></div>
        <button type="button" class="primary" data-act="launch" data-id="${esc(game.id)}" ${canLaunch ? "" : "disabled"}>${icon("play")}${esc(t("Launch"))}</button>
      </div>
      ${game.goalHours ? `<div class="goal" title="${esc(t("Goal {n}h", { n: game.goalHours }))}"><i class="goal-fill" data-goal="${esc(game.id)}" style="width:${goal}%"></i></div>` : ""}
      <div class="time-form">
        <input id="time-date" type="date" value="${new Date().toISOString().slice(0, 10)}" aria-label="${esc(t("Date"))}" />
        <input id="time-h" type="number" min="0" max="999" placeholder="${esc(t("Hours"))}" aria-label="${esc(t("Hours"))}" />
        <input id="time-m" type="number" min="0" max="59" placeholder="${esc(t("Min"))}" aria-label="${esc(t("Minutes"))}" />
        <button type="button" class="ghost" data-act="save-time" data-id="${esc(game.id)}">${esc(t("Log"))}</button>
      </div>
      <div class="quick-time">
        <button type="button" class="ghost" data-act="quick-time" data-id="${esc(game.id)}" data-min="15">${esc(t("+15m"))}</button>
        <button type="button" class="ghost" data-act="quick-time" data-id="${esc(game.id)}" data-min="30">${esc(t("+30m"))}</button>
        <button type="button" class="ghost" data-act="quick-time" data-id="${esc(game.id)}" data-min="60">${esc(t("+1h"))}</button>
      </div>
    </section>
    ${infoHtml(game)}
    <div class="section-label">${esc(t("Sessions"))}</div>
    <div class="sessions">${recent.length ? recent.map((session) => sessionHtml(session, true)).join("") : `<p class="muted">${esc(t("No tracked sessions yet."))}</p>`}</div>
    <div class="drawer-fields">
      <div class="field-pair">
        <label class="field"><span>${esc(t("Goal hours"))}</span><input data-field="goalHours" data-id="${esc(game.id)}" type="number" min="0" step="1" value="${game.goalHours ?? ""}" placeholder="${esc(t("Optional"))}" /></label>
        <label class="field"><span>${esc(t("Steam App ID"))}</span><input data-field="appId" data-id="${esc(game.id)}" value="${esc(game.appId || "")}" /></label>
      </div>
      <label class="field"><span>${esc(t("Tags"))}</span><input data-field="tags" data-id="${esc(game.id)}" value="${esc((game.tags || []).join(", "))}" placeholder="rpg, co-op" /></label>
      <label class="field"><span>${esc(t("Notes"))}</span><textarea data-field="notes" data-id="${esc(game.id)}" rows="4" placeholder="${esc(t("What you liked, mods, where you left off"))}">${esc(game.notes || "")}</textarea></label>
      <div class="path-row"><div><span>${esc(t("Executable"))}</span><p class="path">${esc(game.exePath || t("Not linked"))}</p>${game.exePath && game.exeExists === false ? `<p class="warn">${esc(t("That file is missing. The game may have moved."))}</p>` : ""}</div><button type="button" class="ghost" data-act="browse-exe" data-id="${esc(game.id)}">${esc(t("Link exe"))}</button></div>
      <div class="path-row"><div><span>${esc(t("Install folder"))}</span><p class="path">${esc(game.installDir || t("Not set"))}</p>${game.installDir && game.installExists === false ? `<p class="warn">${esc(t("That folder is missing."))}</p>` : ""}</div><button type="button" class="ghost" data-act="browse-dir" data-id="${esc(game.id)}">${esc(t("Set folder"))}</button></div>
      ${!game.exePath && !game.installDir ? `<p class="warn">${esc(t("Auto-tracking starts once an exe or install folder is set. Steam games can still be launched from an App ID."))}</p>` : `<p class="muted">${esc(t("Time counts while a program from this folder is running."))}</p>`}
    </div>
    <div class="actions drawer-end">
      <button type="button" class="ghost" data-act="hide" data-id="${esc(game.id)}">${game.hidden ? t("Unhide") : t("Hide")}</button>
      ${ui.confirmId === game.id
        ? `<button type="button" class="danger" data-act="delete-game" data-id="${esc(game.id)}">${esc(t("Remove permanently"))}</button>`
        : `<button type="button" class="danger" data-act="delete-ask" data-id="${esc(game.id)}">${esc(t("Remove"))}</button>`}
    </div>
  `;
}

function builtinAchievements() {
  const list = games().filter((game) => !game.hidden);
  const played = trackedSessions();
  const completed = list.filter((game) => game.status === "completed").length;
  const hours = totalSeconds() / 3600;
  const weeks = weeklyUnlocks();
  const night = played.some((session) => new Date(session.startedAt).getHours() < 5);
  const days = playedDays();
  const weekend = [...days].some((time) => {
    const day = new Date(time);
    if (day.getDay() !== 6) return false;
    day.setDate(day.getDate() + 1);
    return days.has(day.getTime());
  });
  return [
    { id: "boot", title: t("First boot"), detail: t("Log a play session"), on: played.length > 0 },
    { id: "regular", title: t("Regular"), detail: t("Log 10 sessions"), on: played.length >= 10 },
    { id: "ten", title: t("Settling in"), detail: t("Log 10 hours"), on: hours >= 10 },
    { id: "hundred", title: t("Triple digits"), detail: t("Log 100 hours"), on: hours >= 100 },
    { id: "thousand", title: t("Four figures"), detail: t("Log 1,000 hours"), on: hours >= 1000 },
    { id: "shelf", title: t("Shelf starter"), detail: t("Keep 5 games"), on: list.length >= 5 },
    { id: "collector", title: t("Collector"), detail: t("Keep 20 games"), on: list.length >= 20 },
    { id: "credits", title: t("Credits"), detail: t("Complete a game"), on: completed >= 1 },
    { id: "finisher", title: t("Finisher"), detail: t("Complete 5 games"), on: completed >= 5 },
    { id: "roll", title: t("On a roll"), detail: t("Play 3 days in a row"), on: bestStreak() >= 3 },
    { id: "week", title: t("Week locked"), detail: t("Play 7 days in a row"), on: bestStreak() >= 7 },
    { id: "marathon", title: t("Marathon"), detail: t("One session of 3 hours"), on: played.some((session) => playedSeconds(session) >= 10800) },
    { id: "owl", title: t("Night owl"), detail: t("Start a session before 5am"), on: night },
    { id: "weekend", title: t("Weekend set"), detail: t("Play on Saturday and Sunday"), on: weekend },
    { id: "star", title: t("Starred"), detail: t("Favorite a game"), on: list.some((game) => game.favorite) },
    { id: "critic", title: t("Critic"), detail: t("Rate a game"), on: list.some((game) => game.rating > 0) },
    { id: "weekgoal", title: t("Week cleared"), detail: t("Hit this week's hour goal"), on: weeks.goal },
    { id: "spread", title: t("Spread out"), detail: t("Play 3 different games this week"), on: weeks.spread >= 3 }
  ];
}

function goalProgress(goal) {
  const game = goal.gameId && gameById(goal.gameId);
  if (goal.kind === "hours" && game) return (game.playtimeSeconds || 0) / 3600;
  if (goal.kind === "sessions" && game) return sessions().filter((session) => session.gameId === game.id && session.source !== "import").length;
  if (goal.kind === "complete" && game) return game.status === "completed" ? 1 : 0;
  if (goal.kind === "hours" && !game) return totalSeconds() / 3600;
  return Number(goal.progress) || 0;
}
function missionProgress(mission) {
  const game = mission.gameId && gameById(mission.gameId);
  if (mission.target > 0 && game) return (game.playtimeSeconds || 0) / 60;
  return mission.done ? (mission.target || 1) : (Number(mission.progress) || 0);
}

function recordsHtml() {
  const played = trackedSessions();
  let longest = null;
  played.forEach((session) => {
    if (!longest || playedSeconds(session) > playedSeconds(longest)) longest = session;
  });
  const days = [];
  const cursor = new Date();
  cursor.setHours(0, 0, 0, 0);
  const stats = savedStats();
  for (let i = 0; i < 120; i += 1) {
    const day = new Date(cursor);
    if (stats && stats.days && !statsSessionsIncomplete()) {
      days.push(Math.max(0, Number(stats.days[dayKey(day)]) || 0));
    } else {
      days.push(secondsOnDay(day));
    }
    cursor.setDate(cursor.getDate() - 1);
  }
  const biggest = Math.max(0, ...days);
  const ranked = games().filter((game) => !game.hidden).slice().sort((a, b) => displayPlaytimeSeconds(b) - displayPlaytimeSeconds(a));
  const top = ranked[0];
  const cards = [
    [t("Longest session"), longest ? formatHoursLong(playedSeconds(longest)) : "—", longest ? gameName(longest.gameId) : t("No live sessions yet")],
    [t("Biggest day"), biggest > 0 ? formatHoursLong(biggest) : "—", t("Last 120 days")],
    [t("Best streak"), bestStreak() ? t(bestStreak() === 1 ? "{n} day" : "{n} days", { n: bestStreak() }) : "—", t(streak() === 1 ? "Current {n} day" : "Current {n} days", { n: streak() })],
    [t("Most played"), top && displayPlaytimeSeconds(top) ? formatHours(displayPlaytimeSeconds(top)) : "—", top ? top.name : t("Empty library")],
    [t("Completed"), String(games().filter((game) => game.status === "completed").length), t("Marked finished")],
    [t("Sessions"), String(played.length), t("Not counting imports")]
  ];
  const manual = trackers().records.filter((item) => matchesQuery(item.title + " " + gameName(item.gameId) + " " + item.value));
  const manualHtml = manual.length ? manual.map((item) => `
    <article class="record">
      <span>${esc(gameName(item.gameId) || item.unit || t("Personal"))}</span>
      <strong>${esc(item.value || "—")}</strong>
      <em>${esc(item.title)}${item.notes ? " · " + esc(item.notes) : ""}</em>
      <div class="tile-actions"><button type="button" class="texty" data-act="tracker-delete" data-kind="records" data-id="${esc(item.id)}">${esc(t("Remove"))}</button></div>
    </article>`).join("") : `<p class="empty-tile">${esc(t("High scores, fastest clears, and other records you want to remember."))}</p>`;
  return `
    <div class="lane">
      <div>
        <div class="lane-head"><div><h2>${esc(t("From your library"))}</h2><p>${esc(t("Pulled from sessions and playtime."))}</p></div></div>
        <div class="record-grid">${cards.map(([label, value, note]) => `<article class="record"><span>${esc(label)}</span><strong>${esc(value)}</strong><em>${esc(note)}</em></article>`).join("")}</div>
        <div class="lane-head"><div><h2>${esc(t("Your records"))}</h2><p>${esc(t("Scores and clears you log yourself."))}</p></div></div>
        <div class="record-grid">${manualHtml}</div>
      </div>
      <form class="tile composer" data-act="tracker-add" data-kind="records">
        <div class="lane-head"><div><h2>${esc(t("Log a record"))}</h2><p>${esc(t("A score, time, or rank."))}</p></div></div>
        <input id="rec-title" placeholder="${esc(t("Title"))}" maxlength="80" />
        <div class="row"><input id="rec-value" placeholder="${esc(t("Value"))}" maxlength="40" /><input id="rec-unit" placeholder="${esc(t("Unit"))}" maxlength="24" /></div>
        ${gameSelect("rec-game")}
        <input id="rec-notes" placeholder="${esc(t("Note"))}" maxlength="120" />
        <button type="button" class="primary" data-act="tracker-add" data-kind="records">${esc(t("Save record"))}</button>
      </form>
    </div>`;
}

function badgeMark(on) {
  return `<i class="badge-mark">${on ? ACH_MARK_SVG : icon("lock")}</i>`;
}
function achievementsHtml() {
  const custom = trackers().achievements.filter((item) => matchesQuery(item.title + " " + item.detail));
  const builtin = builtinAchievements().filter((item) => matchesQuery(item.title + " " + item.detail));
  const unlocked = builtin.filter((item) => item.on).length + custom.filter((item) => item.done).length;
  const total = builtin.length + custom.length;
  const cards = builtin.map((item) => `<article class="badge ${item.on ? "on" : "off"}">${badgeMark(item.on)}<div><strong>${esc(item.title)}</strong><em class="meta">${esc(item.detail)}</em></div><span>${item.on ? t("Unlocked") : t("Locked")}</span></article>`).join("");
  const mine = custom.map((item) => `
    <article class="badge ${item.done ? "on" : "off"}">
      ${badgeMark(item.done)}
      <div><strong>${esc(item.title)}</strong><em class="meta">${esc(item.detail || t("Personal achievement"))}</em></div>
      <span>${item.done ? t("Awarded") : t("Not yet")}</span>
      <div class="tile-actions">
        <button type="button" class="ghost" data-act="tracker-done" data-kind="achievements" data-id="${esc(item.id)}" data-done="${item.done ? "0" : "1"}">${item.done ? t("Take back") : t("Award")}</button>
        <button type="button" class="texty" data-act="tracker-delete" data-kind="achievements" data-id="${esc(item.id)}">${esc(t("Remove"))}</button>
      </div>
    </article>`).join("");
  return `
    <div class="lane">
      <div>
        <div class="lane-head"><div><h2>${esc(t("Achievements"))}</h2><p>${esc(t("{unlocked} of {total} unlocked.", { unlocked: unlocked, total: total }))}</p></div></div>
        <div class="meter badge-meter"><span style="width:${total ? (unlocked / total * 100).toFixed(1) : 0}%"></span></div>
        <div class="badge-grid">${cards}${mine}</div>
      </div>
      <form class="tile composer">
        <div class="lane-head"><div><h2>${esc(t("Personal badge"))}</h2><p>${esc(t("Something the library cannot see."))}</p></div></div>
        <input id="ach-title" placeholder="${esc(t("Title"))}" maxlength="80" />
        <input id="ach-detail" placeholder="${esc(t("How you earn it"))}" maxlength="120" />
        <button type="button" class="primary" data-act="tracker-add" data-kind="achievements">${esc(t("Add achievement"))}</button>
      </form>
    </div>`;
}

function playedThisWeek(start, next) {
  const from = start || weekStart(0);
  const until = next || weekStart(1);
  const visible = new Set(games().filter((game) => game && !game.hidden).map((game) => game.id));
  const ids = new Set();
  sessions().forEach((session) => {
    if (!session || session.source === "import" || !session.gameId || !visible.has(session.gameId)) return;
    if (session.endedAt && !playedAtLeast(session, 30)) return;
    if (!session.startedAt) return;
    const when = new Date(session.startedAt);
    const end = new Date(when.getTime() + playedSeconds(session) * 1000);
    if ((when >= from || end > from) && when < until) ids.add(session.gameId);
  });
  games().forEach((game) => {
    if (!game || !visible.has(game.id) || !game.lastPlayed) return;
    const when = new Date(game.lastPlayed);
    if (when >= from && when < until) ids.add(game.id);
  });
  const active = ui.snap && ui.snap.activeGameId;
  if (active && visible.has(active)) ids.add(active);
  return ids;
}
function weekStart(offset, from) {
  const now = from || new Date();
  const monday = new Date(now.getFullYear(), now.getMonth(), now.getDate() - ((now.getDay() + 6) % 7) + (offset || 0) * 7);
  monday.setHours(0, 0, 0, 0);
  return monday;
}
function secondsBetween(start, end, gameId) {
  return sessions().reduce((sum, session) => {
    if (!session || session.source === "import" || !session.startedAt) return sum;
    if (gameId && session.gameId !== gameId) return sum;
    const began = new Date(session.startedAt).getTime();
    const finished = began + playedSeconds(session) * 1000;
    const overlap = Math.min(finished, end ? end.getTime() : finished) - Math.max(began, start.getTime());
    return overlap > 0 ? sum + overlap / 1000 : sum;
  }, 0);
}
function weekGoalHours(lastWeekSeconds) {
  return Math.max(2, lastWeekSeconds > 0 ? Math.round(lastWeekSeconds / 3600) : 5);
}
/** Weekly unlocks are earned for good: any week that met the condition counts, not only the current one. */
function weeklyUnlocks() {
  const visible = new Set(games().filter((game) => game && !game.hidden).map((game) => game.id));
  const current = weekStart(0).getTime();
  const weeks = new Map();
  sessions().forEach((session) => {
    if (!session || session.source === "import" || !session.startedAt) return;
    const began = new Date(session.startedAt).getTime();
    if (Number.isNaN(began)) return;
    const finished = began + playedSeconds(session) * 1000;
    const counts = visible.has(session.gameId) && (!session.endedAt || playedAtLeast(session, 30));
    let monday = weekStart(0, new Date(began));
    while (monday.getTime() <= current) {
      const next = weekStart(1, monday);
      const week = weeks.get(monday.getTime()) || { seconds: 0, games: new Set() };
      week.seconds += Math.max(0, Math.min(finished, next.getTime()) - Math.max(began, monday.getTime())) / 1000;
      if (counts) week.games.add(session.gameId);
      weeks.set(monday.getTime(), week);
      if (finished <= next.getTime()) break;
      monday = next;
    }
  });
  let goal = false;
  let spread = playedThisWeek().size;
  weeks.forEach((week, time) => {
    const last = weeks.get(weekStart(-1, new Date(time)).getTime());
    if (week.seconds / 3600 >= weekGoalHours(last ? last.seconds : 0)) goal = true;
    spread = Math.max(spread, week.games.size);
  });
  return { goal, spread };
}
function nextMilestone(hours) {
  const steps = [1, 5, 10, 20, 50, 100, 150, 200, 250, 300, 400, 500, 750, 1000, 1500, 2000];
  for (let i = 0; i < steps.length; i += 1) if (hours < steps[i]) return steps[i];
  return Math.ceil((hours + 1) / 500) * 500;
}
function trackedGames() {
  return games().filter((game) => game && !game.hidden);
}
function goalCard(title, meta, current, target, gameId) {
  const safe = target > 0 ? target : 1;
  const pct = Math.min(100, Math.max(0, current / safe * 100));
  const done = current >= safe;
  return `<article class="tile${done ? " done" : ""}"><div class="tile-top"><h3>${esc(title)}</h3>${done ? `<span class="done-mark">${esc(t("Done"))}</span>` : ""}</div><p class="meta">${esc(meta)}</p><div class="meter"><span style="width:${pct}%"></span></div>${gameId ? `<div class="tile-actions"><button type="button" class="ghost" data-act="open" data-id="${esc(gameId)}">${esc(t("Open game"))}</button></div>` : ""}</article>`;
}
function goalsHtml() {
  const start = weekStart(0);
  const next = weekStart(1);
  const last = weekStart(-1);
  const thisWeek = secondsBetween(start, next);
  const lastWeek = secondsBetween(last, start);
  const targetHours = weekGoalHours(lastWeek);
  const cards = [];
  cards.push(goalCard(
    t("Play {n}h this week", { n: targetHours }),
    t("{hours} of {n}h", { hours: formatHours(thisWeek), n: targetHours }) + (lastWeek > 0 ? t(" · last week was {hours}", { hours: formatHours(lastWeek) }) : ""),
    thisWeek / 3600,
    targetHours
  ));
  const recent = trackedGames()
    .filter((game) => game.status !== "completed" && game.status !== "dropped" && (game.playtimeSeconds || 0) > 0)
    .slice()
    .sort((a, b) => new Date(b.lastPlayed || 0) - new Date(a.lastPlayed || 0))
    .slice(0, 3);
  recent.forEach((game) => {
    const hours = (game.playtimeSeconds || 0) / 3600;
    const goal = game.goalHours && game.goalHours > hours ? game.goalHours : nextMilestone(hours);
    cards.push(goalCard(
      t("Reach {n}h in {game}", { n: goal, game: game.name }),
      t("{hours} of {n}h", { hours: formatHours(game.playtimeSeconds), n: goal }),
      hours,
      goal,
      game.id
    ));
  });
  const finish = trackedGames()
    .filter((game) => game.status === "backlog" && (game.playtimeSeconds || 0) >= 3600)
    .sort((a, b) => (b.playtimeSeconds || 0) - (a.playtimeSeconds || 0))[0];
  if (finish) {
    cards.push(goalCard(
      t("Finish {game}", { game: finish.name }),
      t("{hours} logged · mark it completed in the game panel when you are done", { hours: formatHours(finish.playtimeSeconds) }),
      finish.status === "completed" ? 1 : 0,
      1,
      finish.id
    ));
  }
  return `
    <div>
      <div class="lane-head"><div><h2>${esc(t("Goals"))}</h2><p>${esc(t("Built from this week's time and the games you are actually playing."))}</p></div></div>
      <div class="tile-grid">${cards.length ? cards.join("") : `<p class="empty-tile">${esc(t("Add a game and play it. Goals show up from that time."))}</p>`}</div>
    </div>`;
}

function missionsHtml() {
  const start = weekStart(0);
  const next = weekStart(1);
  const last = weekStart(-1);
  const weekIds = playedThisWeek(start, next);
  const names = [...weekIds].map((id) => gameName(id)).filter(Boolean);
  const shown = names.slice(0, 3);
  const extra = names.length - shown.length;
  const cards = [];
  cards.push(goalCard(
    t("Play 3 different games"),
    t("{n} of 3 this week", { n: weekIds.size }) + (shown.length ? " · " + shown.join(", ") + (extra > 0 ? " +" + extra : "") : ""),
    weekIds.size,
    3
  ));
  const focus = trackedGames()
    .filter((game) => game.status === "playing" || game.status === "backlog")
    .slice()
    .sort((a, b) => new Date(b.lastPlayed || 0) - new Date(a.lastPlayed || 0))[0];
  if (focus) {
    const minutes = secondsBetween(start, next, focus.id) / 60;
    cards.push(goalCard(t("Spend 45 minutes in {game}", { game: focus.name }), t("{n} of 45 min this week", { n: Math.floor(minutes) }), minutes, 45, focus.id));
  }
  const staleCut = Date.now() - 21 * 86400000;
  const stale = trackedGames()
    .filter((game) => (game.status === "playing" || game.status === "backlog") && game.lastPlayed && new Date(game.lastPlayed).getTime() < staleCut)
    .sort((a, b) => new Date(a.lastPlayed) - new Date(b.lastPlayed))[0];
  if (stale && (!focus || stale.id !== focus.id)) {
    const minutes = secondsBetween(start, next, stale.id) / 60;
    cards.push(goalCard(t("Come back to {game}", { game: stale.name }), t("Last played {when} · {n} of 20 min", { when: formatWhen(stale.lastPlayed), n: Math.floor(minutes) }), minutes, 20, stale.id));
  }
  const lastWeek = secondsBetween(last, start);
  const thisWeek = secondsBetween(start, next);
  if (lastWeek >= 1800) {
    cards.push(goalCard(t("Beat last week"), t("{hours} this week · last week was {last}", { hours: formatHours(thisWeek), last: formatHours(lastWeek) }), thisWeek, lastWeek));
  }
  return `
    <div>
      <div class="lane-head"><div><h2>${esc(t("Missions"))}</h2><p>${esc(t("This week, from your library. They complete on their own."))}</p></div></div>
      <div class="tile-grid">${cards.join("")}</div>
    </div>`;
}

function countersHtml() {
  const items = trackers().counters.filter((item) => matchesQuery(item.title + " " + gameName(item.gameId)));
  const cards = items.map((item) => `
    <article class="tile counter">
      <div><h3>${esc(item.title)}</h3><p class="meta">${esc(gameName(item.gameId) || t("Counter"))}</p></div>
      <b>${esc(String(item.count || 0))}</b>
      <div class="stepper">
        <button type="button" data-act="tracker-step" data-kind="counters" data-id="${esc(item.id)}" data-delta="-1">−</button>
        <button type="button" data-act="tracker-step" data-kind="counters" data-id="${esc(item.id)}" data-delta="1">+</button>
        <button type="button" class="texty" data-act="tracker-delete" data-kind="counters" data-id="${esc(item.id)}">${esc(t("Remove"))}</button>
      </div>
    </article>`).join("");
  return `
    <div class="lane">
      <div class="stack">
        <div class="lane-head"><div><h2>${esc(t("Counters"))}</h2><p>${esc(t("Deaths, runs, chapters, wins."))}</p></div></div>
        ${cards || `<p class="empty-tile">${esc(t("No counters yet."))}</p>`}
      </div>
      <form class="tile composer">
        <div class="lane-head"><div><h2>${esc(t("New counter"))}</h2><p>${esc(t("Tap plus and minus while you play."))}</p></div></div>
        <input id="cnt-title" placeholder="${esc(t("Title"))}" maxlength="80" />
        ${gameSelect("cnt-game")}
        <button type="button" class="primary" data-act="tracker-add" data-kind="counters">${esc(t("Add counter"))}</button>
      </form>
    </div>`;
}

function boardHtml() {
  const tabs = [
    ["records", t("Records")],
    ["achievements", t("Achievements")],
    ["goals", t("Goals")],
    ["missions", t("Missions")],
    ["counters", t("Counters")]
  ];
  const body = {
    records: recordsHtml,
    achievements: achievementsHtml,
    goals: goalsHtml,
    missions: missionsHtml,
    counters: countersHtml
  }[ui.board] || recordsHtml;
  return `<div class="board"><div class="board-nav">${tabs.map(([id, label]) => `<button type="button" data-act="board" data-board="${id}" class="${ui.board === id ? "on" : ""}">${esc(label)}</button>`).join("")}</div>${body()}</div>`;
}

function updateChrome() {
  applyShellLanguage();
  const titles = {
    library: [t("Library"), t("Your games")],
    board: [t("Board"), t("Records & goals")],
    activity: [t("Activity"), t("Recent sessions")],
    online: [t("Online"), onlineSignedIn() ? ("@" + ((ui.online.profile && ui.online.profile.username) || "account")) : t("Accounts & friends")],
    add: [t("Add"), t("Grow the library")],
    settings: [t("Settings"), t("Presence & covers")],
    feedback: [t("Feedback"), t("Bugs, ideas, and contact")]
  };
  const title = titles[ui.view] || titles.library;
  document.getElementById("kicker").textContent = title[0];
  document.getElementById("title").textContent = title[1];
  document.getElementById("search-wrap").hidden = ui.view === "add" || ui.view === "settings" || ui.view === "online" || ui.view === "feedback";
  document.querySelectorAll(".nav-links button").forEach((button) => {
    button.classList.toggle("active", button.dataset.view === ui.view);
  });
  paintNet();
  paintThemes();
  const week = weekSeconds();
  const run = streak();
  document.getElementById("nav-stats").innerHTML = `
    <strong data-nav-week>${esc(formatHours(week))}</strong><span>${esc(t("this week"))}</span>
    <div class="split"><div><b data-nav-total>${esc(formatHours(totalSeconds()))}</b><span title="${esc(t("Steam games use Steam cache hours. Other games use Playlog totals."))}">${esc(t("logged"))}</span></div><div><b data-streak>${run}</b><span>${esc(t("day streak"))}</span></div></div>`;
}

function editingText(root) {
  const active = document.activeElement;
  if (!active || !active.closest || !root || !active.closest(root)) return false;
  if (active.matches("textarea")) return true;
  if (!active.matches("input")) return false;
  const type = (active.getAttribute("type") || "text").toLowerCase();
  return type === "text" || type === "search" || type === "number" || type === "url" || type === "email" || type === "";
}
function stashViewPane(host) {
  if (!host || !ui.builtView || !host.childNodes.length) return;
  const wrap = document.createElement("div");
  wrap.className = "view-pane";
  wrap.dataset.view = ui.builtView;
  wrap.dataset.key = ui.builtKey || "";
  wrap.dataset.scroll = String(host.scrollTop || 0);
  while (host.firstChild) wrap.appendChild(host.firstChild);
  ui.panes[ui.builtView] = wrap;
}
function takeViewPane(name, key) {
  const wrap = ui.panes[name];
  if (!wrap || wrap.dataset.key !== key) return null;
  delete ui.panes[name];
  return wrap;
}
function clearViewPanes() {
  ui.panes = Object.create(null);
}
function render(force) {
  updateChrome();
  paintThemes();
  warmLibraryCovers();
  const host = document.getElementById("view");
  const name = ui.view;
  const key = viewKey(name);
  const switched = ui.builtView !== name;
  const keyChanged = key !== ui.builtKey;
  // Unsaved profile text also counts, so a connection change does not rebuild the form over it.
  const editing = editingText("#view") ||
    (name === "online" && !switched && ui.onlineTab === "account" && ui.online.accountEdited);
  const pages = { library: libraryHtml, board: boardHtml, activity: activityHtml, online: onlineHtml, add: addHtml, settings: settingsHtml, feedback: feedbackHtml };

  if (switched && !force) {
    stashViewPane(host);
    const reused = takeViewPane(name, key);
    if (reused) {
      while (host.firstChild) host.removeChild(host.firstChild);
      while (reused.firstChild) host.appendChild(reused.firstChild);
      host.scrollTop = Number(reused.dataset.scroll || 0);
      ui.builtView = name;
      ui.builtKey = key;
      if (name === "add") {
        mountScan();
        mountProcs();
      }
      patchLive();
      syncDrawer(false);
      if (name === "library") {
        syncLibraryWindow();
        queueLibraryWindow();
      }
      return;
    }
  }

  if ((force || !editing) && (force || switched || (name !== "add" && keyChanged))) {
    if (switched) stashViewPane(host);
    if (force) clearViewPanes();
    const top = host.scrollTop;
    host.innerHTML = (pages[name] || libraryHtml)();
    if (!switched) host.scrollTop = top;
    ui.builtView = name;
    ui.builtKey = key;
    delete ui.panes[name];
    if (name === "add") {
      mountScan();
      mountProcs();
    }
    if (name === "online") restoreFriendSearchInput();
  }
  patchLive();
  syncDrawer(force);
  if (name === "library") {
    syncLibraryWindow();
    queueLibraryWindow();
  }
}

function tickLiveClocks() {
  if (!ui.snap) return;
  const now = Date.now();
  if (!ui.liveAnchorAt) {
    ui.liveAnchorAt = now;
    return;
  }
  let gained = Math.floor((now - ui.liveAnchorAt) / 1000);
  if (gained < 1) return;
  if (gained > 5) gained = 5;
  ui.liveAnchorAt += gained * 1000;
  let any = false;
  sessions().forEach((session) => {
    if (!session || session.endedAt || session.source !== "auto") return;
    session.seconds = Math.max(0, Math.floor(Number(session.seconds) || 0) + gained);
    const game = gameById(session.gameId);
    if (game) game.playtimeSeconds = Math.max(0, Math.floor(Number(game.playtimeSeconds) || 0) + gained);
    any = true;
  });
  if (any && !document.hidden && (typeof document.hasFocus !== "function" || document.hasFocus())) patchLive();
}

function patchOnlineLive() {
  document.querySelectorAll("[data-online-clock]").forEach((el) => {
    el.textContent = formatClock(liveElapsedSeconds({
      startedAt: el.dataset.onlineClock || "",
      sessionSeconds: el.dataset.onlineSec || 0,
      updatedAt: el.dataset.onlineUpdated || ""
    }));
  });
}

function patchLive() {
  document.querySelectorAll("[data-pt]").forEach((el) => {
    const game = gameById(el.dataset.pt);
    if (!game) return;
    const shown = displayPlaytimeSeconds(game);
    el.textContent = el.dataset.ptMode === "long" ? formatHoursLong(shown) : formatHours(shown);
  });
  document.querySelectorAll("[data-live]").forEach((el) => {
    const game = gameById(el.dataset.live);
    const session = game && openSession(game.id);
    const active = ui.snap && ui.snap.activeGameId === (game && game.id);
    el.textContent = active && session ? t("Live {clock}", { clock: formatClock(session.seconds) }) : "";
  });
  patchOnlineLive();
  document.querySelectorAll("[data-game]").forEach((el) => {
    el.classList.toggle("is-live", !!(ui.snap && el.dataset.game === ui.snap.activeGameId));
  });
  document.querySelectorAll("[data-goal]").forEach((el) => {
    const game = gameById(el.dataset.goal);
    if (!game || !game.goalHours) return;
    el.style.width = Math.min(100, ((game.playtimeSeconds || 0) / 3600) / game.goalHours * 100) + "%";
  });
  document.querySelectorAll("[data-sec]").forEach((el) => {
    const session = sessions().find((item) => item.id === el.dataset.sec);
    if (session) el.textContent = formatHoursLong(playedSeconds(session));
  });
  const days = last7();
  const values = days.map(secondsOnDay);
  const max = Math.max(1, ...values);
  document.querySelectorAll("[data-day]").forEach((el) => {
    const index = days.findIndex((day) => dayKey(day) === el.dataset.day);
    if (index < 0) return;
    const bar = el.querySelector("span");
    if (bar) bar.style.setProperty("--v", String(values[index] > 0 ? Math.max(values[index] / max, 0.14) : 0));
  });
  document.querySelectorAll("[data-week-total]").forEach((el) => { el.textContent = formatHoursLong(weekSeconds()); });
  const navWeek = document.querySelector("[data-nav-week]");
  if (navWeek) navWeek.textContent = formatHours(weekSeconds());
  const navTotal = document.querySelector("[data-nav-total]");
  if (navTotal) navTotal.textContent = formatHours(totalSeconds());
  const discordLine = document.getElementById("discord-line");
  const discord = ui.snap && ui.snap.discord;
  if (discordLine) {
    discordLine.hidden = !(discord && discord.enabled);
    if (discord && discord.enabled) discordLine.textContent = discord.connected ? t("Discord presence is live") : (discord.error || t("Not connected yet"));
  }
  document.querySelectorAll('[data-act="discord-toggle"]').forEach((el) => {
    const on = !!(discord && discord.enabled);
    el.classList.toggle("on", on);
    el.setAttribute("aria-pressed", on ? "true" : "false");
  });
  document.querySelectorAll("[data-discord-status]").forEach((el) => {
    if (!discord) return;
    el.textContent = discord.connected ? t("Connected") : (discord.error || t("Not connected yet"));
  });
  patchYearlyRecap();
  syncNow();
}

function syncNow() {
  const bar = document.getElementById("nowbar");
  const id = ui.snap && ui.snap.activeGameId;
  const game = id && gameById(id);
  if (!game) {
    bar.hidden = true;
    bar.innerHTML = "";
    bar.dataset.id = "";
    document.body.classList.remove("has-now");
    return;
  }
  const session = openSession(game.id);
  const clock = session ? formatClock(session.seconds) : "";
  const detail = ui.snap && ui.snap.activeGameDetail ? String(ui.snap.activeGameDetail).trim().slice(0, 200) : "";
  bar.hidden = false;
  document.body.classList.add("has-now");
  if (bar.dataset.id !== game.id) {
    bar.dataset.id = game.id;
    bar.innerHTML = `${coverHtml(game.name, game.cover, true)}<div class="grow"><strong>${esc(game.name)}</strong><span class="meta" data-detail>${detail ? esc(detail) : t("Playing now")}</span></div><em data-clock>${esc(clock)}</em><button type="button" class="primary" data-act="open" data-id="${esc(game.id)}">${esc(t("Open"))}</button>`;
  } else {
    const clockEl = bar.querySelector("[data-clock]");
    if (clockEl) clockEl.textContent = clock;
    const detailEl = bar.querySelector("[data-detail]");
    if (detailEl) detailEl.textContent = detail || t("Playing now");
  }
}

function syncDrawer(force) {
  const drawer = document.getElementById("drawer");
  const backdrop = document.getElementById("backdrop");
  const game = selected();
  if (!game) {
    drawer.classList.remove("open");
    drawer.setAttribute("aria-hidden", "true");
    backdrop.hidden = true;
    ui.drawerToken = "";
    return;
  }
  if (force && !editingText("#drawer")) ui.drawerToken = "";
  const recent = sessions().filter((session) => session.gameId === game.id).map((session) => session.id + ":" + (session.endedAt || "open") + ":" + Math.floor((session.seconds || 0) / 30)).join(",");
  const picks = ui.coverHits && ui.coverHits.id === game.id ? ui.coverHits.matches.length + ":" + (ui.coverHits.token || "") : "";
  const infoStamp = ui.info && ui.info.gameId === game.id ? [ui.info.unlocked, ui.info.total, ui.achAll ? 1 : 0, (ui.info.about || "").length, arr(ui.info.achievements).filter((item) => item.icon).length, isOffline() ? 1 : 0].join(":") : "wait";
  const token = [currentLang(), game.id, game.status, hasClosedProcessWarning(game) ? 1 : 0, game.rating, game.favorite, game.pinned, game.hidden, game.cover, game.exePath, game.installDir, game.exeExists, game.installExists, (game.tags || []).join(","), game.goalHours, game.steamPlaytimeSeconds == null ? "" : game.steamPlaytimeSeconds, ui.confirmId, recent, infoStamp, picks].join("|");
  if (!editingText("#drawer") && token !== ui.drawerToken) {
    const same = drawer.dataset.id === game.id;
    const searchOpen = same && !!drawer.querySelector(".cover-tools[open]");
    drawer.innerHTML = drawerHtml(game);
    drawer.dataset.id = game.id;
    if (searchOpen) drawer.querySelector(".cover-tools").open = true;
    if (!same) drawer.scrollTop = 0;
    ui.drawerToken = token;
  }
  drawer.classList.add("open");
  drawer.setAttribute("aria-hidden", "false");
  backdrop.hidden = false;
}

// Narrow windows fold the sidebar extras behind a button. Wide windows always show them.
function setNavOpen(open) {
  document.body.classList.toggle("nav-open", open);
  const more = document.getElementById("nav-more");
  if (more) more.setAttribute("aria-expanded", open ? "true" : "false");
}

function setView(view) {
  setNavOpen(false);
  ui.view = view;
  const page = document.getElementById("view");
  if (page) {
    page.classList.remove("view-in");
    void page.offsetWidth;
    page.classList.add("view-in");
  }
  if (view === "add") loadProcesses();
  if (view === "online" && ui.online.token) {
    if (!ui.online.user) hydrateOnlineFromCache();
    if (ui.onlineTab === "account" && !onlineProfileReady()) loadOnlineProfileNow();
    refreshOnline(!onlineAccountWarm(), { tab: ui.onlineTab, revalidate: true });
  }
  // Soft render keeps warm panes (and their loaded cover imgs) across tab switches.
  render(false);
}
const BOOT_MIN_MS = 360;
const BOOT_MAX_MS = 900;
const EXIT_MS = 520;

function markBootReady() {
  if (ui.bootReady) return;
  ui.bootReady = true;
  const elapsed = Date.now() - (ui.bootStartedAt || Date.now());
  const wait = Math.max(0, BOOT_MIN_MS - elapsed);
  setTimeout(finishBoot, wait);
}

function finishBoot() {
  const boot = document.getElementById("boot");
  if (!boot || boot.classList.contains("hide")) return;
  boot.classList.add("hide");
  setTimeout(() => { if (boot.parentNode) boot.remove(); }, 420);
  maybeShowStartupUpdate();
  scheduleDeferredBootWork();
}

function scheduleDeferredBootWork() {
  if (ui.bootDeferred) return;
  ui.bootDeferred = true;
  const run = () => {
    if (ui.exiting) return;
    Promise.resolve(onlineSessionBoot).catch(() => {}).then(() => {
      if (ui.exiting) return;
      checkUpdate(false, { quiet: false });
      if (ui.online.token) refreshOnline(!onlineAccountWarm(), { tab: "account", revalidate: true });
    });
  };
  if (typeof requestIdleCallback === "function") {
    requestIdleCallback(run, { timeout: 2200 });
  } else {
    setTimeout(run, 420);
  }
}

function ensureExitLayer() {
  let layer = document.getElementById("exit");
  if (layer) return layer;
  layer = document.createElement("div");
  layer.id = "exit";
  layer.className = "exit";
  layer.setAttribute("role", "status");
  layer.setAttribute("aria-live", "polite");
  layer.setAttribute("aria-label", "Closing Playlog");
  layer.innerHTML = [
    '<div class="exit-flow" aria-hidden="true"></div>',
    '<div class="exit-glass">',
    '<div class="exit-lockup">',
    '<span class="exit-mark"><img src="/favicon.svg" alt="" /></span>',
    "<strong>Playlog</strong>",
    "<em>See you next session</em>",
    "</div></div>"
  ].join("");
  document.body.appendChild(layer);
  return layer;
}

window.playlogBeginExit = function playlogBeginExit() {
  if (ui.exiting) return true;
  ui.exiting = true;
  document.body.classList.add("exiting");
  const boot = document.getElementById("boot");
  if (boot) boot.classList.add("hide");
  const layer = ensureExitLayer();
  void layer.offsetWidth;
  layer.classList.add("show");
  return true;
};
function closeDrawer() {
  ui.selectedId = null;
  ui.confirmId = "";
  syncDrawer();
}

function payloadFrom(candidate, extra) {
  return Object.assign({
    name: candidate.name,
    platform: candidate.platform || "manual",
    appId: candidate.appId || "",
    installDir: candidate.installDir || "",
    exePath: candidate.exePath || "",
    exeNames: candidate.exeNames || [],
    launchUrl: candidate.launchUrl || "",
    cover: candidate.cover || "",
    playtimeMinutes: candidate.playtimeMinutes || 0,
    lastPlayedUnix: candidate.lastPlayedUnix || null,
    tags: candidate.tags || [],
    installed: candidate.installed !== false,
    fromScan: true
  }, extra || {});
}

async function importGames(list) {
  if (!list.length) { toast(t("Select a game first.")); return; }
  const snap = await mutate("/api/import", { method: "POST", body: { games: list } });
  if (!snap) return;
  const added = snap.added || 0;
  const skipped = snap.skipped || 0;
  toast(added ? (skipped ? t("Added {n}, skipped {skipped}", { n: added, skipped: skipped }) : t("Added {n}", { n: added })) : t("Already in the library"));
  ui.picked.clear();
  if (ui.scanGames.length) {
    ui.scanGames = ui.scanGames.map((game) => ({ ...game, already: game.already || list.some((item) => item.name === game.name && item.platform === game.platform) }));
    mountScan();
  }
}

async function loadProcesses() {
  try {
    const data = await api("/api/processes");
    ui.processes = arr(data.processes);
    mountProcs();
  } catch (error) {
    toast(error.message);
  }
}

function scheduleFind(value) {
  clearTimeout(findTimer);
  findTimer = setTimeout(async () => {
    const box = document.getElementById("hits");
    if (!box) return;
    if (!value.trim()) { box.innerHTML = ""; ui.hits = []; return; }
    try {
      const data = await api("/api/search?q=" + encodeURIComponent(value.trim()));
      ui.hits = arr(data.matches);
      const current = document.getElementById("hits");
      if (current) current.innerHTML = hitsHtml(ui.hits);
    } catch (error) {
      toast(error.message);
    }
  }, 280);
}

function scheduleField(input) {
  const id = input.dataset.id;
  const field = input.dataset.field;
  const key = id + ":" + field;
  clearTimeout(fieldTimers[key]);
  fieldTimers[key] = setTimeout(() => commitField(input), 450);
}
function commitField(input) {
  const id = input.dataset.id;
  const field = input.dataset.field;
  if (!id || !field) return;
  let value = input.value;
  if (field === "goalHours") value = value === "" ? null : Number(value);
  if (field === "tags") value = value.split(",").map((tag) => tag.trim()).filter(Boolean);
  mutate("/api/games/" + id, { method: "PATCH", body: { [field]: value } });
}

function fieldValue(id) {
  const el = document.getElementById(id);
  return el ? String(el.value || "").trim() : "";
}
async function addTracker(kind) {
  let body = null;
  if (kind === "records") {
    body = { title: fieldValue("rec-title"), value: fieldValue("rec-value"), unit: fieldValue("rec-unit"), gameId: fieldValue("rec-game"), notes: fieldValue("rec-notes") };
  } else if (kind === "achievements") {
    body = { title: fieldValue("ach-title"), detail: fieldValue("ach-detail"), done: true };
  } else if (kind === "goals") {
    body = { title: fieldValue("goal-title"), kind: fieldValue("goal-kind") || "hours", target: Number(fieldValue("goal-target") || 1), gameId: fieldValue("goal-game"), deadline: fieldValue("goal-deadline") };
  } else if (kind === "missions") {
    body = { title: fieldValue("mis-title"), detail: fieldValue("mis-detail"), gameId: fieldValue("mis-game"), target: Number(fieldValue("mis-target") || 0), due: fieldValue("mis-due") };
  } else if (kind === "counters") {
    body = { title: fieldValue("cnt-title"), gameId: fieldValue("cnt-game"), count: 0, step: 1 };
  }
  if (!body || !body.title) { toast(t("Give it a name.")); return; }
  const snap = await mutate("/api/trackers/" + kind, { method: "POST", body });
  if (!snap) return;
  if (document.activeElement && document.activeElement.blur) document.activeElement.blur();
  ui.builtKey = "";
  render();
  toast(t("Saved"));
}

async function onClick(event) {
  const pop = document.getElementById("changes");
  if (pop && !pop.hidden && !event.target.closest("#changes") && !event.target.closest('[data-act="show-changes"]')) pop.hidden = true;
  if (ui.langOpen && !event.target.closest("[data-lang-menu]")) {
    ui.langOpen = "";
    paintLanguageMenus();
  }
  if (document.body.classList.contains("nav-open") && !event.target.closest(".nav")) setNavOpen(false);
  const target = event.target.closest("[data-act], [data-view]");
  if (!target) return;
  if (target.dataset.act === "nav-more") {
    setNavOpen(!document.body.classList.contains("nav-open"));
    return;
  }
  if (target.dataset.act === "lang-toggle") {
    const kind = target.dataset.langKind || "side";
    ui.langOpen = ui.langOpen === kind ? "" : kind;
    paintLanguageMenus();
    return;
  }
  if (target.dataset.act === "lang-set") {
    setAppLanguage(target.dataset.lang);
    return;
  }
  if (target.dataset.view) { setView(target.dataset.view); return; }
  const act = target.dataset.act;
  const id = target.dataset.id;
  if (act === "net-retry" || (act === "online-refresh" && isOffline())) {
    const up = await checkConnection();
    if (!up) toast(t("Still no internet connection"));
    return;
  }
  if (isOffline() && NET_ACTIONS.has(act)) {
    toast(t("That needs an internet connection"));
    return;
  }
  if (act === "ach-all") {
    ui.achAll = !ui.achAll;
    syncDrawer();
    return;
  }
  if (act === "theme") {
    const def = THEMES.find((theme) => theme.id === target.dataset.theme);
    if (!def || !themeOpen(def)) {
      toast(def && def.need ? t(def.need) : t("That theme is still locked"));
      return;
    }
    if (ui.theme === def.id) return;
    applyTheme(def.id);
    ui.themeHold = def.id;
    // Local-first: paint now, persist in the background — never wait on the loopback round-trip.
    mutateBackground("/api/theme", { method: "POST", body: { theme: ui.theme } }).then((snap) => {
      if (snap && ui.themeHold === def.id) ui.themeHold = "";
    });
    if (ui.online.token) {
      onlineApi("/api/me/preferences", { method: "PATCH", body: { theme: def.id }, quiet: true }).then((data) => {
        if (data && data.preferences) ui.online.preferences = data.preferences;
      }).catch(() => {});
    }
    return;
  }
  if (act === "board") {
    ui.board = target.dataset.board || "records";
    saveUi();
    render(true);
    return;
  }
  if (act === "feedback-kind") {
    feedback.kind = target.dataset.kindId;
    paintFeedback();
    return;
  }
  if (act === "feedback-send") {
    sendFeedback(event);
    return;
  }
  if (act === "feedback-copy") {
    if (feedbackReady()) copyFeedback(feedbackMail().text);
    return;
  }
  if (act === "goto-online") {
    setView("online");
    return;
  }
  if (act === "online-tab") {
    ui.online.accountEdited = false;
    ui.onlineTab = target.dataset.tab || "account";
    saveUi();
    render(false);
    if (ui.online.token) refreshOnline(!onlineAccountWarm(), { tab: ui.onlineTab, revalidate: !onlineAccountWarm() });
    return;
  }
  if (act === "online-scope") {
    ui.onlineScope = target.dataset.scope === "friends" ? "friends" : "global";
    saveUi();
    ui.online.leaderboards = {};
    ui.online.leaderboard = [];
    if (ui.online.tabLoadedAt) ui.online.tabLoadedAt.ranks = 0;
    refreshOnline(true, { tab: "ranks" });
    render(false);
    return;
  }
  if (act === "online-board") {
    const next = String(target.dataset.board || "hours");
    const allowed = ONLINE_BOARD_KINDS.some(([id]) => id === next) ? next : "hours";
    ui.onlineBoard = allowed;
    saveUi();
    if (ranksBoardLoaded(allowed)) {
      render(true);
      return;
    }
    if (ui.online.tabLoadedAt) ui.online.tabLoadedAt.ranks = 0;
    refreshOnline(false, { tab: "ranks", revalidate: true, soft: true, background: true });
    // Still show the empty board chrome immediately; soft fetch fills rows without a busy wipe.
    render(true);
    return;
  }
  if (act === "online-auth-mode") {
    ui.onlineAuthMode = target.dataset.mode === "sign-up" ? "sign-up" : "sign-in";
    ui.onlineError = "";
    render(true);
    return;
  }
  if (act === "online-signin" || act === "online-signup") {
    const email = (document.getElementById("online-email") || {}).value || "";
    const password = (document.getElementById("online-password") || {}).value || "";
    const name = (document.getElementById("online-name") || {}).value || "";
    if (!email.trim() || !password) {
      toast(t("Email and password are required"));
      return;
    }
    ui.onlineBusy = true;
    ui.onlineError = "";
    render(true);
    try {
      if (act === "online-signup") {
        if (!name.trim()) throw new Error(t("Display name is required"));
        await onlineSignUp(name.trim(), email.trim(), password);
        toast(t("Account created"));
      } else {
        await onlineSignIn(email.trim(), password);
        toast(t("Signed in"));
      }
      ui.onlineTab = "account";
    } catch (error) {
      ui.onlineError = error.message || t("Sign-in failed");
      toast(ui.onlineError);
    } finally {
      ui.onlineBusy = false;
      render(true);
    }
    return;
  }
  if (act === "online-signout") {
    await onlineSignOut();
    toast(t("Signed out"));
    return;
  }
  if (act === "online-export") {
    try {
      const data = await onlineApi("/api/me/export");
      const blob = new Blob([JSON.stringify(data, null, 2)], { type: "application/json" });
      const url = URL.createObjectURL(blob);
      const link = document.createElement("a");
      link.href = url;
      link.download = "playlog-online-data.json";
      link.click();
      URL.revokeObjectURL(url);
      toast(t("Online data downloaded"));
    } catch (error) {
      toast(error.message || t("Could not download Online data"));
    }
    return;
  }
  if (act === "online-delete-account") {
    const ok = await askConfirm(t("This deletes the Online account, profile, friends, synced library, and playtime on Playlog Online. Local library files on this PC stay until you clear them."), {
      title: t("Delete account"),
      confirmLabel: t("Delete account")
    });
    if (!ok) return;
    try {
      await onlineApi("/api/me/account", { method: "DELETE" });
      clearOnlineSession();
      render(true);
      toast(t("Account deleted"));
    } catch (error) {
      toast(error.message || t("Could not delete account"));
    }
    return;
  }
  if (act === "online-refresh") {
    const had = !!ui.online.user;
    await refreshOnline(true, { soft: had, tab: ui.onlineTab });
    toast(ui.onlineError || t("Online refreshed"));
    return;
  }
  if (act === "online-save-profile") {
    const username = ((document.getElementById("online-username") || {}).value || "").trim();
    const displayName = ((document.getElementById("online-display") || {}).value || "").trim();
    const bio = ((document.getElementById("online-bio") || {}).value || "").trim();
    const discordUrl = ((document.getElementById("online-discord") || {}).value || "").trim();
    const steamUrl = ((document.getElementById("online-steam") || {}).value || "").trim();
    ui.onlineBusy = true;
    ui.onlineError = "";
    render(true);
    try {
      const body = {};
      if (username) body.username = username;
      if (displayName) body.displayName = displayName;
      body.bio = bio;
      body.discordUrl = discordUrl || null;
      body.steamUrl = steamUrl || null;
      const data = await onlineApi("/api/me/profile", { method: "PATCH", body });
      ui.online.profile = data.profile || ui.online.profile;
      ui.online.accountEdited = false;
      toast(t("Profile saved"));
      await refreshOnline(true);
    } catch (error) {
      ui.onlineError = error.message || t("Could not save profile");
      toast(ui.onlineError);
    } finally {
      ui.onlineBusy = false;
      render(true);
    }
    return;
  }
  if (act === "online-avatar-pick") {
    const input = document.getElementById("online-avatar-file");
    if (!input) return;
    input.onchange = async () => {
      const file = input.files && input.files[0];
      input.value = "";
      if (!file) return;
      ui.onlineBusy = true;
      ui.onlineError = "";
      render(true);
      try {
        const dataUrl = await fileToAvatarDataUrl(file);
        const data = await onlineApi("/api/me/avatar", {
          method: "POST",
          body: { dataUrl }
        });
        ui.online.profile = data.profile || ui.online.profile;
        toast(t("Photo updated"));
      } catch (error) {
        ui.onlineError = error.message || t("Could not update photo");
        toast(ui.onlineError);
      } finally {
        ui.onlineBusy = false;
        render(true);
      }
    };
    input.click();
    return;
  }
  if (act === "online-avatar-reset") {
    ui.onlineBusy = true;
    ui.onlineError = "";
    render(true);
    try {
      const data = await onlineApi("/api/me/avatar", { method: "DELETE" });
      ui.online.profile = data.profile || Object.assign({}, ui.online.profile, { avatarUrl: null });
      toast(t("Using default avatar"));
    } catch (error) {
      ui.onlineError = error.message || t("Could not reset photo");
      toast(ui.onlineError);
    } finally {
      ui.onlineBusy = false;
      render(true);
    }
    return;
  }
  if (act === "online-privacy") {
    const key = target.dataset.key;
    if (!key || !ui.online.privacy) return;
    const prevOn = privacyValueOn(ui.online.privacy, key);
    const next = !prevOn;
    ui.online.privacy = Object.assign({}, ui.online.privacy, { [key]: next });
    ui.privacyHold = Object.assign({}, ui.privacyHold || {}, { [key]: next });
    paintPrivacySwitches();
    onlineApi("/api/me/privacy", { method: "PATCH", body: { [key]: next }, quiet: true }).then((data) => {
      ui.online.privacy = data.privacy || Object.assign({}, ui.online.privacy, { [key]: next });
      if (ui.privacyHold) {
        delete ui.privacyHold[key];
        if (!Object.keys(ui.privacyHold).length) ui.privacyHold = null;
      }
      paintPrivacySwitches();
    }).catch((error) => {
      ui.online.privacy = Object.assign({}, ui.online.privacy, { [key]: prevOn });
      if (ui.privacyHold) {
        delete ui.privacyHold[key];
        if (!Object.keys(ui.privacyHold).length) ui.privacyHold = null;
      }
      paintPrivacySwitches();
      toast(error.message || t("Could not update privacy"));
    });
    return;
  }
  if (act === "online-autosignin") {
    const next = ui.online.autoSignIn === false;
    saveAutoSignIn(next);
    target.classList.toggle("on", next);
    target.setAttribute("aria-pressed", next ? "true" : "false");
    const extra = Object.assign({}, (ui.online.preferences && ui.online.preferences.extra) || {}, { autoSignIn: next });
    ui.online.preferences = Object.assign({}, ui.online.preferences || {}, { extra });
    if (!isOffline()) onlineApi("/api/me/preferences", { method: "PATCH", body: { extra: { autoSignIn: next } }, quiet: true }).then((data) => {
      if (data && data.preferences) ui.online.preferences = data.preferences;
    }).catch((error) => {
      toast((error && error.message) || t("Could not save auto sign-in"));
    });
    toast(next ? t("Auto sign-in on") : t("Auto sign-in off"));
    return;
  }
  if (act === "online-sync-enabled") {
    const prefs = ui.online.preferences || {};
    const prevOn = prefs.syncEnabled !== false;
    const next = !prevOn;
    ui.online.preferences = Object.assign({}, prefs, { syncEnabled: next });
    target.classList.toggle("on", next);
    target.setAttribute("aria-pressed", next ? "true" : "false");
    paintOnlineIfVisible(false);
    onlineApi("/api/me/preferences", { method: "PATCH", body: { syncEnabled: next }, quiet: true }).then((data) => {
      ui.online.preferences = data.preferences || Object.assign({}, ui.online.preferences, { syncEnabled: next });
      if (next) {
        ensureLibraryAutosyncLoop();
        scheduleLibraryAutosync("prefs-on");
      } else {
        clearTimeout(libraryAutosyncTimer);
        libraryAutosyncTimer = 0;
        ui.online.libraryDirty = false;
        ui.online.libraryAutosyncStatus = "";
      }
      paintOnlineIfVisible(false);
    }).catch((error) => {
      ui.online.preferences = Object.assign({}, ui.online.preferences || {}, { syncEnabled: prevOn });
      paintOnlineIfVisible(true);
      toast(error.message || t("Could not update autosync"));
    });
    return;
  }
  if (act === "online-sync") {
    ui.onlineBusy = true;
    ui.onlineError = "";
    render(true);
    try {
      const data = await syncPlaytimeOnline();
      toast(t("Synced playtime for {n} games", { n: data && data.upserted != null ? data.upserted : playtimePayload().length }));
    } catch (error) {
      ui.onlineError = error.message || t("Sync failed");
      toast(ui.onlineError);
    } finally {
      ui.onlineBusy = false;
      render(true);
    }
    return;
  }
  if (act === "online-library-push") {
    ui.onlineBusy = true;
    ui.onlineError = "";
    render(true);
    try {
      const data = await pushLibraryOnline(false);
      const count = data && data.sync && data.sync.gameCount != null ? data.sync.gameCount : "?";
      toast(t("Pushed library ({n} games, rev {rev})", { n: count, rev: data && data.sync ? data.sync.libraryRevision : "?" }));
    } catch (error) {
      if (error && error.conflict) {
        await promptLibraryConflict(error);
      } else {
        ui.onlineError = error.message || t("Library push failed");
        toast(ui.onlineError);
      }
    } finally {
      ui.onlineBusy = false;
      render(true);
    }
    return;
  }
  if (act === "online-library-pull") {
    ui.onlineBusy = true;
    ui.onlineError = "";
    render(true);
    try {
      const data = await pullLibraryOnline();
      const restore = data && data.restore ? data.restore : data;
      const added = restore && restore.added != null ? restore.added : 0;
      const updated = restore && restore.updated != null ? restore.updated : 0;
      const merged = restore && restore.merged != null ? restore.merged : 0;
      const deduped = restore && restore.deduped != null ? restore.deduped : 0;
      const remaining = restore && restore.duplicatesRemaining != null ? restore.duplicatesRemaining : 0;
      let msg = t("Pulled library (+{added} / updated {updated}", { added: added, updated: updated });
      if (merged) msg += t(" / merged {n}", { n: merged });
      if (deduped) msg += t(" / removed {n} dupes", { n: deduped });
      msg += ")";
      toast(msg);
      if (remaining > 0) {
        toast(t("Still {n} duplicate(s) — use Fix duplicates", { n: remaining }));
      }
    } catch (error) {
      ui.onlineError = error.message || t("Library pull failed");
      toast(ui.onlineError);
    } finally {
      ui.onlineBusy = false;
      render(true);
    }
    return;
  }
  if (act === "fix-duplicates") {
    if (ui.libraryBusy) return;
    ui.libraryBusy = true;
    ui.onlineBusy = true;
    render(true);
    try {
      const snap = await mutate("/api/library/dedupe", { method: "POST", body: {}, timeoutMs: 20000 });
      if (!snap) return;
      const removed = snap.removed != null ? snap.removed : 0;
      const remaining = snap.remaining != null ? snap.remaining : 0;
      if (removed > 0) {
        toast(t(removed === 1 ? "Merged {n} duplicate game" : "Merged {n} duplicate games", { n: removed }));
      } else if (remaining > 0) {
        toast(t("Still {n} possible duplicate(s) — check names manually", { n: remaining }));
      } else {
        toast(t("No duplicates found"));
      }
      if (removed > 0 && remaining > 0) {
        toast(t("{n} possible duplicate(s) still need a manual check", { n: remaining }));
      }
    } catch (error) {
      toast((error && error.message) || t("Could not fix duplicates"));
    } finally {
      ui.libraryBusy = false;
      ui.onlineBusy = false;
      render(true);
    }
    return;
  }
  if (act === "clear-library") {
    const ok = await askConfirm(
      t("Clear your entire local library? This removes every game and play session on this PC. It cannot be undone here. Your Online cloud copy is not deleted unless you push afterward."),
      { title: t("Clear library"), confirmLabel: t("Clear library") }
    );
    if (!ok) return;
    const sure = await askConfirm(t("This permanently empties the local library."), {
      title: t("Are you sure?"),
      confirmLabel: t("Empty the library")
    });
    if (!sure) return;
    ui.onlineBusy = true;
    render(true);
    try {
      const snap = await mutate("/api/library/clear", { method: "POST", body: {} });
      if (!snap) return;
      ui.selectedId = null;
      ui.confirmId = "";
      ui.drawerToken = "";
      const cleared = snap.clearedGames != null ? snap.clearedGames : 0;
      toast(t(cleared === 1 ? "Cleared {n} game from this PC" : "Cleared {n} games from this PC", { n: cleared }));
      syncDrawer(true);
    } finally {
      ui.onlineBusy = false;
      render(true);
    }
    return;
  }
  if (act === "online-friend-request") {
    const typed = ((document.getElementById("online-friend-user") || {}).value || "").trim();
    const username = (target.dataset.username || typed || "").trim().toLowerCase();
    if (!username) {
      toast(t("Search for a name"));
      return;
    }
    // Optimistic outgoing pending row when we already know the person from search/suggestions/lookup.
    const known = arr(ui.online.friendSearchResults).find((user) => (user.username || "").toLowerCase() === username)
      || arr(ui.online.ofFriends).find((user) => (user.username || "").toLowerCase() === username)
      || arr(ui.online.steamKnown).find((user) => (user.username || "").toLowerCase() === username)
      || (ui.online.lookedUp && ui.online.lookedUp.profile && (ui.online.lookedUp.profile.username || "").toLowerCase() === username
        ? ui.online.lookedUp.profile
        : null);
    const tempId = "local-" + username;
    const prevOfFriends = ui.online.ofFriends;
    const prevSteamKnown = ui.online.steamKnown;
    const prevSearchResults = ui.online.friendSearchResults;
    if (known) {
      ui.online.ofFriends = arr(ui.online.ofFriends).filter((user) => (user.username || "").toLowerCase() !== username);
      ui.online.steamKnown = arr(ui.online.steamKnown).filter((user) => (user.username || "").toLowerCase() !== username);
      ui.online.friendSearchResults = arr(ui.online.friendSearchResults).map((user) => (
        (user.username || "").toLowerCase() === username ? Object.assign({}, user, { relation: "pending" }) : user
      ));
      ui.online.pending = arr(ui.online.pending).concat([{
        id: tempId,
        status: "pending",
        direction: "outgoing",
        user: known
      }]);
      cacheOnlineState();
      paintOnlineIfVisible(true);
    }
    toast(t("Friend request sent"));
    onlineApi("/api/friends/request", { method: "POST", body: { username } }).then(() => {
      refreshOnline(true, { soft: true, background: true, tab: "friends" });
    }).catch((error) => {
      if (known) {
        ui.online.pending = arr(ui.online.pending).filter((item) => item.id !== tempId);
        ui.online.ofFriends = prevOfFriends;
        ui.online.steamKnown = prevSteamKnown;
        ui.online.friendSearchResults = prevSearchResults;
        paintOnlineIfVisible(true);
      }
      toast(error.message || t("Could not send request"));
    });
    return;
  }
  if (act === "online-friend-accept") {
    const pending = arr(ui.online.pending).find((item) => String(item.id) === String(id));
    if (pending) {
      ui.online.pending = arr(ui.online.pending).filter((item) => String(item.id) !== String(id));
      ui.online.friends = arr(ui.online.friends).concat([{
        id: pending.id,
        status: "accepted",
        direction: pending.direction,
        user: pending.user,
        live: null,
        playtime: null
      }]);
      cacheOnlineState();
      paintOnlineIfVisible(true);
    }
    toast(t("Friend added"));
    onlineApi("/api/friends/" + encodeURIComponent(id) + "/accept", { method: "POST", body: {} }).then(() => {
      refreshOnline(true, { soft: true, background: true, tab: "friends" });
    }).catch((error) => {
      if (pending) {
        ui.online.friends = arr(ui.online.friends).filter((item) => String(item.id) !== String(id));
        ui.online.pending = arr(ui.online.pending).concat([pending]);
        paintOnlineIfVisible(true);
      }
      toast(error.message || t("Could not accept"));
    });
    return;
  }
  if (act === "online-friend-remove") {
    const pending = arr(ui.online.pending).find((item) => String(item.id) === String(id));
    const friend = arr(ui.online.friends).find((item) => String(item.id) === String(id));
    if (pending) ui.online.pending = arr(ui.online.pending).filter((item) => String(item.id) !== String(id));
    if (friend) ui.online.friends = arr(ui.online.friends).filter((item) => String(item.id) !== String(id));
    if (pending || friend) {
      cacheOnlineState();
      paintOnlineIfVisible(true);
    }
    toast(t("Updated"));
    onlineApi("/api/friends/" + encodeURIComponent(id) + "/remove", { method: "POST", body: {} }).then(() => {
      refreshOnline(true, { soft: true, background: true, tab: "friends" });
    }).catch((error) => {
      if (pending) ui.online.pending = arr(ui.online.pending).concat([pending]);
      if (friend) ui.online.friends = arr(ui.online.friends).concat([friend]);
      paintOnlineIfVisible(true);
      toast(error.message || t("Could not update friendship"));
    });
    return;
  }
  if (act === "online-lookup" || act === "online-lookup-user") {
    const typed = ((document.getElementById("online-lookup") || {}).value || "").trim();
    const username = (target.dataset.username || typed || "").trim().toLowerCase();
    if (!username) {
      toast(t("Enter a username"));
      return;
    }
    try {
      ui.online.lookedUp = await onlineApi("/api/users/" + encodeURIComponent(username));
      ui.onlineTab = "account";
      saveUi();
      render(true);
    } catch (error) {
      toast(error.message || t("User not found"));
    }
    return;
  }
  if (act === "tracker-add") {
    await addTracker(target.dataset.kind);
    return;
  }
  if (act === "tracker-delete") {
    await mutate("/api/trackers/" + target.dataset.kind + "/" + id, { method: "DELETE" });
    return;
  }
  if (act === "tracker-done") {
    await mutate("/api/trackers/" + target.dataset.kind + "/" + id, { method: "PATCH", body: { done: target.dataset.done === "1" } });
    return;
  }
  if (act === "tracker-step") {
    const kind = target.dataset.kind;
    const pack = trackers()[kind] || [];
    const item = pack.find((entry) => entry.id === id);
    if (!item) return;
    if (kind === "counters") {
      const count = Math.max(0, (Number(item.count) || 0) + Number(target.dataset.delta || 1));
      await mutate("/api/trackers/counters/" + id, { method: "PATCH", body: { count } });
    } else {
      const progress = Math.max(0, (Number(item.progress) || 0) + Number(target.dataset.delta || 1));
      await mutate("/api/trackers/" + kind + "/" + id, { method: "PATCH", body: { progress } });
    }
    return;
  }
  if (act === "find-cover") {
    const game = gameById(id);
    if (!game) return;
    const typed = document.getElementById("cover-query");
    const query = (typed && typed.value.trim()) || game.name;
    ui.coverQueryId = id;
    ui.coverQuery = query;
    ui.coverHits = { id, matches: [], token: "loading" };
    syncDrawer();
    try {
      const data = await api(
        "/api/covers/search?q=" + encodeURIComponent(query) +
        "&id=" + encodeURIComponent(id) +
        "&platform=" + encodeURIComponent(game.platform || ""),
        { timeoutMs: 25000 }
      );
      if (ui.selectedId !== id) return;
      ui.coverHits = { id, matches: arr(data.matches).filter((hit) => hit && hit.name && hit.image), token: "ready" };
      warmLibraryCovers();
      syncDrawer();
    } catch (error) {
      ui.coverHits = { id, matches: [], token: "empty" };
      toast(error.message);
      syncDrawer();
    }
    return;
  }
  if (act === "use-cover") {
    const snap = await mutate("/api/games/" + id + "/cover-remote", { method: "POST", body: { url: target.dataset.url, appId: target.dataset.app || "" }, timeoutMs: 20000 });
    if (snap) {
      ui.coverHits = null;
      toast(t("Cover saved"));
    }
    return;
  }
  if (act === "find-missing-games") {
    if (ui.missingGamesBusy) return;
    ui.missingGamesBusy = true;
    render(true);
    toast(t("Looking for installed games…"));
    try {
      const snap = await mutate("/api/games/missing", { method: "POST", body: {}, timeoutMs: 120000 });
      if (snap) {
        const added = snap.added || 0;
        toast(added ? t(added === 1 ? "Added {n} missing game" : "Added {n} missing games", { n: added }) : t("No missing installed games"));
      }
    } finally {
      ui.missingGamesBusy = false;
      render(true);
    }
    return;
  }
  if (act === "fill-covers") {
    if (ui.coverSearchBusy) return;
    ui.coverSearchBusy = true;
    render(true);
    toast(t("Looking up covers…"));
    try {
      const snap = await mutate("/api/covers/fill", { method: "POST", body: {}, timeoutMs: 25000 });
      if (snap) {
        if (snap.filled) toast(t("{n} covers saved", { n: snap.filled }));
        else if (snap.unresolved) toast(t("Some covers are still missing. Open a game and search for a new one."));
        else toast(t("No missing covers left to fill"));
      }
    } finally {
      ui.coverSearchBusy = false;
      render(true);
    }
    return;
  }
  if (act === "discord-toggle") {
    if (!ui.snap) return;
    const discord = ui.snap.discord || (ui.snap.discord = {});
    const prev = !!discord.enabled;
    const enabled = !prev;
    discord.enabled = enabled;
    ui.discordHold = enabled;
    patchLive();
    mutateBackground("/api/discord", { method: "POST", body: { enabled } }).then((snap) => {
      if (!snap) {
        if (ui.snap && ui.snap.discord) ui.snap.discord.enabled = prev;
        ui.discordHold = null;
        patchLive();
        return;
      }
      if (ui.discordHold === enabled) ui.discordHold = null;
      toast(enabled ? t("Discord presence on") : t("Discord presence off"));
    });
    return;
  }
  if (act === "refresh-page") {
    toast(t("Refreshing page"));
    showBusy();
    location.reload();
    return;
  }
  if (act === "restart-client") {
    const restart = await askConfirm(t("The app will close briefly and reopen. Open games keep tracking after restart."), {
      title: t("Restart Playlog?"),
      confirmLabel: t("Restart")
    });
    if (!restart) return;
    toast(t("Restarting Playlog"));
    showBusy();
    try { await api("/api/restart", { method: "POST", body: {} }); }
    catch (error) { toast(error.message); hideBusy(); }
    return;
  }
  if (act === "show-changes") {
    await showChanges();
    return;
  }
  if (act === "close-changes") {
    const pop = document.getElementById("changes");
    if (pop) pop.hidden = true;
    return;
  }
  if (act === "open") {
    ui.selectedId = id;
    ui.confirmId = "";
    ui.achAll = false;
    ui.info = null;
    ui.coverHits = null;
    ui.coverQuery = "";
    ui.coverQueryId = "";
    syncDrawer();
    loadGameInfo(id);
    return;
  }
  if (act === "close") { closeDrawer(); return; }
  if (act === "online-friend-status") { ui.onlineFriendStatus = target.dataset.status || "all"; saveUi(); render(true); return; }
  if (act === "online-friend-compare") { ui.onlineFriendCompare = target.dataset.compare || "hours"; saveUi(); render(true); return; }
  if (act === "status") { ui.status = target.dataset.status; saveUi(); render(true); return; }
  if (act === "fav-filter") { ui.onlyFav = !ui.onlyFav; saveUi(); render(true); return; }
  if (act === "off-filter") { ui.onlyOff = !ui.onlyOff; saveUi(); render(true); return; }
  if (act === "layout") { ui.layout = target.dataset.layout; saveUi(); render(true); return; }
  if (act === "goto-scan") { setView("add"); document.getElementById("scan-btn")?.click(); return; }
  if (act === "set-status") { await mutate("/api/games/" + encodeURIComponent(id), { method: "PATCH", body: { status: target.dataset.status } }); return; }
  if (act === "rate") {
    const game = gameById(id);
    const value = Number(target.dataset.value);
    await mutate("/api/games/" + encodeURIComponent(id), { method: "PATCH", body: { rating: game && game.rating === value ? 0 : value } });
    return;
  }
  if (act === "fav") {
    const game = gameById(id);
    if (game) await mutate("/api/games/" + encodeURIComponent(id), { method: "PATCH", body: { favorite: !game.favorite } });
    return;
  }
  if (act === "pin") {
    const game = gameById(id);
    if (game) await mutate("/api/games/" + encodeURIComponent(id), { method: "PATCH", body: { pinned: !game.pinned } });
    return;
  }
  if (act === "check-update") {
    const button = target;
    button.disabled = true;
    button.classList.add("is-checking");
    toast(t("Checking for updates"));
    try { await checkUpdate(true); }
    finally {
      button.disabled = false;
      button.classList.remove("is-checking");
    }
    return;
  }
  if (act === "update-later") {
    ui.updateDismissed = true;
    const layer = document.getElementById("update");
    if (layer) layer.hidden = true;
    paintUpdateBadge(true);
    return;
  }
  if (act === "update-now") {
    const button = target;
    button.disabled = true;
    button.textContent = t("Updating…");
    await new Promise((resolve) => setTimeout(resolve, 30));
    try {
      showBusy();
      await api("/api/update", { method: "POST" });
      document.getElementById("update-title").textContent = t("Playlog is updating");
      document.getElementById("update-from").textContent = t("It will close and open again. Your games stay on this PC.");
      document.getElementById("update-notes").innerHTML = "";
    } catch (error) {
      hideBusy();
      button.disabled = false;
      button.textContent = t("Update");
      toast(error.message);
    }
    return;
  }
  if (act === "queue-next") {
    ensureQueue();
    ui.queue.shift();
    ensureQueue();
    render(true);
    return;
  }
  if (act === "queue-shuffle") {
    ui.queue = [];
    ensureQueue();
    render(true);
    return;
  }
  if (act === "hide") {
    const game = gameById(id);
    if (!game) return;
    const nextHidden = !game.hidden;
    // Optimistic: library filter updates immediately; server snapshot confirms.
    game.hidden = nextHidden;
    ui.structFp = "";
    ui.drawerToken = "";
    render(true);
    syncDrawer(true);
    const snap = await mutate("/api/games/" + encodeURIComponent(id), { method: "PATCH", body: { hidden: nextHidden } });
    if (!snap) {
      game.hidden = !nextHidden;
      ui.structFp = "";
      render(true);
      syncDrawer(true);
    }
    return;
  }
  if (act === "launch") {
    try { await api("/api/launch/" + id, { method: "POST" }); toast(t("Launching…")); }
    catch (error) { toast(t(error.message)); }
    return;
  }
  if (act === "quick-time") {
    await mutate("/api/games/" + id + "/sessions", { method: "POST", body: { minutes: Number(target.dataset.min) } });
    toast(t("Time logged"));
    return;
  }
  if (act === "save-time") {
    const hours = Number(document.getElementById("time-h").value || 0);
    const minutes = Number(document.getElementById("time-m").value || 0) + Math.round(hours * 60);
    const date = document.getElementById("time-date").value;
    const snap = await mutate("/api/games/" + id + "/sessions", { method: "POST", body: { minutes, date } });
    if (snap) toast(t("Time logged"));
    return;
  }
  if (act === "delete-session") { await mutate("/api/sessions/" + id, { method: "DELETE" }); return; }
  if (act === "delete-ask") { ui.confirmId = id; ui.drawerToken = ""; syncDrawer(); return; }
  if (act === "delete-game") {
    const removed = gameById(id);
    ui.selectedId = null;
    ui.confirmId = "";
    ui.drawerToken = "";
    if (removed && ui.snap && Array.isArray(ui.snap.games)) {
      ui.snap.games = ui.snap.games.filter((game) => game && game.id !== id);
      if (Array.isArray(ui.snap.sessions)) {
        ui.snap.sessions = ui.snap.sessions.filter((session) => session && session.gameId !== id);
      }
      rebuildGameIndex();
      ui.structFp = "";
      render(true);
      syncDrawer(true);
    }
    const snap = await mutate("/api/games/" + encodeURIComponent(id), { method: "DELETE" });
    if (snap) {
      toast(t("Removed"));
      return;
    }
    toast(t("Could not remove — try again"));
    try {
      const latest = await api("/api/snapshot");
      apply(latest, true);
    } catch (_) {}
    return;
  }
  if (act === "browse-exe") {
    const picked = await api("/api/browse", { method: "POST", body: { type: "exe" } });
    if (picked.path) await mutate("/api/games/" + id, { method: "PATCH", body: { exePath: picked.path } });
    return;
  }
  if (act === "browse-dir") {
    const picked = await api("/api/browse", { method: "POST", body: { type: "folder" } });
    if (picked.path) await mutate("/api/games/" + id, { method: "PATCH", body: { installDir: picked.path } });
    return;
  }
  if (act === "cover") { await mutate("/api/games/" + id + "/cover", { method: "POST", body: {} }); return; }
  if (act === "scan") {
    const button = document.getElementById("scan-btn");
    if (button) { button.disabled = true; button.textContent = t("Scanning…"); }
    ui.scanning = true;
    try {
      const data = await api("/api/scan", { method: "POST" });
      ui.scanGames = arr(data.games);
      ui.scanCounts = data.counts || null;
      ui.picked = new Set(ui.scanGames.filter((game) => !game.already).map(keyOf));
      mountScan();
      toast(t("Found {n} games", { n: ui.scanGames.length }));
    } catch (error) {
      toast(error.message);
    } finally {
      ui.scanning = false;
      if (button) { button.disabled = false; button.textContent = t("Scan installed games"); }
    }
    return;
  }
  if (act === "pick-all") {
    ui.scanGames.filter((game) => !game.already).forEach((game) => ui.picked.add(keyOf(game)));
    mountScan();
    return;
  }
  if (act === "pick-none") { ui.picked.clear(); mountScan(); return; }
  if (act === "import") {
    const chosen = ui.scanGames.filter((game) => ui.picked.has(keyOf(game)) && !game.already).map((game) => payloadFrom(game));
    const button = document.getElementById("import-btn");
    if (button) { button.disabled = true; button.textContent = t("Adding…"); }
    await importGames(chosen);
    return;
  }
  if (act === "add-hit") {
    const game = (ui.hits || [])[Number(target.dataset.index)];
    if (game && !game.already) await importGames([payloadFrom(game)]);
    return;
  }
  if (act === "add-proc") {
    const proc = ui.processes[Number(target.dataset.index)];
    if (proc) await importGames([payloadFrom(proc)]);
    return;
  }
  if (act === "ignore-proc") {
    const data = await api("/api/ignore", { method: "POST", body: { name: target.dataset.name } });
    ui.processes = arr(data.processes);
    mountProcs();
    return;
  }
  if (act === "refresh-procs") { await loadProcesses(); return; }
  if (act === "browse-manual") {
    const picked = await api("/api/browse", { method: "POST", body: { type: "exe" } });
    if (!picked.path) return;
    const input = document.getElementById("m-exe");
    if (input) input.value = picked.path;
    await identifyManual(picked.path);
    return;
  }
  if (act === "add-manual") { await addManual(); }
}

async function identifyManual(path) {
  const box = document.getElementById("identify");
  try {
    const data = await api("/api/identify", { method: "POST", body: { exePath: path } });
    const match = data.match;
    if (!match) { if (box) box.innerHTML = ""; return; }
    const name = document.getElementById("m-name");
    const app = document.getElementById("m-app");
    const platform = document.getElementById("m-platform");
    if (name && !name.value) name.value = match.name || "";
    if (app && !app.value && match.appId) app.value = match.appId;
    if (platform && match.platform) platform.value = match.platform;
    ui.manualMatch = match;
    if (box) box.innerHTML = `<p class="muted">${esc(match.appId ? t("Looks like {name} · App {id}.", { name: match.name, id: match.appId }) : t("Looks like {name}.", { name: match.name }))}</p>`;
  } catch (error) {
    toast(error.message);
  }
}

async function addManual() {
  const name = document.getElementById("m-name").value.trim();
  if (!name) { toast(t("Give the game a name.")); return; }
  const hours = Number(document.getElementById("m-hours").value || 0);
  const tags = document.getElementById("m-tags").value.split(",").map((tag) => tag.trim()).filter(Boolean);
  const game = {
    name,
    platform: document.getElementById("m-platform").value,
    appId: document.getElementById("m-app").value.trim(),
    exePath: document.getElementById("m-exe").value.trim(),
    installDir: "",
    status: document.getElementById("m-status").value,
    tags,
    installed: true,
    fromScan: false,
    initialMinutes: Math.round(Math.max(0, hours) * 60),
    cover: ui.manualMatch && ui.manualMatch.name === name ? ui.manualMatch.cover : "",
    exeNames: ui.manualMatch && ui.manualMatch.exeNames ? ui.manualMatch.exeNames : [],
    playtimeMinutes: 0
  };
  const snap = await mutate("/api/import", { method: "POST", body: { games: [game] } });
  if (!snap) return;
  toast(t("Added {name}", { name: name }));
  document.getElementById("m-name").value = "";
  document.getElementById("m-app").value = "";
  document.getElementById("m-exe").value = "";
  document.getElementById("m-hours").value = "";
  document.getElementById("m-tags").value = "";
  ui.manualMatch = null;
  const added = games().find((item) => item.name === name);
  if (added) { ui.selectedId = added.id; setView("library"); }
}

document.body.addEventListener("click", (event) => { onClick(event); });
document.getElementById("ask-ok").addEventListener("click", () => closeAskDialog(true));
document.getElementById("ask-alt").addEventListener("click", () => closeAskDialog("alt"));
document.getElementById("ask-cancel").addEventListener("click", () => closeAskDialog(false));
document.getElementById("ask").addEventListener("click", (event) => {
  if (event.target && event.target.id === "ask") closeAskDialog(false);
});
document.addEventListener("keydown", (event) => {
  const layer = document.getElementById("ask");
  if (!layer || layer.hidden) return;
  if (event.key === "Escape") {
    event.preventDefault();
    closeAskDialog(false);
  } else if (event.key === "Enter") {
    event.preventDefault();
    closeAskDialog(true);
  }
});
document.body.addEventListener("submit", (event) => {
  const button = event.target.querySelector && event.target.querySelector("[data-kind]");
  if (!button) return;
  event.preventDefault();
  addTracker(button.dataset.kind);
});
document.body.addEventListener("change", (event) => {
  const target = event.target;
  if (target.id === "platform") { ui.platform = target.value; saveUi(); render(true); }
  if (target.id === "sort") { ui.sort = target.value; saveUi(); render(true); }
  if (target.id === "show-hidden") { ui.showHidden = target.checked; saveUi(); render(true); }
  if (target.dataset.act === "toggle-cand") {
    if (target.checked) ui.picked.add(target.dataset.key); else ui.picked.delete(target.dataset.key);
    const button = document.getElementById("import-btn");
    if (button) button.textContent = `${esc(t("Add selected ({n})", { n: ui.picked.size }))}`;
  }
  if (target.dataset.field && target.dataset.field !== "name" && target.dataset.field !== "notes") commitField(target);
});
document.body.addEventListener("input", (event) => {
  const target = event.target;
  if (target.id === "find-q") scheduleFind(target.value);
  if (target.id === "feedback-text") {
    feedback.text = target.value;
    paintFeedback();
  }
  if (target.id === "m-exe") {
    clearTimeout(fieldTimers.exe);
    fieldTimers.exe = setTimeout(() => { if (target.value.trim().length > 3) identifyManual(target.value.trim()); }, 500);
  }
  if (target.dataset.field === "name" || target.dataset.field === "notes") scheduleField(target);
  if (target.id === "online-username" || target.id === "online-display" || target.id === "online-bio" || target.id === "online-discord" || target.id === "online-steam") {
    ui.online.accountEdited = true;
  }
  if (target.id === "online-friend-user") scheduleFriendSearch(target.value);
});
document.getElementById("q").addEventListener("input", (event) => {
  ui.query = event.target.value;
  render(true);
});
document.getElementById("backdrop").addEventListener("click", closeDrawer);
document.getElementById("btn-data").addEventListener("click", () => api("/api/open-data", { method: "POST" }).catch((error) => toast(error.message)));
document.getElementById("btn-export").addEventListener("click", async () => {
  const res = await withBusy(() => fetch("/api/export"));
  const blob = await res.blob();
  const link = document.createElement("a");
  link.href = URL.createObjectURL(blob);
  link.download = "playlog-backup.json";
  link.click();
  URL.revokeObjectURL(link.href);
});
document.getElementById("btn-restore").addEventListener("click", () => document.getElementById("restore-file").click());
document.getElementById("restore-file").addEventListener("change", async (event) => {
  const file = event.target.files && event.target.files[0];
  event.target.value = "";
  if (!file) return;
  try {
    const data = JSON.parse(await file.text());
    const snap = await mutate("/api/restore", { method: "POST", body: data });
    if (snap) toast(t("Restored {n} games", { n: snap.added || 0 }));
  } catch (error) {
    toast(error.message);
  }
});
window.addEventListener("keydown", (event) => {
  const typing = document.activeElement && document.activeElement.matches("input, textarea, select");
  if (event.key === "/" && !typing) {
    event.preventDefault();
    if (ui.view !== "library") setView("library");
    document.getElementById("q").focus();
  }
  if (event.key === "Escape") {
    const changes = document.getElementById("changes");
    if (changes && !changes.hidden) { changes.hidden = true; return; }
    if (typing) { document.activeElement.blur(); return; }
    if (document.body.classList.contains("nav-open")) { setNavOpen(false); return; }
    closeDrawer();
  }
});

function noteList(raw) {
  return (Array.isArray(raw) ? raw : (raw ? String(raw).split(/\r?\n/) : [])).map((line) => String(line).trim()).filter(Boolean);
}
function placeChanges(pop) {
  const button = document.querySelector('[data-act="show-changes"]');
  if (!button) return;
  const rect = button.getBoundingClientRect();
  pop.style.left = Math.max(8, Math.min(rect.left, window.innerWidth - 296)) + "px";
  pop.style.bottom = Math.max(8, window.innerHeight - rect.top + 8) + "px";
}
async function showChanges() {
  const pop = document.getElementById("changes");
  if (!pop) return;
  if (!pop.hidden) {
    pop.hidden = true;
    return;
  }
  placeChanges(pop);
  pop.hidden = false;
  try {
    const info = await api("/api/changes");
    if (!info || pop.hidden) return;
    const notes = noteList(info.notes);
    if (notes.length) {
      document.getElementById("changes-notes").innerHTML = notes.map((line) => `<li>${esc(line)}</li>`).join("");
    }
  } catch (_) {}
}
function paintVersion(info) {
  if (!info || !info.current) return;
  const version = String(info.current);
  const el = document.getElementById("app-version");
  if (el) el.textContent = version;
  const heading = document.getElementById("heading-version");
  if (heading) heading.textContent = version;
  paintFeedback();
}
function paintUpdateBadge(available) {
  const badge = document.getElementById("update-badge");
  const button = document.getElementById("update-check-btn");
  if (!badge) return;
  const on = !!available;
  badge.hidden = !on;
  badge.setAttribute("aria-hidden", on ? "false" : "true");
  if (button) {
    button.classList.toggle("has-update", on);
    button.title = on ? t("Update available") : t("Check for updates");
    button.setAttribute("aria-label", on ? t("Update available") : t("Check for updates"));
  }
}
function showUpdatePrompt(info) {
  const layer = document.getElementById("update");
  if (!layer || !info) return;
  document.getElementById("update-title").textContent = t("Playlog {version} is ready", { version: info.latest });
  document.getElementById("update-from").textContent = t("You have {version}", { version: info.current || t("an older version") });
  const raw = info.notes;
  const notes = (Array.isArray(raw) ? raw : (raw ? String(raw).split(/\r?\n/) : [])).map((line) => String(line).trim()).filter(Boolean);
  document.getElementById("update-notes").innerHTML = (notes.length ? notes : [t("Updates and fixes.")]).map((line) => `<li>${esc(line)}</li>`).join("");
  layer.hidden = false;
}
function bootSplashActive() {
  const boot = document.getElementById("boot");
  return !!(boot && !boot.classList.contains("hide"));
}
function maybeShowStartupUpdate() {
  const info = ui.pendingUpdate;
  if (!info || !info.available || ui.updateDismissed || bootSplashActive()) return;
  showUpdatePrompt(info);
}
function coerceUpdateAvailable(info) {
  if (!info) return false;
  const raw = info.available;
  if (raw === true || raw === 1) return true;
  if (typeof raw === "string") {
    const text = raw.trim().toLowerCase();
    return text === "true" || text === "1" || text === "yes";
  }
  return false;
}
function applyUpdateInfo(info, force, quiet) {
  if (!info) return false;
  const available = coerceUpdateAvailable(info);
  info.available = available;
  if (info.current) paintVersion(info);
  if (available) {
    ui.pendingUpdate = info;
    paintUpdateBadge(true);
    if (force) {
      ui.updateDismissed = false;
      showUpdatePrompt(info);
    } else if (!quiet) {
      ui.updateDismissed = false;
      maybeShowStartupUpdate();
    } else if (!ui.updateDismissed && !bootSplashActive()) {
      maybeShowStartupUpdate();
    }
  } else {
    // Keep a known ! badge if this payload is inconclusive (no definitive ok=false-update).
    const known = ui.pendingUpdate && coerceUpdateAvailable(ui.pendingUpdate);
    const okFlag = info.ok === true || info.ok === 1 || String(info.ok).toLowerCase() === "true";
    if (known && !okFlag) paintUpdateBadge(true);
    else paintUpdateBadge(false);
  }
  return available;
}
async function checkUpdate(force, opts) {
  const quiet = !!(opts && opts.quiet);
  if (!force && !quiet && ui.updateChecked) return;
  if (ui.updateChecking) return;
  ui.updateChecking = true;
  try {
    // Force: server waits on the Playlog download site (~5s cap). Quiet: one non-blocking probe.
    const probe = { quiet };
    const path = force ? "/api/update?force=1" : "/api/update";
    let info = await api(path, probe);
    if (force) {
      for (let i = 0; i < 24 && info && info.checking; i += 1) {
        await new Promise((resolve) => setTimeout(resolve, 100));
        // Keep force=1 so a cold/negative cache cannot strand the poll as "checking".
        info = await api("/api/update?force=1", probe);
      }
    } else if (!quiet && info && info.checking) {
      for (let i = 0; i < 40 && info && info.checking; i += 1) {
        await new Promise((resolve) => setTimeout(resolve, 100));
        info = await api("/api/update", probe);
      }
    }
    // Mid-flight: if a prior/cached probe already says available, paint the badge now.
    if (info && info.checking) {
      if (coerceUpdateAvailable(info)) applyUpdateInfo(info, false, true);
      if (quiet) return;
      if (force) {
        toast(t("Still checking for updates — try again in a moment"));
        return;
      }
      // Boot probe timed out mid-flight: do not freeze as "checked / up to date".
      return;
    }
    const okFlag = info && (info.ok === true || info.ok === 1 || String(info.ok).toLowerCase() === "true");
    if (info && info.ok != null && !okFlag && !coerceUpdateAvailable(info)) {
      noteNetTrouble();
      if (force) toast(info.error || t("Could not reach the Playlog download site"));
      return;
    }
    const available = applyUpdateInfo(info, force, quiet);
    ui.updateChecked = true;
    ui.pendingUpdate = info;
    if (!available && force) {
      toast(t("Playlog {version} is up to date", { version: info && info.current ? info.current : "" }));
    }
  } catch (error) {
    if (force) toast(error.message || t("Could not check for updates"));
  } finally {
    ui.updateChecking = false;
  }
}
window.checkPlaylogUpdate = function () {
  ui.updateDismissed = false;
  ui.updateChecked = false;
  checkUpdate();
};

(function lockPlaylogHistory() {
  if (window.__playlogStayOnApp) return;
  window.__playlogStayOnApp = true;
  function stay() {
    try {
      history.replaceState({ playlog: 1 }, "", location.href);
      history.pushState({ playlog: 1 }, "", location.href);
    } catch (e) {}
  }
  stay();
  window.addEventListener("popstate", stay);
})();

function refreshOnlineOnFocus() {
  if (!ui.online.token || ui.exiting) return;
  if (!ui.online.user) hydrateOnlineFromCache();
  if (ui.view === "online") {
    refreshOnline(!onlineAccountWarm(), { tab: ui.onlineTab || "account", revalidate: true, soft: true, background: true });
  } else {
    refreshOnline(false, { tab: "account", revalidate: !onlineAccountWarm(), soft: true, background: true });
  }
}
window.addEventListener("focus", () => {
  patchLive();
  refresh();
  refreshOnlineOnFocus();
});
document.addEventListener("visibilitychange", () => {
  document.body.classList.toggle("page-hidden", !!document.hidden);
  if (!document.hidden) {
    refresh();
    if (isOffline()) checkConnection();
    refreshOnlineOnFocus();
    queueLibraryWindow();
  }
});
window.addEventListener("scroll", queueLibraryWindow, { passive: true });
window.addEventListener("resize", queueLibraryWindow);
window.refreshPlaylog = function () { refresh(); };

loadUi();
applyShellLanguage();
onlineSessionBoot = restoreOnlineSessionFromDisk();
ui.updateDismissed = false;
ui.updateChecked = false;
ui.updateChecking = false;
ui.bootStartedAt = Date.now();
ui.bootReady = false;
// Instant first paint from the last local snapshot while the live API catches up.
const cachedSnap = loadCachedSnapshot();
if (cachedSnap) {
  apply(cachedSnap, true);
  markBootReady();
}
// Instant Online paint from the last signed-in bundle while a soft refresh catches up.
if (ui.online.token) hydrateOnlineFromCache();
if (ui.online.token && ui.online.user && ui.view === "online") {
  render(true);
}
// Essential local paint first; Online + update check wait until after the splash.
refresh();
checkConnection();
setTimeout(finishBoot, BOOT_MAX_MS);
scheduleSnapshotPoll();
setInterval(tickLiveClocks, 1000);
setInterval(function () { if (!document.hidden && (typeof document.hasFocus !== "function" || document.hasFocus())) checkUpdate(false, { quiet: true }); }, 60000);
setInterval(() => {
  if (!document.hidden && (typeof document.hasFocus !== "function" || document.hasFocus()) && !isOffline() && Date.now() - net.okAt > NET_RECHECK_MS) checkConnection();
}, 15000);
const seenFriendRequestIds = Object.create(null);
let friendRequestPromptOpen = false;

function incomingFriendRequests() {
  return arr(ui.online.pending).filter((item) => item && item.direction === "incoming" && item.id);
}

async function respondToFriendRequest(item, accept) {
  if (!item || !item.id) return;
  const id = String(item.id);
  seenFriendRequestIds[id] = true;
  if (accept) {
    ui.online.pending = arr(ui.online.pending).filter((row) => String(row.id) !== id);
    ui.online.friends = arr(ui.online.friends).concat([{
      id: item.id,
      status: "accepted",
      direction: item.direction,
      user: item.user,
      live: null,
      playtime: null
    }]);
  } else {
    ui.online.pending = arr(ui.online.pending).filter((row) => String(row.id) !== id);
  }
  cacheOnlineState();
  paintOnlineIfVisible(true);
  try {
    await onlineApi("/api/friends/" + encodeURIComponent(id) + (accept ? "/accept" : "/remove"), {
      method: "POST",
      body: {}
    });
    toast(accept ? t("Friend added") : t("Friend request declined"));
    refreshOnline(true, { soft: true, background: true, tab: "friends" });
  } catch (error) {
    toast((error && error.message) || t("Could not update friendship"));
    refreshOnline(true, { soft: true, background: true, tab: "friends" });
  }
}

async function noteIncomingFriendRequests() {
  if (!ui.online.token || friendRequestPromptOpen || askDialogState) return;
  const next = incomingFriendRequests().find((item) => !seenFriendRequestIds[String(item.id)]);
  if (!next) return;
  friendRequestPromptOpen = true;
  const who = (next.user && (next.user.displayName || next.user.username)) || t("Someone");
  const handle = next.user && next.user.username ? " (@" + next.user.username + ")" : "";
  try {
    const choice = await askDialog({
      title: t("Friend request"),
      body: t("{who} sent you a friend request.", { who: who + handle }),
      confirmLabel: t("Accept"),
      altLabel: t("Decline"),
      cancelLabel: t("Later")
    });
    if (choice === true) await respondToFriendRequest(next, true);
    else if (choice === "alt") await respondToFriendRequest(next, false);
    else seenFriendRequestIds[String(next.id)] = true;
  } finally {
    friendRequestPromptOpen = false;
    if (incomingFriendRequests().some((item) => !seenFriendRequestIds[String(item.id)])) {
      setTimeout(noteIncomingFriendRequests, 0);
    }
  }
}

async function pollOnlineSocial() {
  if (!ui.online.token || document.hidden || ui.exiting || isOffline()) return;
  if (typeof document.hasFocus === "function" && !document.hasFocus()) return;
  if (onlineFetchInFlight || ui.onlineBusy) return;
  try {
    const data = await onlineApi("/api/online/bundle?parts=friends,live&fast=1", { quiet: true });
    if (!data) return;
    data.fastFriends = true;
    applyOnlineBundle(data);
    noteIncomingFriendRequests();
    if (ui.view === "online") paintOnlineIfVisible(false);
  } catch (_) {}
}

setInterval(pollOnlineSocial, ONLINE_FRIENDS_LIVE_MS);
