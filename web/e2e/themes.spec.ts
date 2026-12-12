import { execFileSync } from "node:child_process";
import { randomUUID } from "node:crypto";
import { readFileSync } from "node:fs";
import { expect, test, type BrowserContext, type Page } from "@playwright/test";
import type { AdminTheme } from "../lib/admin-contract";
import type { Detail, Listing, Theme } from "../components/catalog";
import { api, localContext, login } from "./session";
import { origin } from "./local";

type Work = { theme: Theme };
const post = (data: object) => ({ method: "POST", data });
const original = "official/png-sequence.cutepower";

async function upload(page: Page, title: string) {
  await page.goto("/studio/upload");
  await page.getByLabel("选择主题文件").setInputFiles(original);
  await expect(page.getByText(/预检通过/)).toBeVisible();
  await page.getByLabel("作品标题").fill(title);
  await page.getByLabel("使用授权").selectOption("free");
  await expect(page.getByLabel("可见范围")).toHaveValue("private");
  await page.getByRole("checkbox", { name: /我确认有权上传/ }).check();
  const response = page.waitForResponse(r => r.url() === origin + "/api/themes" && r.request().method() === "POST");
  await page.getByRole("button", { name: "确认上传" }).click();
  const saved = await response;
  expect(saved.status()).toBe(201);
  await expect(page.getByText("作品已私有保存。")).toBeVisible();
  const { theme }: Work = await saved.json();
  expect(theme.visibility).toBe("private");
  return theme.id;
}

async function review(admin: BrowserContext, id: string) {
  const { items } = await api<{ items: AdminTheme[] }>(admin, "admin?tab=pending&q=" + id);
  const theme = items.find(t => t.id === id);
  if (!theme) throw new Error("审核队列中未找到本轮作品");
  return post({ action: "approve", id, version: theme.current, revision: theme.revision });
}

async function fits(page: Page) {
  await expect.poll(() => page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth))
    .toBeLessThanOrEqual(1);
}

test("移动端首页试打、市场与搜索", async ({ browser }) => {
  const guest = await localContext(browser, true);
  try {
    const page = await guest.newPage();
    await page.goto("/");
    const trial = page.getByRole("textbox", { name: "试打", exact: true });
    await trial.fill("小猫");
    await expect(trial).toHaveValue("小猫");
    await fits(page);
    await page.getByRole("link", { name: "逛主题市场" }).click();
    await expect(page.getByRole("searchbox")).toBeVisible();
    await expect(page.getByRole("article").first()).toBeVisible();
    await fits(page);
  } finally {
    await guest.close();
  }
});

test("真实邮箱登录、私有上传、分享撤回、版本审核、移动端下载与下架", async ({ browser }, info) => {
  const run = randomUUID().slice(0, 12);
  const title = "试打 " + run;
  const owner = await localContext(browser);
  const reader = await localContext(browser, true);
  const admin = await localContext(browser);
  try {
    await test.step("三个独立 Cookie 会话通过 Mailpit 登录", async () => {
      await login(owner, "maker-" + run + "@cute-power.test");
      await login(reader, "reader-" + run + "@cute-power.test");
      await login(admin, "admin@cute-power.test", "admin");
      await api(reader, "admin", {}, 403);
    });
    const id = await test.step("工作台预检及上传 PNG 序列", async () => upload(await owner.newPage(), title));
    const path = "themes/" + id;
    const actions = path + "/actions";
    const market = () => api<Listing>(reader, "themes?q=" + run);
    const history = () => api<{ items: (Theme & { downloadVersion: number })[] }>(reader, "me/themes?tab=downloads");

    await test.step("私有作品仅分享固定版本，撤回后链接失效", async () => {
      expect((await market()).total).toBe(0);
      await api(reader, path, {}, 404);
      await api(reader, path + "/file", {}, 404);
      const { share } = await api<{ share: { id: string; token: string } }>(owner, actions,
        post({ action: "share", version: 1, days: 1 }));
      const shared = "shares/" + share.token;
      const file = path + "/file?share=" + share.token;
      const detail = await api<Detail>(reader, shared);
      expect(detail.number).toBe(1);
      expect(detail.versions.map(v => v.number)).toEqual([1]);
      await api(reader, file + "&version=2", {}, 404);
      const bytes = await fetch(origin + "/api/" + file, { redirect: "error" })
        .catch(() => { throw new Error("分享预览读取失败"); });
      expect(bytes.status).toBe(200);
      expect(readFileSync(original).equals(new Uint8Array(await bytes.arrayBuffer()))).toBe(true);
      await api(owner, actions, post({ action: "revoke", shareId: share.id }));
      await api(reader, shared, {}, 404);
      await api(reader, file, {}, 404);
    });

    await test.step("审批与版本绑定，恢复后仅新审批生效", async () => {
      await api(owner, path, { method: "PATCH", data: { visibility: "public" } });
      const pending = await review(admin, id);
      await api(owner, path + "/versions", { method: "POST", multipart: {
        file: { name: "star.cutepower", mimeType: "application/octet-stream",
          buffer: readFileSync("official/keyframed-star.cutepower") }, note: "更新为关键帧",
      } });
      await api(admin, "admin", pending, 409);
      await api(owner, actions, post({ action: "restoreVersion", version: 1 }));
      expect((await market()).total).toBe(0);
      await api(reader, path, {}, 404);
      const desk = await admin.newPage();
      await desk.goto("/admin?tab=pending&q=" + id);
      const pendingCard = desk.getByRole("article").filter({ hasText: title });
      await pendingCard.getByRole("button", { name: "通过审核" }).click();
      await expect(desk.getByLabel("本地试打")).toBeEnabled();
      await desk.getByRole("checkbox", { name: /已核对.*v3/ }).check();
      await desk.getByRole("button", { name: "确认通过审核" }).click();
      await expect(desk.getByText("通过审核成功")).toBeVisible();
      const detail = await api<Detail>(reader, path);
      expect(detail.versions.map(v => v.number)).toEqual([3]);
      expect(detail.theme.status).toBe("approved");
      await api(reader, path + "/file?version=2", {}, 404);
    });

    const mobile = await reader.newPage();
    await test.step("手机搜索、试打、收藏与下载原件", async () => {
      await mobile.goto("/explore");
      await expect(mobile.getByRole("article").first()).toBeVisible();
      const search = mobile.getByRole("searchbox");
      await search.fill(run);
      await search.press("Enter");
      await expect(mobile).toHaveURL(new RegExp("[?&]q=" + run + "(&|$)"));
      await mobile.getByRole("heading", { name: title, exact: true }).click();
      await expect(mobile.getByRole("heading", { level: 1, name: title })).toBeVisible();
      const trial = mobile.getByLabel("本地试打");
      await expect(trial).toBeEnabled();
      await trial.pressSequentially("typing");
      await expect(trial).toHaveValue("typing");
      await mobile.getByRole("button", { name: "切换深色背景" }).click();
      await expect(mobile.getByRole("button", { name: "切换浅色背景" })).toBeVisible();
      await fits(mobile);
      await mobile.getByRole("button", { name: /^收藏/ }).click();
      await expect(mobile.getByText("已加入我的收藏")).toBeVisible();
      expect((await history()).items.length).toBe(0);
      expect((await api<Detail>(reader, path)).theme.downloads).toBe(0);
      const waiting = mobile.waitForEvent("download");
      await mobile.getByRole("button", { name: "下载 .cutepower" }).click();
      const download = await waiting;
      expect(download.suggestedFilename()).toBe(title + ".cutepower");
      const saved = info.outputPath("received.cutepower");
      await download.saveAs(saved);
      expect(readFileSync(saved).equals(readFileSync(original))).toBe(true);
      expect((await history()).items.map(item => item.downloadVersion)).toEqual([3]);
      expect((await api<Detail>(reader, path)).theme.downloads).toBe(1);
      if (process.platform === "darwin") {
        execFileSync("bash", ["scripts/desktop-probe.sh", saved], { timeout: 90_000, stdio: "inherit" });
      } else {
        info.annotations.push({ type: "未验证", description: "Swift 回读需要 macOS" });
      }
    });

    await test.step("独立副本、举报与下架后可见范围", async () => {
      const { theme: copy } = await api<Work>(reader, actions, post({ action: "copy", version: 3 }));
      expect(copy.visibility).toBe("private");
      await api(reader, "themes/" + copy.id, { method: "PATCH", data: { visibility: "public" } }, 403);
      await api(reader, actions, post({ action: "report", reason: title }));
      const reports = await api<{ items: { id: string; reason: string }[] }>(admin, "admin?tab=reports&q=" + run);
      expect(reports.items).toHaveLength(1);
      await api(admin, "admin", post({ action: "resolve", id: reports.items[0].id, reason: "验收已核对" }));
      const { items } = await api<{ items: AdminTheme[] }>(admin, "admin?tab=themes&q=" + id);
      await api(admin, "admin", post({ action: "hide", id, version: 3, revision: items[0].revision, reason: "验收下架" }));
      await api(reader, path, {}, 404);
      expect((await market()).total).toBe(0);
      expect((await history()).items.length).toBe(0);
      expect((await api<Listing>(reader, "me/themes?tab=favorites")).items.length).toBe(0);
      expect((await api<Detail>(reader, "themes/" + copy.id)).theme.id).toBe(copy.id);
      await api(reader, "auth/logout", post({}));
      await api(reader, "me/themes", {}, 401);
    });
  } finally {
    await Promise.all([owner.close(), reader.close(), admin.close()]);
  }
});
