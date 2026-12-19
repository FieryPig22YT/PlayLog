import type { NextConfig } from "next";

const nextConfig: NextConfig = {
  outputFileTracingIncludes: {
    "/api/setup/schema": ["./drizzle/**/*"],
    "/privacy": ["./legal/**/*"],
    "/terms": ["./legal/**/*"],
    "/licenses": ["./legal/**/*"],
    "/data": ["./legal/**/*"],
    "/account-deletion": ["./legal/**/*"],
    "/downloads/[name]": ["./downloads/**/*", "./public/downloads/**/*", "./release.json"],
    "/": ["./release.json"],
    "/download": ["./release.json"],
    "/version.json": ["./release.json"],
  },
  /* config options here */
  cacheComponents: true,
  partialPrefetching: true,
};

export default nextConfig;
