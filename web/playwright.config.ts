import { defineConfig } from "@playwright/test";
import { origin } from "./e2e/local";

export default defineConfig({
  testDir: "./e2e",
  workers: 1,
  retries: 0,
  timeout: 150_000,
  expect: { timeout: 15_000 },
  reporter: "list",
  use: {
    baseURL: origin,
    browserName: "chromium",
    serviceWorkers: "block",
    actionTimeout: 15_000,
    navigationTimeout: 25_000,
    trace: "off", video: "off", screenshot: "off",
  },
});
