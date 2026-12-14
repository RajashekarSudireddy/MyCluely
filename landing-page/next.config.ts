import type { NextConfig } from "next";

const nextConfig: NextConfig = {
  output: "export",
  /* Use webpack for builds to avoid Turbopack PostCSS compatibility issues */
};

export default nextConfig;
