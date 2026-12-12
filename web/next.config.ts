import type { NextConfig } from "next";

const config: NextConfig = {
  output: "standalone",
  poweredByHeader: false,
  agentRules: false,
  experimental: { agentUpgrade: false },
  logging: { incomingRequests: false },
  turbopack: { root: process.cwd() },
  serverExternalPackages: ["@prisma/client", "nodemailer"],
};

export default config;
