import { expect, type Browser, type BrowserContext } from "@playwright/test";
import { deliveries, freshCode, origin } from "./local";

type Options = Parameters<BrowserContext["request"]["fetch"]>[1];

export async function api<T = { ok: boolean }>(
  context: BrowserContext, path: string, options: Options = {}, status?: number,
): Promise<T> {
  const response = await context.request.fetch(origin + "/api/" + path, {
    ...options, headers: { Origin: origin }, maxRedirects: 0,
  }).catch(() => { throw new Error("本机 API 连接失败"); });
  expect(status === undefined ? response.ok() : response.status() === status,
    "HTTP " + response.status() + "，预期 " + (status ?? "2xx")).toBe(true);
  const body = await response.json();
  if (!response.ok()) expect(typeof body.error).toBe("string");
  return body;
}

export async function localContext(browser: Browser, mobile = false) {
  const context = await browser.newContext({
    baseURL: origin, serviceWorkers: "block",
    ...(mobile ? { isMobile: true, hasTouch: true, viewport: { width: 375, height: 812 } } : {}),
  });
  await context.route("**/*", route => new URL(route.request().url()).origin === origin
    ? route.continue() : route.abort());
  return context;
}

export async function login(context: BrowserContext, email: string, role = "user") {
  const previous = await deliveries(email);
  await api(context, "auth/code", { method: "POST", data: { email } });
  const code = await freshCode(email, previous);
  await api(context, "auth/verify", { method: "POST", data: { email, code } });
  const { user } = await api<{ user: { email: string; role: string } }>(context, "auth/me");
  expect(user?.role).toBe(role);
  expect(user?.email === email).toBe(true);
}
