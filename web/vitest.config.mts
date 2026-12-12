import { fileURLToPath } from "node:url";
import { defineConfig } from "vitest/config";

export default defineConfig({
  resolve: { alias: { "@": fileURLToPath(new URL(".", import.meta.url)) } },
  // 单测显式使用测试配置，不自动加载开发数据库或 SMTP 环境。
  envDir: false,
  test: {
    environment: "node",
    include: ["tests/**/*.{test,spec}.{ts,tsx,mts,js,mjs}"],
    restoreMocks: true,
    unstubEnvs: true,
  },
});
