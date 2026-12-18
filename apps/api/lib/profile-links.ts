const DISCORD_USER = /^https:\/\/(?:www\.)?discord(?:app)?\.com\/users\/(\d{15,22})\/?$/i;
const STEAM_PROFILE = /^https:\/\/(?:www\.)?steamcommunity\.com\/(profiles\/\d{17}|id\/[A-Za-z0-9_-]{2,64})\/?$/i;

export function normalizeDiscordUrl(value: string | null | undefined) {
  if (value == null) return null;
  const raw = value.trim();
  if (!raw) return null;
  if (/^\d{15,22}$/.test(raw)) return `https://discord.com/users/${raw}`;
  const match = raw.match(DISCORD_USER);
  if (match) return `https://discord.com/users/${match[1]}`;
  return null;
}

export function normalizeSteamUrl(value: string | null | undefined) {
  if (value == null) return null;
  const raw = value.trim();
  if (!raw) return null;
  if (/^\d{17}$/.test(raw)) return `https://steamcommunity.com/profiles/${raw}`;
  const match = raw.match(STEAM_PROFILE);
  if (!match) return null;
  return `https://steamcommunity.com/${match[1]}`;
}
