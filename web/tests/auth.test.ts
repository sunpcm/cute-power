import { readFileSync } from "node:fs";
import { NextRequest } from "next/server";
import { beforeEach, describe, expect, it, vi } from "vitest";
import type { Download, User } from "@prisma/client";
import { emailInput, input, profileInput, verifyInput } from "@/lib/auth/input";
import { authorFields, cookieOptions, me, roleFor } from "@/lib/auth/identity";
import { ApiError, route } from "@/lib/http";

const origin = "http://127.0.0.1:3216";
const req = (options: RequestInit = {}) => new NextRequest("http://internal:3000/api/test", {
  method: "POST", headers: { origin }, ...options,
} as ConstructorParameters<typeof NextRequest>[1]);

beforeEach(() => {
  vi.stubEnv("APP_ORIGIN", origin);
  vi.stubEnv("COOKIE_SECURE", "false");
});

describe("账号输入", () => {
  it("规范化邮箱并拒绝额外字段、内部账号、多个收件人和非六位数字", () => {
    const email = "friend@example.test";
    expect(emailInput.parse({ email: "  FRIEND@example.test " }).email).toBe(email);
    for (const bad of ["internal:official-catalog", email + ", " + email, "bad\r\n" + email]) {
      expect(emailInput.safeParse({ email: bad }).success).toBe(false);
    }
    expect(verifyInput.safeParse({ email, code: "0".repeat(6) }).success).toBe(true);
    for (const code of ["1".repeat(5), "1".repeat(7), "abcdef", 42]) {
      expect(verifyInput.safeParse({ email, code }).success).toBe(false);
    }
    expect(emailInput.safeParse({ email, role: "admin" }).success).toBe(false);
  });

  it("资料只接受预设头像和有限长度的昵称与简介", () => {
    expect(profileInput.parse({ name: " 小爪 ", avatar: "cat" }).name).toBe("小爪");
    for (const patch of [{}, { role: "admin" }, { restricted: false }, { email: "x" },
      { avatar: "https://example.com" }, { name: " " }, { name: "a\nb" },
      { name: "名".repeat(33) }, { bio: "字".repeat(201) }]) {
      expect(profileInput.safeParse(patch).success).toBe(false);
    }
  });

  it("限制 JSON 字节数并拒绝损坏的请求", async () => {
    const parse = (body: string) => input(req({ body, headers: { "content-type": "application/json" } }), emailInput, "格式错误");
    await expect(parse("坏".repeat(3000))).rejects.toMatchObject({ status: 413 });
    await expect(parse("{")).rejects.toMatchObject({ status: 400 });
    await expect(input(req(), emailInput, "错误")).rejects.toMatchObject({ status: 415 });
  });
});

describe("同源与返回字段", () => {
  it("外部 APP_ORIGIN 允许反向代理后的原始 multipart，不预先消费请求体", async () => {
    const body = new FormData();
    body.set("test", "保留");
    const handler = route(async r => Response.json({ test: (await r.formData()).get("test") }));
    const res = await handler(req({ body }), {});
    expect(await res.json()).toEqual({ test: "保留" });
    expect(res.headers.get("cache-control")).toContain("no-store");
  });

  it("拒绝缺少源、跨源、伪造的代理头和跨站请求", async () => {
    const handler = route(async () => Response.json({ ok: true }));
    for (const value of ["", "null", "http://example.test", origin + ".example.test"]) {
      const res = await handler(req({ headers: { origin: value, "x-forwarded-host": "example.test" } }), {});
      expect(res.status).toBe(403);
    }
    expect((await handler(req({ headers: {} }), {})).status).toBe(403);
    expect((await handler(req({ method: "GET", headers: { "sec-fetch-site": "cross-site" } }), {})).status).toBe(403);
    expect((await handler(req({ method: "GET", headers: {} }), {})).status).toBe(200);
  });

  it("只向客户端返回明确指定的业务错误", async () => {
    const status = await route(async () => { throw new ApiError(404, "未找到"); })(req(), {});
    expect(status.status).toBe(404);
    expect(await status.json()).toEqual({ error: "未找到" });
    const unexpected = await route(async () => { throw new Error("private"); })(req(), {});
    expect(unexpected.status).toBe(500);
    expect(await unexpected.text()).not.toContain("private");
  });

  it("公开 DTO 与本人 DTO 分离，白名单精确匹配，Cookie 仅回环可关闭 Secure", () => {
    expect(Object.keys(authorFields).sort()).toEqual(["avatar", "bio", "id", "name"]);
    expect(Object.keys(me({} as User)).sort()).toEqual(["avatar", "bio", "email", "id", "name", "restricted", "role"]);
    vi.stubEnv("ADMIN_EMAILS", " OWNER@example.test,admin@example.test");
    expect(roleFor("owner@example.test")).toBe("admin");
    expect(roleFor("notowner@example.test")).toBe("user");
    expect(cookieOptions()).toMatchObject({ httpOnly: true, secure: false, sameSite: "lax", path: "/" });
    vi.stubEnv("APP_ORIGIN", "https://example.test");
    expect(cookieOptions().secure).toBe(true);
    vi.stubEnv("APP_ORIGIN", "http://example.test");
    expect(() => cookieOptions()).toThrow();
  });
});

it("下载快照在迁移和客户端中均有标题与独立可空的分享引用，删除主题时级联清理", () => {
  const fields: Pick<Download, "title" | "shareId"> = { title: "原题", shareId: null };
  expect(fields.shareId).toBeNull();
  const sql = readFileSync(new URL("../prisma/migrations/20261212000000_init/migration.sql", import.meta.url), "utf8");
  const table = sql.match(/CREATE TABLE "Download" \(([\s\S]*?)\);/)?.[1] ?? "";
  expect(table).toContain('"title" TEXT NOT NULL DEFAULT \'\'');
  expect(table).toContain('"shareId" TEXT,');
  expect(sql).not.toContain('FOREIGN KEY ("shareId")');
  expect(sql).toContain('"Download_themeId_fkey" FOREIGN KEY ("themeId") REFERENCES "Theme"("id") ON DELETE CASCADE');
});
