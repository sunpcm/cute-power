import { beforeEach, describe, expect, it, vi } from "vitest";
import type { NextRequest } from "next/server";
import { adminPage, moderate, readCommand, reviewSnapshot } from "@/lib/admin";
import { allowedThemeActions } from "@/lib/admin-contract";
import { ApiError } from "@/lib/http";
import { GET, POST } from "@/app/api/admin/route";

const { tx, transaction, requireAdmin } = vi.hoisted(() => {
  const tx = {
    theme: { findFirst: vi.fn(), findMany: vi.fn(), updateMany: vi.fn(), count: vi.fn(), aggregate: vi.fn() },
    user: { findUnique: vi.fn(), updateMany: vi.fn(), count: vi.fn(), findMany: vi.fn() },
    version: { aggregate: vi.fn() },
    report: { findMany: vi.fn(), findUnique: vi.fn(), updateMany: vi.fn(), count: vi.fn() },
    tag: { create: vi.fn(), delete: vi.fn() },
    audit: { create: vi.fn(), count: vi.fn(), findMany: vi.fn() },
  };
  return { tx, transaction: vi.fn(), requireAdmin: vi.fn() };
});
vi.mock("@/lib/db", () => ({ db: { ...tx, $transaction: transaction } }));
vi.mock("@/lib/auth", () => ({ requireAdmin }));

const version = { number: 4, format: 3, note: "修改动效", size: 50, sha256: "4".repeat(64) };
const item = {
  id: "work", title: "星星", visibility: "public", status: "pending", description: "层叠",
  tags: ["夜空"], current: 4, official: false, featured: false, reason: "", license: "personal",
  updatedAt: new Date(1234), owner: { id: "author", name: "画师", restricted: false }, versions: [version],
};
const approve = { action: "approve", version: 4, id: item.id, revision: reviewSnapshot(item).revision };
const staff = { role: "admin", restricted: false };
const author = { ...item.owner, role: "user", updatedAt: new Date(5) };

beforeEach(() => {
  vi.resetAllMocks();
  transaction.mockImplementation(async fn => fn(tx));
  requireAdmin.mockResolvedValue({ id: "staff", ...staff });
  tx.user.findUnique.mockResolvedValue(staff);
  tx.theme.findFirst.mockResolvedValue(item);
  tx.theme.findMany.mockResolvedValue([item]);
  tx.theme.updateMany.mockResolvedValue({ count: 1 });
  tx.theme.count.mockResolvedValue(3);
  tx.theme.aggregate.mockResolvedValue({ _count: 6, _sum: { downloads: 14 } });
  tx.version.aggregate.mockResolvedValue({ _sum: { size: 777 } });
  tx.user.count.mockResolvedValue(2);
  tx.report.count.mockResolvedValue(1);
});

describe("后台权限、输入和概览", () => {
  it("拒绝普通访问者读取和修改，忽略伪造的操作者", async () => {
    requireAdmin.mockRejectedValue(new ApiError(403, "无管理权限"));
    const get = new Request("http://localhost/api/admin");
    const post = new Request(get.url, { method: "POST", headers: { origin: "http://localhost" } });
    expect((await GET(get as NextRequest, {})).status).toBe(403);
    expect((await POST(post as NextRequest, {})).status).toBe(403);
    expect(transaction).not.toHaveBeenCalled();
    expect(tx.theme.count).not.toHaveBeenCalled();
    expect(() => readCommand({ ...approve, actorId: "other" })).toThrow(ApiError);
  });

  it("管理员权限在事务内再次验证", async () => {
    tx.user.findUnique.mockResolvedValueOnce({ ...staff, restricted: true });
    await expect(moderate("staff", approve)).rejects.toMatchObject({ status: 403 });
    expect(tx.theme.updateMany).not.toHaveBeenCalled();
  });

  it.each([
    { ...approve, version: "4" }, { ...approve, revision: "" }, { ...approve, action: "hide" },
    { action: "resolve", id: "r", reason: "  " }, { action: "addTag", name: "含,分隔符" },
    { action: "setRole", role: "admin" }, { ...approve, action: "unhide", reason: "a".repeat(301) },
  ])("拒绝越界或缺失参数 %#", value => expect(() => readCommand(value)).toThrow(ApiError));

  it("统计全部主题和全局版本用量，支持约定的英文参数与分页", async () => {
    const page = await adminPage(new URLSearchParams("tab=pending&q=work&page=2"));
    expect(page.stats).toEqual({ users: 2, themes: 6, downloads: 14, usedBytes: 777, pending: 3, published: 3, reports: 1 });
    expect(tx.version.aggregate).toHaveBeenCalledWith({ _sum: { size: true } });
    expect(tx.theme.findMany).toHaveBeenCalledWith(expect.objectContaining({ skip: 12, take: 12 }));
    expect(page.items[0]).toMatchObject({ revision: approve.revision, version });
    expect(page.items[0]).not.toHaveProperty("versions");
    await expect(adminPage(new URLSearchParams("tab=constructor"))).rejects.toMatchObject({ status: 400 });
    await expect(adminPage(new URLSearchParams("page=-1"))).rejects.toMatchObject({ status: 400 });
  });
});

describe("审批快照与原子写入", () => {
  it.each([
    { title: "换了标题" }, { description: "更换说明" }, { tags: ["新标签"] }, { license: "free" },
    { current: 5 }, { updatedAt: new Date(2345) }, { versions: [{ ...version, sha256: "2".repeat(64) }] },
    { versions: [{ ...version, note: "更换版本说明" }] }, { owner: { ...item.owner, restricted: true } },
  ])("资料、权限、文件或版本变化后旧审核不能生效 %#", async delta => {
    tx.theme.findFirst.mockResolvedValue({ ...item, ...delta });
    await expect(moderate("staff", approve)).rejects.toMatchObject({ status: 409 });
    expect(tx.theme.updateMany).not.toHaveBeenCalled();
    expect(tx.audit.create).not.toHaveBeenCalled();
  });

  it("核对版本号，处理条件更新失败和序列化冲突", async () => {
    await expect(moderate("staff", { ...approve, version: 3 })).rejects.toMatchObject({ status: 409 });
    tx.theme.updateMany.mockResolvedValueOnce({ count: 0 });
    await expect(moderate("staff", approve)).rejects.toMatchObject({ status: 409 });
    transaction.mockRejectedValueOnce({ code: "P2034" });
    await expect(moderate("staff", approve)).rejects.toMatchObject({ status: 409 });
    expect(tx.audit.create).not.toHaveBeenCalled();
  });

  it("通过审核的写入带原状态、版本、时间和回收保护，同一事务内记录摘要", async () => {
    await moderate("staff", approve);
    expect(transaction).toHaveBeenCalledWith(expect.any(Function), { isolationLevel: "Serializable" });
    expect(tx.theme.updateMany).toHaveBeenCalledWith({
      where: expect.objectContaining({ id: "work", visibility: "public", status: "pending", current: 4,
        deletedAt: null, updatedAt: item.updatedAt }),
      data: { status: "approved", featured: false, reason: "" },
    });
    expect(tx.audit.create).toHaveBeenCalledWith({ data: {
      action: "approve", actorId: "staff", target: "work", detail: expect.stringContaining(approve.revision),
    } });
  });

  it("审计写入失败向事务抛出错误", async () => {
    tx.audit.create.mockRejectedValueOnce(new Error("审计失败"));
    await expect(moderate("staff", approve)).rejects.toThrow("审计失败");
  });

  it("锁定后只能解锁，公开作品回到待审，不能直接精选", async () => {
    const locked = { ...item, status: "hidden" };
    const snapshot = reviewSnapshot(locked);
    expect(allowedThemeActions(snapshot)).toEqual(["unhide"]);
    tx.theme.findFirst.mockResolvedValue(locked);
    await moderate("staff", { ...approve, revision: snapshot.revision, action: "unhide", reason: "更正" });
    expect(tx.theme.updateMany.mock.calls[0][0].data).toEqual({ status: "pending", featured: false, reason: "" });
    await expect(moderate("staff", { ...approve, revision: snapshot.revision, action: "feature" })).rejects.toMatchObject({ status: 409 });
    expect(allowedThemeActions({ ...snapshot, status: "approved" })).toContain("feature");
    expect(allowedThemeActions({ ...snapshot, status: "pending", visibility: "private" })).toEqual(["hide"]);
  });
});

describe("管理操作的审计覆盖", () => {
  it("限制仅适用于普通用户，且不能作用于本人", async () => {
    tx.user.findMany.mockResolvedValue([author]);
    const page = await adminPage(new URLSearchParams("tab=users"));
    if (!("revision" in page.items[0])) throw new Error("未返回用户快照");
    const payload = { action: "restrict", id: author.id, revision: page.items[0].revision, reason: "核实违规" };
    tx.user.findUnique.mockResolvedValueOnce(staff).mockResolvedValueOnce(author);
    await expect(moderate(author.id, payload)).rejects.toMatchObject({ status: 403 });
    tx.user.findUnique.mockResolvedValueOnce(staff).mockResolvedValueOnce(author);
    tx.user.updateMany.mockResolvedValue({ count: 1 });
    await moderate("staff", payload);
    expect(tx.user.updateMany.mock.calls[0][0].where).toMatchObject({ role: "user", restricted: false });
    expect(tx.audit.create.mock.calls[0][0].data).toMatchObject({ action: "restrict", target: author.id });
  });
  it("处理举报只关闭开放记录，标签操作绑定实际记录 ID", async () => {
    tx.report.findUnique.mockResolvedValue({ themeId: "work" });
    tx.report.updateMany.mockResolvedValue({ count: 1 });
    tx.tag.create.mockResolvedValue({ id: "t", name: "睡眠" });
    tx.tag.delete.mockResolvedValue({ id: "t", name: "睡眠" });
    await moderate("staff", { action: "resolve", id: "r", reason: "已下架" });
    await moderate("staff", { action: "addTag", name: "睡眠" });
    await moderate("staff", { action: "removeTag", id: "t" });
    expect(tx.report.updateMany.mock.calls[0][0].where).toEqual({ id: "r", status: "open" });
    expect(tx.audit.create.mock.calls.map(([{ data }]) => [data.action, data.target])).toEqual([
      ["resolve", "r"], ["addTag", "t"], ["removeTag", "t"],
    ]);
  });
});

describe("非公开作品的处置边界", () => {
  it.each(["private", "link"])("%s 作品只返回处置标识，仍按版本和完整快照锁定与解锁", async visibility => {
    const work = { ...item, visibility, status: "draft", reason: "不可外显" };
    tx.theme.findMany.mockResolvedValue([work]);
    tx.theme.findFirst.mockResolvedValue(work);
    const page = await adminPage(new URLSearchParams("tab=themes&q=work"));
    const revision = reviewSnapshot(work).revision;
    expect(page.items).toEqual([{
      id: "work", status: "draft", title: "非公开作品", visibility: "nonpublic", current: 4, revision,
    }]);
    const { where } = tx.theme.findMany.mock.calls[0][0];
    expect(where.AND[0]).toEqual({ deletedAt: null, sourceId: null, OR: [
      { visibility: "public" }, { status: "hidden" }, { reports: { some: { status: "open" } } },
    ] });
    expect(where.AND[1].OR).toEqual([{ id: "work" }, { visibility: "public", OR: expect.any(Array) }]);
    const payload = { id: "work", action: "hide", version: 4, revision, reason: "依据举报锁定" };
    await expect(moderate("staff", { ...payload, action: "approve" })).rejects.toMatchObject({ status: 409 });
    await moderate("staff", payload);
    expect(tx.theme.updateMany.mock.calls[0][0].data.status).toBe("hidden");
    expect(tx.theme.findFirst.mock.calls[0][0].where).toEqual({ ...where.AND[0], id: "work" });
    const locked = { ...work, status: "hidden" };
    tx.theme.findFirst.mockResolvedValue(locked);
    await expect(moderate("staff", { ...payload, action: "unhide" })).rejects.toMatchObject({ status: 409 });
    await moderate("staff", { ...payload, action: "unhide", revision: reviewSnapshot(locked).revision });
    expect(tx.theme.updateMany.mock.calls[1][0].data.status).toBe("draft");
    expect(tx.audit.create).toHaveBeenCalledTimes(2);
    expect(JSON.stringify(tx.audit.create.mock.calls)).not.toContain(item.title);
  });

  it("没有有效举报或锁定的非公开作品不可通过指定 ID 操作", async () => {
    tx.theme.findFirst.mockResolvedValue(null);
    await expect(moderate("staff", { ...approve, action: "hide", reason: "核查" })).rejects.toMatchObject({ status: 409 });
    expect(tx.theme.updateMany).not.toHaveBeenCalled();
    expect(tx.audit.create).not.toHaveBeenCalled();
  });

  it("举报搜索只匹配可审核的作品标题，私人、回收和副本标题均不回传", async () => {
    const original = { title: "可审核", visibility: "public", sourceId: null, deletedAt: null };
    const reports = [
      original, { ...original, visibility: "private" }, { ...original, visibility: "link" },
      { ...original, sourceId: "copy" }, { ...original, deletedAt: new Date() },
    ].map((theme, index) => ({
      id: "r" + index, reason: "核查请求", theme: { ...theme, id: String(index) },
    }));
    tx.report.findMany.mockResolvedValue(reports);
    const page = await adminPage(new URLSearchParams("tab=reports&q=work"));
    const { where } = tx.report.findMany.mock.calls[0][0];
    expect(where.OR.find((value: object) => "theme" in value).theme).toMatchObject({
      visibility: "public", sourceId: null, deletedAt: null,
    });
    expect(page.items).toEqual(reports.map(({ theme, ...report }, i) => ({
      ...report, theme: { id: theme.id, title: i === 0 ? "可审核" : "非公开作品", deletedAt: theme.deletedAt },
    })));
  });

  it("旧格式审计条目隐藏原作品标题，保留操作目标和新格式处置理由", async () => {
    tx.audit.findMany.mockResolvedValue([
      { action: "hide", target: "work", detail: "v4 · 私人标题 · " + approve.revision },
      { action: "unhide", target: "work", detail: "版本 v4 · " + approve.revision + " · 更正" },
    ]);
    const page = await adminPage(new URLSearchParams("tab=audits"));
    expect(JSON.stringify(page.items)).not.toContain("私人标题");
    expect(page.items[0]).toMatchObject({ target: "work", action: "hide" });
    expect(page.items[1]).toMatchObject({ detail: expect.stringContaining("更正") });
  });
});
