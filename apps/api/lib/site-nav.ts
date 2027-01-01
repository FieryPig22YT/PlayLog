export const siteNav = [
  {
    href: "/",
    label: "Download",
    id: "download",
    icon: '<path d="M12 4.4v9.6"/><path d="m8.2 10.8 3.8 3.8 3.8-3.8"/><path d="M5.2 16.6v2.2A1.4 1.4 0 0 0 6.6 20.2h10.8a1.4 1.4 0 0 0 1.4-1.4v-2.2"/>',
  },
  {
    href: "/privacy",
    label: "Privacy",
    id: "privacy",
    icon: '<path d="M12 3.6 5.2 6.4v5.2c0 4.3 2.8 7.5 6.8 8.8 4-1.3 6.8-4.5 6.8-8.8V6.4z"/><path d="M9.4 12.1 11.2 14l3.6-3.8"/>',
  },
  {
    href: "/terms",
    label: "Terms",
    id: "terms",
    icon: '<path d="M7.2 3.8h6.6L18 8v12.2H7.2z"/><path d="M13.8 3.8V8H18"/><path d="M9.4 12.2h5.4M9.4 15.4h3.8"/>',
  },
  {
    href: "/licenses",
    label: "Licenses",
    id: "licenses",
    icon: '<rect x="5.4" y="4.2" width="13.2" height="15.6" rx="2"/><path d="M8.6 8.4h6.8M8.6 11.6h6.8M8.6 14.8h4.2"/><circle cx="15.6" cy="16.2" r="1.7"/>',
  },
  {
    href: "/data",
    label: "Data handling",
    id: "data",
    icon: '<ellipse cx="12" cy="6.2" rx="6.4" ry="2.4"/><path d="M5.6 6.2v11.6c0 1.3 2.9 2.4 6.4 2.4s6.4-1.1 6.4-2.4V6.2"/><path d="M5.6 12c0 1.3 2.9 2.4 6.4 2.4s6.4-1.1 6.4-2.4"/>',
  },
  {
    href: "/account-deletion",
    label: "Account deletion",
    id: "deletion",
    icon: '<circle cx="10" cy="8.4" r="3.1"/><path d="M4.2 19.2c.5-3.1 2.8-4.9 5.8-4.9 1.4 0 2.6.4 3.6 1.1"/><path d="m15.2 15.4 4.4 4.4M19.6 15.4l-4.4 4.4"/>',
  },
] as const;

export type SitePage = (typeof siteNav)[number]["id"];

export function siteNavIconSvg(icon: string) {
  return `<svg viewBox="0 0 24 24" aria-hidden="true">${icon}</svg>`;
}
