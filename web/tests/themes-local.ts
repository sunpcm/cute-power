// Opt-in integration probe. Run with tsx only against the migrated local stack.
import assert from "node:assert/strict";
import { randomBytes, randomUUID } from "node:crypto";
import { readFileSync } from "node:fs";
import { db } from "@/lib/db";
import { collectObject, readObject } from "@/lib/storage";
import { write } from "@/lib/themes/data";
import { fileResponse } from "@/lib/themes/files";
import { checkFile } from "@/lib/themes/input";
import { localStack } from "@/lib/themes/local";
import { act, addVersion, createTheme, editTheme, trash } from "@/lib/themes/mutations";
import { detail, library, market, shared } from "@/lib/themes/queries";

let step = "本机配置";
function fixture() {
  // Whitespace creates a unique valid payload, distinct from all seed assets.
  const tail = [...randomBytes(32)].map(x => x.toString(2).padStart(8, "0")).join("")
    .replaceAll("0", " ").replaceAll("1", "\t");
  const bytes = Buffer.concat([readFileSync("official/png-sequence.cutepower"), Buffer.from(tail)]);
  return { bytes, info: { ...checkFile(bytes), note: "本地自测" } };
}

async function exercise() {
  if (process.env.S3_BUCKET !== "cute-power-web06-e2e" || process.env.S3_ENDPOINT !== "http://127.0.0.1:59107")
    throw new Error("自测仅使用独立的 .env.e2e");
  localStack();
  const first = fixture(), second = fixture();
  const prefix = "themes-probe-" + randomUUID();
  const ids = [prefix + "-1", prefix + "-2"];
  step = "建立本次独立测试账号";
  await db.user.createMany({ data: ids.map(id => ({ id, name: "测试", email: "internal:" + id })) });
  try {
    const [a, b] = await Promise.all(ids.map(id => db.user.findUniqueOrThrow({ where: { id } })));
    const history = () => library(new URLSearchParams({ tab: "downloads" }), b);
    step = "校验与写入私有对象";
    const { theme } = await createTheme(a, {
      title: "原始标题", visibility: "private", license: "personal", tags: [prefix], description: "",
    }, first);
    const id = theme.id;
    // Simulate the role only in the service input, never promote a DB account.
    const reviewer = { id: b.id, role: "admin" };
    const ownerAdmin = { id: a.id, role: "admin" };
    const reviewFile = (query: string) => fileResponse(id, new Request("http://localhost/file?" + query), reviewer);
    const file = (query: string, method = "GET") =>
      fileResponse(id, new Request("http://localhost/file?" + query, { method }), b);
    const catalogue = () => market(new URLSearchParams({ owner: a.id, sort: "popular" }), b);
    assert.equal((await catalogue()).tags.includes(prefix), false);
    await assert.rejects(detail(id, b), { status: 404 });
    await assert.rejects(detail(id, reviewer), { status: 404 });
    await assert.rejects(reviewFile(""), { status: 404 });
    step = "固定分享版本与下载回执";
    const grant = await act(id, a, { action: "share", version: 1, days: 1 });
    assert("share" in grant);
    const query = "share=" + grant.share.token;
    await addVersion(id, a, second);
    step = "跨账号管理员按指定链接读取和本人历史隔离";
    assert.deepEqual((await detail(id, ownerAdmin)).versions.map(v => v.number), [2, 1]);
    assert.deepEqual((await shared(grant.share.token, reviewer)).versions.map(v => v.number), [1]);
    assert(Buffer.from(await (await reviewFile(query)).arrayBuffer()).equals(first.bytes));
    await assert.rejects(reviewFile(query + "&version=2"), { status: 404 });
    await editTheme(id, a, { visibility: "link" });
    await assert.rejects(detail(id, reviewer), { status: 404 });
    await assert.rejects(reviewFile("version=2"), { status: 404 });
    step = "固定分享版本与下载回执";
    await assert.rejects(file(query + "&version=2&download=1"), { status: 404 });
    await file(query);
    await file(query + "&download=1", "HEAD");
    assert.equal((await history()).items.length, 0);
    const response = await file(query + "&download=1");
    assert(Buffer.from(await response.arrayBuffer()).equals(first.bytes));
    const live = await history();
    assert(live.items.length === 1 && "downloadShare" in live.items[0] && live.items[0].downloadShare === grant.share.token);
    assert.equal(live.items[0].current, 1);
    step = "独立副本、撤销与历史快照";
    const saved = await act(id, b, { action: "copy", share: grant.share.token, version: 1 });
    assert("theme" in saved);
    assert.equal(saved.theme.sourceId, id);
    await assert.rejects(detail(saved.theme.id, ownerAdmin), { status: 404 });
    await assert.rejects(fileResponse(saved.theme.id, new Request("http://localhost/file"), ownerAdmin), { status: 404 });
    await assert.rejects(editTheme(saved.theme.id, b, { visibility: "public" }), { status: 403 });
    await assert.rejects(act(saved.theme.id, b, { action: "share", version: 1, days: 7 }), { status: 403 });
    await act(id, a, { action: "revoke", shareId: grant.share.id });
    await assert.rejects(shared(grant.share.token, b), { status: 404 });
    await assert.rejects(reviewFile(query), { status: 404 });
    await assert.rejects(file(query + "&download=1"), { status: 404 });
    await editTheme(id, a, { title: "新标题", visibility: "public" });
    step = "管理员审核公开原作仅见当前版";
    const pending = await detail(id, reviewer);
    assert.equal(pending.theme.status, "pending");
    assert.deepEqual(pending.versions.map(v => v.number), [2]);
    assert(!("shares" in pending));
    for (const key of ["reason", "sourceId", "deletedAt"]) assert(!(key in pending.theme));
    assert(Buffer.from(await (await reviewFile("version=2")).arrayBuffer()).equals(second.bytes));
    await assert.rejects(reviewFile("version=1"), { status: 404 });
    const expired = await history();
    assert("unavailable" in expired && expired.unavailable.length === 1);
    assert.equal(expired.unavailable[0].title, "原始标题");
    assert.deepEqual(Object.keys(expired.unavailable[0]).sort(), ["createdAt", "number", "title"]);
    step = "模拟审核通过、限制、重审与旧版本隔离";
    await db.theme.update({ where: { id }, data: { status: "approved" } });
    assert.equal((await catalogue()).total, 1);
    await act(id, b, { action: "favorite", value: true });
    await file("download=1");
    await file("download=1");
    assert.equal((await history()).items.length, 2);
    assert.equal((await detail(id, b)).versions.length, 1);
    assert.equal((await detail(id, b)).theme.downloads, 3);
    await assert.rejects(file("version=1"), { status: 404 });
    await assert.rejects(reviewFile("version=1"), { status: 404 });
    await db.user.update({ where: { id: a.id }, data: { restricted: true } });
    assert.equal((await catalogue()).total, 0);
    await assert.rejects(file(""), { status: 404 });
    await assert.rejects(act(id, a, { action: "share", version: 2, days: 1 }), { status: 403 });
    await db.user.update({ where: { id: a.id }, data: { restricted: false } });
    await act(id, a, { action: "restoreVersion", version: 1 });
    assert.equal((await detail(id, a)).theme.status, "pending");
    assert.equal((await detail(id, a)).theme.current, 3);
    await assert.rejects(detail(id, b), { status: 404 });
    await db.theme.update({ where: { id }, data: { status: "approved" } });
    const updated = await history();
    assert("unavailable" in updated && updated.unavailable.length === 3 && !updated.items.length);
    await db.theme.update({ where: { id }, data: { status: "hidden" } });
    await assert.rejects(editTheme(id, a, { visibility: "private" }), { status: 403 });
    step = "回收、恢复、锁定与配额";
    await trash(id, a);
    assert.equal((await library(new URLSearchParams({ tab: "trash" }), a)).usedBytes, 2 * first.bytes.length + second.bytes.length);
    await act(id, a, { action: "restoreTrash" });
    assert.equal((await detail(id, a)).theme.status, "hidden");
    await trash(id, a);
    await act(id, a, { action: "purge" });
    assert.equal((await history()).items.length, 0);
    step = "断开数据库重连、原作删除后副本引用与清理";
    await db.$disconnect();
    assert.equal((await library(new URLSearchParams({ tab: "saved" }), b)).usedBytes, first.bytes.length);
    assert.equal(await write(tx => collectObject(tx, first.info.sha256, true)), false);
    const original = await fileResponse(saved.theme.id, new Request("http://localhost/file"), b);
    assert(Buffer.from(await original.arrayBuffer()).equals(first.bytes));
    step = "并发版本上限与去重引用";
    for (let i = 2; i <= 19; i++) await addVersion(saved.theme.id, b, first);
    const results = await Promise.allSettled([
      addVersion(saved.theme.id, b, first), addVersion(saved.theme.id, b, first),
    ]);
    assert.equal(results.filter(r => r.status === "fulfilled").length, 1);
    assert(results.some(r => r.status === "rejected" && r.reason.status === 409));
    assert.equal((await detail(saved.theme.id, b)).versions.length, 20);
    assert.equal((await library(new URLSearchParams({ tab: "saved" }), b)).usedBytes, first.bytes.length * 20);
    step = "最后引用移除后的对象回收";
    await trash(saved.theme.id, b);
    await act(saved.theme.id, b, { action: "purge" });
    assert.equal(await write(tx => collectObject(tx, first.info.sha256, true)), true);
    await assert.rejects(readObject(first.info), { status: 503 });
    console.log("Postgres + S3 独立自测通过，未启动 Web。");
    console.log("已验证非本人管理员不可直接读取私有、链接、云端副本和历史版，审核仅见公开原作当前版，分享遵循原链接授权。");
    console.log("已验证固定版分享、下载记录、撤销与失效快照、公开后重新审核及历史隔离。");
    console.log("已验证锁定和限制状态、回收与恢复、断开重连、独立副本、并发版本上限及最后引用回收。");
    console.log("仅在服务层输入模拟管理员角色，管理状态仅作用于本次测试作品及账号。");
  } finally {
    await db.theme.deleteMany({ where: { ownerId: { in: ids } } });
    await db.user.deleteMany({ where: { id: { in: ids } } });
    for (const file of [first, second]) await write(tx => collectObject(tx, file.info.sha256, true));
    console.log("本次测试账号、作品与独有对象已清理");
  }
}

exercise().catch(error => {
  console.error("本地验证未通过", step, error?.name, error?.status ?? error?.code ?? "");
  process.exitCode = 1;
}).finally(() => db.$disconnect());
