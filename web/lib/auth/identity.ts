import { createHmac, randomBytes, randomInt, timingSafeEqual } from "node:crypto";
import type { User } from "@prisma/client";
import { appOrigin, isLoopback } from "@/lib/http";

export const authorFields = { id: true, name: true, avatar: true, bio: true } as const;

export function me({ id, name, avatar, bio, email, role, restricted }: User) {
  return { id, name, avatar, bio, email, role, restricted };
}

export function roleFor(email: string) {
  const allowed = (process.env.ADMIN_EMAILS ?? "").split(",").map(value => value.trim().toLowerCase());
  return email && allowed.includes(email.toLowerCase()) ? "admin" : "user";
}

export function digest(kind: "email" | "code" | "session", ...parts: string[]): string {
  const key = process.env.AUTH_SECRET;
  if (!key || Buffer.byteLength(key.trim()) < 32) throw new Error("请设置独立的认证密钥");
  return createHmac("sha256", key).update(JSON.stringify([kind, ...parts])).digest("hex");
}

export const newCode = () => randomInt(1_000_000).toString().padStart(6, "0");
export const newToken = () => randomBytes(32).toString("base64url");

export function matchesCode(stored: string, emailHash: string, code: string): boolean {
  const expected = Buffer.from(digest("code", emailHash, code), "hex");
  const actual = Buffer.from(stored, "hex");
  return expected.length === actual.length && timingSafeEqual(expected, actual);
}

export const sessionSeconds = 30 * 24 * 60 * 60;
export const cookieName = "cp_session";

export function cookieOptions(maxAge = sessionSeconds) {
  const origin = appOrigin();
  const loopback = origin ? isLoopback(origin) : process.env.NODE_ENV !== "production";
  const secure = !loopback || process.env.COOKIE_SECURE !== "false";
  if (origin?.protocol === "http:" && secure) throw new Error("请核对 HTTPS 和 Cookie 配置");
  return { httpOnly: true, sameSite: "lax" as const, secure, path: "/", maxAge };
}
