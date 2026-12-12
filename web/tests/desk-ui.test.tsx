import { renderToStaticMarkup } from "react-dom/server";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import Studio from "@/app/studio/page";
import Upload from "@/app/studio/upload/page";
import Admin from "@/app/admin/page";

const { viewer, query, resource } = vi.hoisted(() => ({
  viewer: vi.fn(), query: vi.fn(), resource: vi.fn(),
}));
vi.mock("@/components/Header", () => ({ useViewer: viewer, loginPath: () => "/login" }));
vi.mock("next/navigation", () => ({ useRouter: () => ({}), useSearchParams: query }));
vi.mock("@/components/data", async importOriginal => ({
  ...await importOriginal<typeof import("@/components/data")>(), useResource: resource,
}));

const creator = { id: "user", role: "user", name: "月亮", avatar: "moon", bio: "", restricted: false };
const work = { id: "work", title: "星空", owner: creator, visibility: "private", current: 4, status: "draft", tags: [] };
const library = { items: [work], usedBytes: 300, quotaBytes: 5000 };
beforeEach(() => {
  viewer.mockReturnValue(creator);
  query.mockReturnValue(new URLSearchParams());
  resource.mockImplementation((path: string) => ({
    data: path.includes("/me/") ? library : { theme: work, versions: [{ number: 4 }] },
  }));
});
afterEach(() => { vi.unstubAllGlobals(); vi.clearAllMocks(); });

describe("创作界面渲染", () => {
  it.each(["", "theme=work"])("首次和追加上传均明确原始文件与素材文件名，默认需要确认 %s", params => {
    query.mockReturnValue(new URLSearchParams(params));
    const html = renderToStaticMarkup(<Upload />);
    expect(html).toContain("完整原始主题");
    expect(html).toContain("素材文件名");
    expect(html).toContain('type="checkbox" required=""');
    expect(html).not.toContain('checked=""');
    expect(html).toContain("取消");
  });

  it("失效下载不展示凭据和操作，仍可下载时使用记录中的版本", () => {
    query.mockReturnValue(new URLSearchParams("tab=downloads"));
    const receipt = { title: "旧作", createdAt: "2026-11-30T01:00:00Z", number: 1 };
    const data = { ...library, items: [] as object[], unavailable: [receipt] };
    resource.mockReturnValue({ data });
    const unavailable = renderToStaticMarkup(<Studio />);
    expect(unavailable).toContain("旧作 · v1");
    expect(unavailable).toContain("已失效");
    expect(unavailable).toContain("重要作品请及时保存云端副本");
    expect(unavailable).not.toContain("<button");
    data.items = [{ ...work, downloadShare: "never-in-markup", downloadVersion: 2, downloadedAt: receipt.createdAt }];
    const mixed = renderToStaticMarkup(<Studio />);
    expect(mixed).toContain("旧作 · v1");
    expect(mixed).toContain("星空 · v2");
    expect(mixed).toContain("下载 v2");
    expect(mixed).not.toContain("下载 v4");
    expect(mixed).not.toContain("never-in-markup");
  });

  it.each([
    ["http://localhost:3216", false, false, true],
    ["http://127.0.0.1:3216", false, false, true],
    ["http://[::1]:3216", false, false, true],
    ["https://localhost.example.test", false, false, false],
    ["http://192.168.1.9:3216", false, false, false],
    ["http://localhost:3216", true, false, false],
    ["http://localhost:3216", false, true, false],
  ] as const)("本机分享提示 %s 暂停=%s 撤销=%s", (origin, blocked, revoked, expected) => {
    vi.stubGlobal("location", { origin });
    query.mockReturnValue(new URLSearchParams("tab=shares"));
    viewer.mockReturnValue({ ...creator, restricted: blocked });
    resource.mockReturnValue({ data: { ...library, shares: [{
      id: "s", themeId: work.id, number: 2, token: "demo", createdAt: new Date(1),
      expiresAt: null, revokedAt: revoked ? new Date(2) : null,
    }] } });
    const html = renderToStaticMarkup(<Studio />);
    expect(html.includes("其他设备无法通过链接或扫码打开")).toBe(expected);
    expect(html.includes("复制链接")).toBe(!blocked && !revoked);
  });

  it("分享已失效时隐藏二维码、地址与复制按钮", () => {
    vi.stubGlobal("location", { origin: "http://localhost" });
    query.mockReturnValue(new URLSearchParams("tab=shares"));
    resource.mockReturnValue({ data: { ...library, shares: [{
      id: "s", themeId: work.id, number: 2, token: "expired-test", createdAt: new Date(1), expiresAt: new Date(2),
    }] } });
    const html = renderToStaticMarkup(<Studio />);
    expect(html).toContain("已到期");
    expect(html).not.toContain("本机地址");
    expect(html).not.toContain("expired-test");
    expect(html).not.toContain("复制链接");
    expect(html).not.toContain("二维码");
  });

  it("非管理员不加载后台数据，管理员看到七项概览", () => {
    expect(renderToStaticMarkup(<Admin />)).toContain("没有管理权限");
    expect(resource).not.toHaveBeenCalled();
    viewer.mockReturnValue({ ...creator, role: "admin" });
    resource.mockReturnValue({ data: {
      tab: "pending", items: [], total: 0, limit: 12, page: 1,
      stats: { users: 1, themes: 2, downloads: 3, usedBytes: 5300, pending: 5, published: 6, reports: 7 },
    } });
    const html = renderToStaticMarkup(<Admin />);
    for (const label of ["用户数", "主题总数", "下载量", "逻辑用量", "待审核", "已公开", "待处理举报"]) {
      expect(html).toContain("<dt>" + label + "</dt>");
    }
  });
});

describe("后台非公开作品界面", () => {
  const stats = { users: 1, themes: 1, downloads: 0, usedBytes: 123, pending: 0, published: 0, reports: 1 };
  it.each(["draft", "hidden"])("%s 只显示处置入口，不显示私有内容或预览链接", status => {
    viewer.mockReturnValue({ ...creator, role: "admin" });
    query.mockReturnValue(new URLSearchParams("tab=themes"));
    resource.mockReturnValue({ data: {
      tab: "themes", stats, total: 1, limit: 12, page: 1,
      items: [{ ...work, status, visibility: "nonpublic", title: "敏感标题", description: "敏感简介",
        tags: ["敏感标签"], version: { note: "敏感说明", sha256: "敏感摘要" } }],
    } });
    const html = renderToStaticMarkup(<Admin />);
    expect(html).toContain("非公开作品");
    expect(html).toContain("作品 ID　work");
    expect(html).toContain("查找关联举报");
    expect(html).toContain(status === "draft" ? "下架并锁定" : "解除锁定");
    expect(html).not.toMatch(/敏感|\/themes\/work|查看作者|通过审核|本地试打|设为精选/);
  });
  it("按举报中的主题 ID 核查处置，不打开详情预览", () => {
    viewer.mockReturnValue({ ...creator, role: "admin" });
    query.mockReturnValue(new URLSearchParams("tab=reports"));
    resource.mockReturnValue({ data: {
      tab: "reports", stats, total: 1, limit: 12, page: 1,
      items: [{ id: "r", user: creator, createdAt: new Date(0), reason: "用户举报",
        theme: { id: "work", title: "非公开作品", deletedAt: null } }],
    } });
    const html = renderToStaticMarkup(<Admin />);
    expect(html).toContain("作品 ID　work");
    expect(html).toContain("tab=themes&amp;q=work");
    expect(html).toContain("处理举报");
    expect(html).not.toContain("/themes/work");
  });
});
