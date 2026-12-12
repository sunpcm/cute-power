import { describe, expect, it } from "vitest";
import { fileUrl } from "@/components/catalog";
import { downloadHistory, preflight, readFields, shareState, type Share, type Work } from "@/app/studio/model";

describe("创作中心预检", () => {
  it("限制扩展名、空文件、32 MiB 与当前用户剩余空间", () => {
    const max = 32 * 1024 * 1024;
    const file = { name: "小猫.CUTEPOWER", size: max };
    expect(() => preflight(file, max)).not.toThrow();
    expect(() => preflight({ ...file, name: "小猫.cutepower.zip" }, max)).toThrow(/cutepower/);
    expect(() => preflight({ ...file, size: 0 }, max)).toThrow(/为空/);
    expect(() => preflight({ ...file, size: max + 1 }, max + 1)).toThrow(/32 MiB/);
    expect(() => preflight(file, max - 1)).toThrow(/剩余空间/);
  });
  it("资料清除首尾空格、合并标签，并在提交前检查数量", () => {
    const form = new FormData();
    form.set("title", "   ");
    expect(() => readFields(form)).toThrow(/标题/);
    form.set("title", "  初雪 ");
    form.set("description", "  演示  ");
    form.set("visibility", "private");
    form.set("license", "personal");
    form.set("tags", "雪，猫,雪、 小猫 ");
    expect(readFields(form)).toEqual({ title: "初雪", description: "演示", visibility: "private",
      license: "personal", tags: ["雪", "猫", "小猫"] });
    form.set("tags", Array.from({ length: 13 }, (_, i) => String(i)).join("，"));
    expect(() => readFields(form)).toThrow(/12/);
  });
});

describe("访问范围与下载记录", () => {
  it("到期时刻失效，已撤销链接优先显示撤销状态", () => {
    const share = { expiresAt: new Date(1000).toISOString(), revokedAt: null } as Share;
    expect(shareState(share, 999)).toBe("有效");
    expect(shareState(share, 1000)).toBe("已到期");
    expect(shareState({ ...share, expiresAt: null }, 1000)).toBe("有效");
    expect(shareState({ ...share, revokedAt: new Date(999).toISOString() }, 1000)).toBe("已撤销");
  });
  it("可访问与已失效记录按下载时间合并，重复下载保留，失效只展示快照", () => {
    const work = { id: "demo", title: "原始标题", current: 9, downloadVersion: 2,
      downloadedAt: "2026-12-01T10:30:00Z", downloadShare: "test-grant" } as Work;
    const unavailable = {
      title: "当时的标题", number: 1, createdAt: "2026-12-01T10:31:00Z",
      token: "discard", description: "不可展示",
    };
    const rows = downloadHistory({ items: [work, work], unavailable: [unavailable] });
    expect(rows).toHaveLength(3);
    expect(rows[0]).toEqual({ title: "当时的标题", number: 1, createdAt: unavailable.createdAt, work: null });
    expect(rows[1].number).toBe(2);
    const url = fileUrl(rows[1].work!.id, rows[1].number, rows[1].work!.downloadShare, true);
    expect(url).toBe("/api/themes/demo/file?version=2&share=test-grant&download=1");
    expect(downloadHistory({ items: [], unavailable: [unavailable] })).toHaveLength(1);
  });
});
