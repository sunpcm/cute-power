import { randomBytes } from "node:crypto";
import type { Session, User, Verification } from "@prisma/client";
import { beforeEach, describe, expect, it, vi } from "vitest";
import { issueCode, limiter, nextWindow, verifyCode } from "@/lib/auth/otp";
import { digest, newCode, newToken } from "@/lib/auth/identity";
import { currentUser, requireAdmin, requireUser } from "@/lib/auth";
import { sendCode } from "@/lib/mailer";
import { POST as logout } from "@/app/api/auth/logout/route";
import { NextRequest } from "next/server";
import { POST as requestCode } from "@/app/api/auth/code/route";
import { POST as verify } from "@/app/api/auth/verify/route";
import { GET as health } from "@/app/api/health/route";
import { GET as author } from "@/app/api/users/[id]/route";
import { GET as me, PATCH as updateMe } from "@/app/api/auth/me/route";

const fake = vi.hoisted(() => ({
  ping: vi.fn(), author: vi.fn(), profile: vi.fn(),
  mail: vi.fn(), get: vi.fn(), set: vi.fn(),
  find: vi.fn(), revoke: vi.fn(), transaction: vi.fn(),
  activate: vi.fn(), removeOld: vi.fn(),
}));
vi.mock("@/lib/db", () => ({
  db: {
    $queryRaw: fake.ping,
    user: { findUnique: fake.author, update: fake.profile },
    $transaction: fake.transaction,
    verification: { updateMany: fake.activate, deleteMany: fake.removeOld },
    session: { findUnique: fake.find, deleteMany: fake.revoke },
  },
}));
vi.mock("nodemailer", () => ({ default: { createTransport: () => ({ sendMail: fake.mail }) } }));
vi.mock("next/headers", () => ({ cookies: async () => ({ get: fake.get, set: fake.set }) }));

const email = "unit@example.test";
let row: Verification | undefined;
let account: User | undefined;
let session: Session | undefined;
let sent = "";

beforeEach(() => {
  vi.resetAllMocks();
  vi.stubEnv("AUTH_SECRET", randomBytes(32).toString("hex"));
  vi.stubEnv("ADMIN_EMAILS", "");
  vi.stubEnv("APP_ORIGIN", "http://127.0.0.1:3216");
  vi.stubEnv("COOKIE_SECURE", "false");
  vi.stubEnv("SMTP_HOST", "localhost");
  vi.stubEnv("SMTP_PORT", "51026");
  vi.stubEnv("SMTP_FROM", "sender@example.test");
  vi.stubEnv("SMTP_USER", "");
  vi.stubEnv("SMTP_PASS", "");
  vi.stubEnv("SMTP_SECURE", "false");
  row = account = session = undefined;
  sent = "";
  fake.mail.mockImplementation(async ({ text }) => {
    sent = text.match(/验证码：(\d{6})/)?.[1] ?? "";
    return { accepted: [email], rejected: [] };
  });
  fake.transaction.mockImplementation(fn => fn({
    $queryRaw: async () => row ? [row] : [],
    verification: {
      create: ({ data }: {data: Verification}) => { row = { ...data, id: "test" }; },
      update: ({ data }: {data: Partial<Verification>}) => {
        if (!row) throw new Error("缺少记录");
        if (data.attempts && typeof data.attempts === "object") row.attempts++;
        else Object.assign(row, data);
      },
    },
    user: { upsert: ({ create }: {create: User}) => account = { ...create, id: "user" } },
    session: {
      deleteMany: fake.revoke,
      create: ({ data }: {data: Session}) => { session = data; },
    },
  }));
  fake.activate.mockImplementation(({ where, data }) => {
    if (!row || row.codeHash !== where.codeHash) return { count: 0 };
    row.codeHash = data.codeHash;
    return { count: 1 };
  });
});

describe("验证码与会话", () => {
  it("仅在投递后激活，成功后原子消费，注册昵称不取邮箱，持久化只保存摘要", async () => {
    vi.stubEnv("ADMIN_EMAILS", email);
    await issueCode(email);
    expect(sent.length).toBe(6);
    expect(row?.codeHash.length).toBe(64);
    expect(JSON.stringify(row).includes(email)).toBe(false);
    expect(account).toBeUndefined();
    const result = await verifyCode(email, sent);
    expect(result.user.role).toBe("admin");
    expect(result.user.name.includes(email.split("@")[0])).toBe(false);
    expect(session?.tokenHash === digest("session", result.token)).toBe(true);
    expect(session?.tokenHash === result.token).toBe(false);
    await expect(verifyCode(email, sent)).rejects.toMatchObject({ status: 400 });
    await expect(issueCode(email)).rejects.toMatchObject({ status: 429 });
  });

  it("错误计数写入，第五次后即使正确也无法消费", async () => {
    await issueCode(email);
    const wrong = (sent[0] === "1" ? "2" : "1") + sent.slice(1);
    for (let i = 0; i < 5; i++) await expect(verifyCode(email, wrong)).rejects.toMatchObject({ status: 400 });
    expect(row?.attempts).toBe(5);
    await expect(verifyCode(email, sent)).rejects.toMatchObject({ status: 400 });
    expect(session).toBeUndefined();
  });

  it("过期拒绝登录，SMTP 失败也不能登录或泄露底层错误", async () => {
    await issueCode(email);
    row!.expiresAt = new Date(0);
    await expect(verifyCode(email, sent)).rejects.toMatchObject({ status: 400 });
    row!.sentAt = new Date(0);
    fake.mail.mockRejectedValueOnce(new Error("private smtp error"));
    await expect(issueCode(email)).rejects.toMatchObject({ status: 503, message: "验证码发送失败，请稍后重试" });
    await expect(verifyCode(email, sent)).rejects.toMatchObject({ status: 400 });
    expect(session).toBeUndefined();
    fake.mail.mockResolvedValueOnce({ accepted: [], rejected: [email] });
    await expect(sendCode(email, newCode())).rejects.toMatchObject({ status: 503 });
  });

  it("邮箱发送窗口与进程级限频按时重开，缺失密钥时拒绝发送", async () => {
    const now = new Date();
    const saved = { windowFrom: now, sentAt: new Date(0), sends: 5 } as Verification;
    expect(() => nextWindow(saved, now)).toThrow();
    expect(nextWindow(saved, new Date(+now + 3600000)).sends).toBe(1);
    const guard = limiter(1);
    guard(+now);
    expect(() => guard(+now + 1)).toThrow();
    guard(+now + 60000);
    vi.stubEnv("AUTH_SECRET", "");
    await expect(issueCode(email)).rejects.toThrow();
    expect(fake.mail.mock.calls.length).toBe(0);
  });

  it("游客、过期会话、撤销管理员与登出都遵守服务端状态", async () => {
    await expect(requireUser()).rejects.toMatchObject({ status: 401 });
    fake.get.mockReturnValue({ value: newToken() });
    fake.find.mockResolvedValueOnce({ expiresAt: new Date(0) });
    expect(await currentUser()).toBeNull();
    fake.find.mockResolvedValue({ expiresAt: new Date(Date.now() + 60000), user: { role: "admin", email } });
    await expect(requireAdmin()).rejects.toMatchObject({ status: 403 });
    vi.stubEnv("ADMIN_EMAILS", email);
    expect((await requireAdmin()).role).toBe("admin");
    const req = new NextRequest("http://127.0.0.1:3216/api/auth/logout", {
      method: "POST", headers: { origin: "http://127.0.0.1:3216" },
    });
    expect((await logout(req, {})).status).toBe(200);
    expect(fake.revoke.mock.calls.length).toBe(1);
    expect(fake.set.mock.calls[0][2].maxAge).toBe(0);
  });
});

describe("账号 API", () => {
  const origin = "http://127.0.0.1:3216";
  function json(path: string, method: string, body?: unknown) {
    return new NextRequest(origin + path, {
      method, headers: { origin, "content-type": "application/json" },
      body: JSON.stringify(body),
    });
  }

  it("验证码登录全流程设置 Cookie，不向客户端返回验证码或会话令牌", async () => {
    const sentResponse = await requestCode(json("/api/auth/code", "POST", { email }), {});
    expect(sentResponse.status).toBe(200);
    expect(Object.keys(await sentResponse.json())).toEqual(["ok"]);
    const response = await verify(json("/api/auth/verify", "POST", { email, code: sent }), {});
    expect(response.status).toBe(200);
    const data = await response.json();
    expect(Object.keys(data)).toEqual(["user"]);
    expect(data.user.role).toBe("user");
    expect(fake.set.mock.calls.length).toBe(1);
    expect(fake.set.mock.calls[0][2]).toMatchObject({ httpOnly: true, sameSite: "lax", secure: false });
    expect(fake.set.mock.calls[0][1] === undefined).toBe(false);
    expect(session?.tokenHash === digest("session", fake.set.mock.calls[0][1])).toBe(true);
  });

  it("访客不能改资料，登录后仍禁止修改角色，公开查询只选作者字段", async () => {
    const path = "/api/auth/me";
    expect(await (await me(json(path, "GET"), {})).json()).toEqual({ user: null });
    expect((await updateMe(json(path, "PATCH", { name: "新名字" }), {})).status).toBe(401);
    fake.get.mockReturnValue({ value: newToken() });
    const user = { id: "user", name: "测试", email, role: "user", restricted: false, avatar: "cat", bio: "" };
    fake.find.mockResolvedValue({ expiresAt: new Date(Date.now() + 60000), user });
    expect((await updateMe(json(path, "PATCH", { role: "admin" }), {})).status).toBe(400);
    expect(fake.profile.mock.calls.length).toBe(0);
    fake.profile.mockResolvedValue({ ...user, name: "新名字" });
    expect((await updateMe(json(path, "PATCH", { name: "新名字" }), {})).status).toBe(200);
    expect(fake.profile.mock.calls[0][0]).toEqual({ where: { id: user.id }, data: { name: "新名字" } });
    const params = Promise.resolve({ id: user.id });
    expect((await author(json("/api/users/user", "GET"), { params })).status).toBe(404);
    expect(fake.author.mock.calls[0][0].select).toEqual({ id: true, name: true, avatar: true, bio: true });
  });

  it("健康检查执行只读查询，故障不暴露底层错误", async () => {
    const ping = () => health(json("/api/health", "GET"), {});
    fake.ping.mockResolvedValueOnce([{}]).mockRejectedValueOnce(new Error("internal"));
    expect(await (await ping()).json()).toEqual({ ok: true });
    const failure = await ping();
    expect(failure.status).toBe(503);
    expect(await failure.text()).not.toContain("internal");
    expect(fake.ping.mock.calls.length).toBe(2);
  });
});
