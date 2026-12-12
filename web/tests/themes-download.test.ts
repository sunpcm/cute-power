import { beforeEach, describe, expect, it, vi } from "vitest";
import { fileResponse } from "@/lib/themes/files";
import { detail, shared } from "@/lib/themes/queries";
import { ApiError } from "@/lib/http";

const mocks = vi.hoisted(() => ({
  theme: { findUnique: vi.fn() },
  share: { findUnique: vi.fn(), findMany: vi.fn() },
  download: { create: vi.fn() },
  $queryRaw: vi.fn(),
  $executeRaw: vi.fn(),
  read: vi.fn(),
}));
vi.mock("@/lib/db", () => ({
  db: { $transaction: (fn: (tx: typeof mocks) => unknown) => fn(mocks) },
}));
vi.mock("@/lib/storage", () => ({ readObject: mocks.read, MAX_FILE_BYTES: 33554432 }));

const viewer = { id: "reader", role: "user" };
const row = {
  id: "t", ownerId: "writer", owner: { restricted: false }, status: "approved", visibility: "public",
  current: 1, title: "下载时标题", versions: [{ number: 1, sha256: "a".repeat(64) }],
  sourceId: null, deletedAt: null, reason: "审核意见", favorites: [], _count: { favorites: 0 },
};
const grant = { themeId: "t", number: 1, id: "share-id", revokedAt: null, expiresAt: null };
const bytes = new Uint8Array([1, 2, 3]);
const request = (query: string, method = "GET") =>
  new Request("http://localhost/api/themes/t/file?" + query, { method });
const download = "version=1&download=1";
const byShare = download + "&share=" + "s".repeat(43);

beforeEach(() => {
  vi.clearAllMocks();
  mocks.theme.findUnique.mockResolvedValue(row);
  mocks.share.findUnique.mockResolvedValue(grant);
  mocks.read.mockResolvedValue(bytes);
});

describe("管理员跨账号读取", () => {
  const admin = { id: "reviewer", role: "admin" };
  const submission = {
    ...row, current: 2, status: "pending",
    versions: [{ number: 2, sha256: "b".repeat(64) }, ...row.versions],
  };
  it("待审详情只给当前版，旧版本文件不触发对象读取", async () => {
    mocks.theme.findUnique.mockResolvedValue(submission);
    const result = await detail("t", admin);
    expect(result.versions.map(v => v.number)).toEqual([2]);
    expect(result).not.toHaveProperty("shares");
    expect(mocks.share.findMany).not.toHaveBeenCalled();
    for (const field of ["reason", "deletedAt", "sourceId"]) expect(result.theme).not.toHaveProperty(field);
    await expect(fileResponse("t", request(download), admin)).rejects.toMatchObject({ status: 404 });
    expect(mocks.read).not.toHaveBeenCalled();
    expect((await fileResponse("t", request("version=2"), admin)).status).toBe(200);
  });
  it("审核途中改为私有，二次检查拒绝交付和计数", async () => {
    mocks.theme.findUnique.mockResolvedValueOnce(submission)
      .mockResolvedValueOnce({ ...submission, visibility: "private" });
    await expect(fileResponse("t", request("download=1"), admin)).rejects.toMatchObject({ status: 404 });
    expect(mocks.read).toHaveBeenCalledTimes(1);
    expect(mocks.$executeRaw).not.toHaveBeenCalled();
    expect(mocks.download.create).not.toHaveBeenCalled();
  });
  it("私有、链接、云端副本都不向管理员直接开放详情或文件", async () => {
    for (const change of [{ visibility: "private" }, { visibility: "link" }, { sourceId: "source" }]) {
      mocks.theme.findUnique.mockResolvedValue({ ...submission, ...change });
      await expect(detail("t", admin)).rejects.toMatchObject({ status: 404 });
      await expect(fileResponse("t", request(""), admin)).rejects.toMatchObject({ status: 404 });
    }
    expect(mocks.read).not.toHaveBeenCalled();
    expect(mocks.share.findMany).not.toHaveBeenCalled();
  });
  it("管理员持链接仅返回指定旧版，撤销后详情和文件均失效", async () => {
    mocks.theme.findUnique.mockResolvedValue({ ...submission, visibility: "private" });
    const token = "s".repeat(43);
    const result = await shared(token, admin);
    expect(result.versions.map(v => v.number)).toEqual([1]);
    expect(result.theme.current).toBe(1);
    expect(result.theme).not.toHaveProperty("reason");
    expect((await fileResponse("t", request("share=" + token), admin)).status).toBe(200);
    mocks.share.findUnique.mockResolvedValue({ ...grant, revokedAt: new Date() });
    await expect(shared(token, admin)).rejects.toMatchObject({ status: 404 });
    await expect(fileResponse("t", request(byShare), admin)).rejects.toMatchObject({ status: 404 });
    expect(mocks.read).toHaveBeenCalledTimes(1);
  });
});

describe("下载计数与回执", () => {
  it("预览和 HEAD 不计数，匿名成功下载只计作品下载量", async () => {
    await fileResponse("t", request(""), viewer);
    await fileResponse("t", request(download, "HEAD"), viewer);
    expect(mocks.$executeRaw).not.toHaveBeenCalled();
    await fileResponse("t", request(download), null);
    expect(mocks.$executeRaw).toHaveBeenCalledTimes(1);
    expect(mocks.download.create).not.toHaveBeenCalled();
  });
  it("重复登录下载逐笔记录标题和原分享 ID，普通下载不绑定链接", async () => {
    for (const query of [byShare, byShare, download]) {
      const response = await fileResponse("t", request(query), viewer);
      expect(response.headers.get("Cache-Control")).toContain("no-store");
      expect(response.headers.get("Content-Disposition")).toContain("attachment");
      expect(new Uint8Array(await response.arrayBuffer())).toEqual(bytes);
    }
    expect(mocks.$executeRaw).toHaveBeenCalledTimes(3);
    expect(mocks.download.create.mock.calls.map(([arg]) => arg.data)).toEqual(
      [grant.id, grant.id, null].map(shareId => ({ themeId: "t", userId: "reader", number: 1, title: row.title, shareId })),
    );
  });
  it("对象校验失败不写历史", async () => {
    mocks.read.mockRejectedValueOnce(new ApiError(502, "校验失败"));
    await expect(fileResponse("t", request(download), viewer)).rejects.toMatchObject({ status: 502 });
    expect(mocks.$executeRaw).not.toHaveBeenCalled();
    expect(mocks.download.create).not.toHaveBeenCalled();
  });
  it("S3 读取期间撤销链接或重新送审，不交付文件也不计数", async () => {
    mocks.share.findUnique.mockResolvedValueOnce(grant).mockResolvedValueOnce({ ...grant, revokedAt: new Date() });
    await expect(fileResponse("t", request(byShare), viewer)).rejects.toMatchObject({ status: 404 });
    mocks.theme.findUnique.mockResolvedValueOnce(row).mockResolvedValueOnce({ ...row, status: "pending" });
    await expect(fileResponse("t", request(download), viewer)).rejects.toMatchObject({ status: 404 });
    expect(mocks.read).toHaveBeenCalledTimes(2);
    expect(mocks.$executeRaw).not.toHaveBeenCalled();
    expect(mocks.download.create).not.toHaveBeenCalled();
  });
});
