import type { NextConfig } from "next";

const nextConfig: NextConfig = {
  outputFileTracingIncludes: {
    "/api/setup/schema": ["./drizzle/**/*"],
    "/privacy": ["./legal/**/*"],
    "/terms": ["./legal/**/*"],
    "/licenses": ["./legal/**/*"],
    "/data": ["./legal/**/*"],
    "/account-deletion": ["./legal/**/*"],
  },
  /* config options here */
  cacheComponents: true,
  partialPrefetching: true,
};

export default nextConfig;
