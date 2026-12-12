import { beforeEach, describe, expect, it, vi } from "vitest";
import type { Prisma } from "@prisma/client";
import { collectObject, fingerprint, objectKey, putObject, readObject, storedHashes } from "@/lib/storage";

const { send } = vi.hoisted(() => ({ send: vi.fn() }));
vi.mock("@aws-sdk/client-s3", async importOriginal => ({
  ...await importOriginal<typeof import("@aws-sdk/client-s3")>(),
  S3Client: class { send = send; },
}));

const bytes = new Uint8Array([1, 2, 3]);
const ref = { sha256: fingerprint(bytes), size: bytes.length };
const absent = { $metadata: { httpStatusCode: 404 } };
const response = (body: Uint8Array) => ({
  ContentLength: body.length, Body: { transformToByteArray: async () => body, destroy: vi.fn() },
});
const lock = vi.fn();
const findFirst = vi.fn();
const tx = { $queryRaw: lock, version: { findFirst } } as unknown as Prisma.TransactionClient;
const commands = () => send.mock.calls.map(([command]) => command.constructor.name);

beforeEach(() => {
  for (const key of ["S3_ENDPOINT", "S3_BUCKET", "S3_REGION", "S3_ACCESS_KEY_ID", "S3_SECRET_ACCESS_KEY"])
    vi.stubEnv(key, "unit-test");
  send.mockReset();
  lock.mockReset();
  findFirst.mockReset();
});

describe("私有对象存储", () => {
  it("缺桶时创建，首次写入后逐字节回读，默认无公共权限", async () => {
    send.mockRejectedValueOnce(absent).mockResolvedValueOnce({})
      .mockRejectedValueOnce(absent).mockResolvedValueOnce({}).mockResolvedValueOnce(response(bytes));
    await putObject(tx, ref, bytes);
    expect(lock).toHaveBeenCalledTimes(1);
    expect(commands()).toEqual(["HeadBucketCommand", "CreateBucketCommand", "GetObjectCommand",
      "PutObjectCommand", "GetObjectCommand"]);
    const input = send.mock.calls[3][0].input;
    expect(input).toMatchObject({ Key: objectKey(ref.sha256), Body: bytes, CacheControl: "private, no-store" });
    expect(input).not.toHaveProperty("ACL");
  });
  it("同摘要命中直接校验，不重复 PUT", async () => {
    send.mockResolvedValueOnce({}).mockResolvedValueOnce(response(bytes));
    await putObject(tx, ref, bytes);
    expect(commands()).toEqual(["HeadBucketCommand", "GetObjectCommand"]);
  });
  it("长度错误、内容损坏或存储服务错误均不返回文件，也不写覆盖", async () => {
    send.mockResolvedValueOnce(response(new Uint8Array([1, 2])));
    await expect(readObject(ref)).rejects.toMatchObject({ status: 502 });
    send.mockResolvedValueOnce(response(new Uint8Array([1, 2, 4])));
    await expect(readObject(ref)).rejects.toMatchObject({ status: 502 });
    send.mockResolvedValueOnce({}).mockRejectedValueOnce({ $metadata: { httpStatusCode: 403 } });
    await expect(putObject(tx, ref, bytes)).rejects.toMatchObject({ status: 503 });
    expect(commands()).not.toContain("PutObjectCommand");
    expect(() => objectKey("invalid")).toThrow();
  });
  it("清理前加事务锁再查引用，预览和仍被副本引用的对象不删除", async () => {
    findFirst.mockResolvedValueOnce({ id: "copy" }).mockResolvedValue(null);
    expect(await collectObject(tx, ref.sha256, true)).toBe(false);
    expect(await collectObject(tx, ref.sha256, false)).toBe(true);
    expect(send).not.toHaveBeenCalled();
    expect(await collectObject(tx, ref.sha256, true)).toBe(true);
    expect(commands()).toEqual(["DeleteObjectCommand"]);
    expect(lock.mock.invocationCallOrder[0]).toBeLessThan(findFirst.mock.invocationCallOrder[0]);
    expect(findFirst).toHaveBeenCalledWith(expect.objectContaining({ where: { sha256: ref.sha256 } }));
  });
  it("翻页仅处理专属前缀的规范摘要", async () => {
    send.mockResolvedValueOnce({ Contents: [{ Key: "themes/v1/sha256/bad" }], NextContinuationToken: "next" })
      .mockResolvedValueOnce({ Contents: [{ Key: objectKey(ref.sha256) }] });
    const hashes = [];
    for await (const hash of storedHashes()) hashes.push(hash);
    expect(hashes).toEqual([ref.sha256]);
    expect(send.mock.calls[1][0].input).toMatchObject({ Prefix: "themes/v1/sha256/", ContinuationToken: "next" });
  });
});
