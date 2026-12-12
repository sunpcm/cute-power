import { readFileSync } from "node:fs";
import type { Share, User } from "@prisma/client";
import { describe, expect, it, vi } from "vitest";
import { dto, type Row, type Tx } from "@/lib/themes/data";
import { history, receiptItem } from "@/lib/themes/history";
import { action, checkFile, fields, fileQuery, multipart, patch, upload } from "@/lib/themes/input";
import { checkDistribution, checkSpace, permittedNumber, QUOTA, review } from "@/lib/themes/policy";
import { filename } from "@/lib/themes/files";
import { fingerprint, MAX_FILE_BYTES } from "@/lib/storage";

vi.mock("@/lib/db", () => ({ db: {} }));

const date = new Date("2026-12-01T12:00:00Z");
const viewer = { id: "reader", role: "user" };
const owner = { id: "artist", role: "user" };
const admin = { id: "staff", role: "admin" };
const row: Row = {
  id: "work", ownerId: owner.id, title: "当前标题", description: "当前说明", tags: ["公开"], license: "personal",
  visibility: "public", status: "approved", reason: "仅限内部", official: false, featured: true,
  current: 2, downloads: 0, deletedAt: null, sourceId: null, updatedAt: date, createdAt: date,
  owner: { id: owner.id, name: "作者", avatar: "paw", bio: "", restricted: false },
  favorites: [], _count: { favorites: 0 },
  versions: [2, 1].map(number => ({ number, format: number, size: number * 100, sha256: "a".repeat(64), note: "", createdAt: date })),
};
const link: Share = {
  id: "link", themeId: row.id, token: "s".repeat(43), number: 1, createdAt: date, revokedAt: null, expiresAt: null,
};
const receipt = { themeId: row.id, shareId: link.id, title: "下载时标题", number: 1, createdAt: date };

describe("公开审核与固定版本授权", () => {
  it("直接读取历史和本人字段仅限所有者，管理员自己上传的作品也按所有者处理", () => {
    expect(permittedNumber(row, null)).toBe(2);
    expect(() => permittedNumber(row, viewer, 1)).toThrow();
    expect(permittedNumber(row, owner, 1)).toBe(1);
    expect(() => permittedNumber(row, admin, 1)).toThrow();
    expect(permittedNumber(row, { ...admin, id: owner.id }, 1)).toBe(1);
    expect(dto(row, viewer)).not.toHaveProperty("reason");
    expect(dto(row, viewer).owner).not.toHaveProperty("restricted");
    expect(dto(row, owner)).toHaveProperty("reason");
    for (const field of ["reason", "sourceId", "deletedAt"]) {
      expect(dto(row, admin)).not.toHaveProperty(field);
      expect(dto(row, admin, 1)).not.toHaveProperty(field);
      expect(dto(row, { ...admin, id: owner.id })).toHaveProperty(field);
    }
  });

  it.each(["pending", "approved", "rejected", "hidden"])("管理员只能直接审核公开原作当前版（%s）", status => {
    const submission = { ...row, status };
    expect(permittedNumber(submission, admin)).toBe(2);
    expect(() => permittedNumber(submission, admin, 1)).toThrow();
    expect(() => permittedNumber({ ...submission, deletedAt: date }, admin)).toThrow();
    expect(() => permittedNumber({ ...submission, sourceId: "source" }, admin)).toThrow();
  });

  it.each(["private", "link"])("管理员读取他人的 %s 作品也须持有对应版链接", visibility => {
    const draft = { ...row, visibility, status: "draft" };
    expect(() => permittedNumber(draft, admin)).toThrow();
    expect(() => permittedNumber(draft, admin, 1)).toThrow();
    expect(permittedNumber(draft, admin, undefined, link)).toBe(1);
    expect(() => permittedNumber(draft, admin, 2, link)).toThrow();
    expect(() => permittedNumber({ ...draft, sourceId: "source" }, admin, 1, link)).toThrow();
    expect(permittedNumber({ ...draft, sourceId: "source" }, owner, 1)).toBe(1);
  });

  it.each(["pending", "draft", "rejected", "hidden"])("状态 %s 不得公开", status => {
    expect(() => permittedNumber({ ...row, status }, null)).toThrow();
  });

  it("更新后重审并清除精选，草稿不会自动上架", () => {
    expect(review("public")).toEqual({ status: "pending", reason: "", featured: false });
    expect(review("link").status).toBe("draft");
    expect(review("private").status).toBe("draft");
  });

  it("允许私有主题指定版链接，拒绝错版、错主题、到期、撤销或无效链接，不回退管理员权限", () => {
    const draft = { ...row, status: "draft", visibility: "private" };
    expect(permittedNumber(draft, null, undefined, link)).toBe(1);
    expect(() => permittedNumber(draft, viewer)).toThrow();
    expect(() => permittedNumber(row, admin, 2, link)).toThrow();
    for (const grant of [null, { ...link, themeId: "other" }, { ...link, revokedAt: date }, { ...link, expiresAt: date }])
      expect(() => permittedNumber(row, admin, undefined, grant, date.getTime())).toThrow();
  });

  it("锁定、限制、回收、个人副本对外关闭所有入口", () => {
    for (const state of [{ status: "hidden" }, { deletedAt: date }, { owner: { restricted: true } }, { sourceId: "source" }]) {
      expect(() => permittedNumber({ ...row, ...state }, viewer)).toThrow();
      expect(() => permittedNumber({ ...row, ...state }, viewer, undefined, link)).toThrow();
    }
    expect(() => permittedNumber({ ...row, deletedAt: date }, owner)).toThrow();
    expect(() => checkDistribution(false, "public", "source")).toThrow();
    expect(() => checkDistribution(false, "link", "source")).toThrow();
    expect(() => checkDistribution(true, "link")).toThrow();
    expect(() => checkDistribution(true, "private")).not.toThrow();
  });
});

describe("下载快照", () => {
  it("仍有效的私密分享返回固定版、原标题、当时链接和时间", () => {
    const result = receiptItem(receipt, { ...row, visibility: "private" }, link, viewer, Date.now());
    expect(result).toMatchObject({
      title: receipt.title, current: 1, format: 1, size: 100,
      downloadShare: link.token, downloadVersion: 1, downloadedAt: date,
    });
    expect(result).not.toHaveProperty("reason");
  });

  it("原链接失效后，不借用其他链接或登录权限", () => {
    for (const invalid of [undefined, { ...link, id: "new" }, { ...link, revokedAt: date }, { ...link, expiresAt: date },
      { ...link, number: 2 }, { ...link, themeId: "other" }]) {
      expect(receiptItem(receipt, row, invalid, admin, date.getTime())).toBeUndefined();
    }
    for (const state of [{ deletedAt: date }, { owner: { ...row.owner, restricted: true } }, { status: "hidden" }])
      expect(receiptItem(receipt, { ...row, ...state }, link, viewer, Date.now())).toBeUndefined();
  });

  it("普通下载遇到换版、转私密或重新送审时只保留当时快照", () => {
    const ordinary = { ...receipt, number: 2, shareId: null };
    expect(receiptItem(ordinary, row, undefined, viewer, Date.now())).not.toHaveProperty("downloadShare");
    for (const state of [{ visibility: "private" }, { status: "pending" }, { current: 3 }]) {
      expect(receiptItem(ordinary, { ...row, ...state }, undefined, viewer, Date.now())).toBeUndefined();
      expect(receiptItem(ordinary, { ...row, ...state }, undefined, admin, Date.now())).toBeUndefined();
    }
  });

  it("每笔记录独立保留，失效记录只有三项，按本人筛选", async () => {
    const findMany = vi.fn(async () => [receipt, receipt, { ...receipt, number: 2, shareId: null }]);
    const tx = {
      download: { findMany }, theme: { findMany: async () => [row] }, share: { findMany: async () => [] },
    } as unknown as Tx;
    const result = await history(tx, viewer as User);
    expect(findMany).toHaveBeenCalledWith(expect.objectContaining({ where: { userId: viewer.id } }));
    expect(result.items).toHaveLength(1);
    const snapshot = { title: receipt.title, number: 1, createdAt: date };
    expect(result.unavailable).toEqual([snapshot, snapshot]);
  });
});

describe("上传、配额与参数", () => {
  it("使用真实 v4 文件，保留逐字节摘要和文件大小", async () => {
    const bytes = readFileSync("official/png-sequence.cutepower");
    const form = new FormData();
    form.set("file", new File([bytes], "示例.cutepower"));
    form.set("title", " 示例 ");
    form.set("tags", '["星星","星星"]');
    const parsed = await multipart(new Request("http://localhost/", { method: "POST", body: form }));
    expect(fields(parsed)).toMatchObject({ title: "示例", tags: ["星星"], visibility: "private" });
    const file = await upload(parsed);
    expect(file.info).toMatchObject({ sha256: fingerprint(bytes), size: bytes.length, format: 4 });
    expect(Buffer.from(file.bytes).equals(bytes)).toBe(true);
  });
  it("拒绝空文件、错误格式、超限文件与不合规请求", async () => {
    for (const bytes of [Buffer.alloc(0), Buffer.from("{}"), Buffer.alloc(MAX_FILE_BYTES + 1)])
      expect(() => checkFile(bytes)).toThrow();
    expect(action.safeParse({ action: "share", version: 2, days: 3 }).success).toBe(false);
    expect(action.safeParse({ action: "share", version: 2, days: 0 }).success).toBe(true);
    expect(action.safeParse({ action: "copy", version: -1 }).success).toBe(false);
    expect(patch.safeParse({ official: true }).success).toBe(false);
    expect(patch.safeParse({ visibility: "public", status: "approved" }).success).toBe(false);
    expect(fileQuery.safeParse({ version: "1.0" }).success).toBe(false);
    expect(fileQuery.safeParse({ share: "" }).success).toBe(false);
    expect(() => checkSpace(QUOTA - 1, 1, 19)).not.toThrow();
    expect(() => checkSpace(QUOTA, 1)).toThrow();
    expect(() => checkSpace(0, 1, 20)).toThrow();
  });
  it("下载名保留中文，去除多重扩展名与换行", () => {
    const name = filename("小猫\r\n.cutepower.cutepower");
    expect(decodeURIComponent(name)).toContain("小猫__.cutepower");
    expect(name).not.toMatch(/\r|\n|\.cutepower\.cutepower/);
  });
});

it("所有官方种子符合主题和元数据约定，使用稳定 ID 和原始摘要", async () => {
  const { readCatalog } = await import("@/prisma/seed-catalog");
  const assets = await readCatalog();
  expect(assets.length).toBeGreaterThanOrEqual(6);
  expect(new Set(assets.map(asset => asset.id)).size).toBe(assets.length);
  for (const asset of assets) {
    expect(asset.id).toMatch(/^official_[0-9a-f]{32}$/);
    expect(asset.info.sha256).toBe(fingerprint(asset.bytes));
  }
});
