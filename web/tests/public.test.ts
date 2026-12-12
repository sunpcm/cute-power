import { afterEach, describe, expect, it, vi } from "vitest";
import { api, ClientError, request } from "@/lib/client";
import { compatibility, fileUrl, filters, listingUrl, marketTags, safeNext, selectedVersion, type Detail } from "@/components/catalog";

describe("市场标签折叠", () => {
  const tags = [...Array.from({ length: 20 }, (_, i) => "作品" + i), "星星", "猫爪"];

  it.each([[true, 6], [false, 12]] as const)("窄屏 %s 时保留 %i 个常用标签，展开后完整且无重复", (narrow, limit) => {
    const { visible, more } = marketTags([...tags, "", "星星"], "", narrow);
    expect(visible).toHaveLength(limit);
    expect(visible.slice(0, 2)).toEqual(["猫爪", "星星"]);
    expect(more).toHaveLength(tags.length - limit);
    expect(new Set([...visible, ...more])).toEqual(new Set(tags));
  });

  it("已选的末尾标签和仅 URL 包含的标签均固定可见，数量有上限", () => {
    for (const selected of ["作品19", "星星", "新 & 标签"]) {
      const { visible, more } = marketTags(tags, selected, true);
      expect(visible[0]).toBe(selected);
      expect(visible).toHaveLength(6);
      expect(more).not.toContain(selected);
    }
  });

  it("少量标签无需展开，加载时不丢失当前选择", () => {
    expect(marketTags([], "猫爪", true)).toEqual({ visible: ["猫爪"], more: [] });
    expect(marketTags(["海洋", "森林"], "", true)).toEqual({ visible: ["海洋", "森林"], more: [] });
  });
});

describe("登录回跳", () => {
  it.each(["/studio/upload", "/studio?tab=favorites", "/admin", "/s/Ab_c-123", "/themes/abcd?version=2", "/help#import", "/"])("保留 %s", path => {
    expect(safeNext(path)).toBe(path);
  });
  it.each([undefined, "https://other.invalid", "//other.invalid", "/\\other.invalid", "/%2Fother", "/login", "/api/auth/me", "/../api/x", "/\n/other", "/explore/..//other"])("拒绝非页面目标 %s", path => {
    expect(safeNext(path)).toBe("/studio");
  });
});

describe("主题版本与列表", () => {
  const detail = { theme: { current: 2 }, versions: [{ number: 1 }, { number: 2 }] } as Detail;
  it("对不可见版本不静默回退；分享始终使用固定版本", () => {
    expect(selectedVersion(detail)?.number).toBe(2);
    expect(selectedVersion(detail, "1")?.number).toBe(1);
    for (const value of ["", "1.0", "1e0", "3", "-1"]) expect(selectedVersion(detail, value)).toBeUndefined();
    expect(selectedVersion({ ...detail, number: 1 }, "2")?.number).toBe(1);
  });
  it("下载才增加计数标记，分享凭证和版本同时传递", () => {
    expect(fileUrl("id", 2)).toBe("/api/themes/id/file?version=2");
    expect(fileUrl("id", 1, "abc-_", true)).toBe("/api/themes/id/file?version=1&share=abc-_&download=1");
    expect(compatibility(4)).toContain("构建 11");
    expect(compatibility(3)).toContain("构建 10");
  });
  it("保留中文、多值参数取首项、清理无效排序和页码", () => {
    const f = filters({ q: ["  星 & 月 ", "忽略"], sort: "other", tag: "星星", page: "NaN" });
    expect(f).toEqual({ q: "星 & 月", sort: "featured", tag: "星星", page: 1 });
    const url = new URL(listingUrl("/explore", f), "https://local.invalid");
    expect(url.searchParams.get("q")).toBe("星 & 月");
    expect(url.searchParams.has("page")).toBe(false);
  });
});

describe("浏览器请求", () => {
  afterEach(() => vi.unstubAllGlobals());
  it("JSON 默认媒体类型、同源 Cookie、禁止重定向且不传分享路径", async () => {
    const mock = vi.fn().mockResolvedValue(Response.json({ ok: true }));
    vi.stubGlobal("fetch", mock);
    expect(await api("/api/auth/logout", { method: "POST", body: "{}" })).toEqual({ ok: true });
    const options = mock.mock.calls[0][1];
    expect(options.headers.get("content-type")).toBe("application/json");
    expect(options).toMatchObject({ mode: "same-origin", credentials: "same-origin", redirect: "error", referrerPolicy: "strict-origin" });
  });
  it("保留 FormData 的浏览器边界与其他请求头", async () => {
    const mock = vi.fn().mockResolvedValue(Response.json({ ok: true }));
    vi.stubGlobal("fetch", mock);
    const form = new FormData();
    await api("/api/themes", { method: "POST", body: form, headers: { "X-Test": "yes" } });
    const options = mock.mock.calls[0][1];
    expect(options.body).toBe(form);
    expect(options.headers.has("content-type")).toBe(false);
    expect(options.headers.get("x-test")).toBe("yes");
  });
  it("不会把错误页当作成功响应或文件", async () => {
    vi.stubGlobal("fetch", vi.fn()
      .mockResolvedValueOnce(Response.json({ error: "已过期" }, { status: 404 }))
      .mockResolvedValueOnce(new Response("<html>", { status: 500 }))
      .mockResolvedValueOnce(new Response("<html>")));
    await expect(request(fileUrl("abc", 1))).rejects.toMatchObject({ status: 404, message: "已过期" });
    await expect(api("/api/auth/me")).rejects.toBeInstanceOf(ClientError);
    await expect(api("/api/auth/me")).rejects.toThrow("服务器响应异常");
  });
  it("拒绝第三方或非 API 地址", async () => {
    const mock = vi.fn();
    vi.stubGlobal("fetch", mock);
    for (const url of ["https://other.invalid/api", "//other.invalid", "/api/../studio"]) await expect(request(url)).rejects.toThrow();
    expect(mock).not.toHaveBeenCalled();
  });
});
