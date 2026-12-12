import type { User } from "@prisma/client";
import { cookies } from "next/headers";
import { cookieName, digest, roleFor } from "@/lib/auth/identity";
import { db } from "@/lib/db";
import { ApiError } from "@/lib/http";

export async function currentUser(): Promise<User | null> {
  const token = (await cookies()).get(cookieName)?.value;
  if (!token || !/^[a-zA-Z0-9_-]{43}$/.test(token)) return null;
  const session = await db.session.findUnique({
    where: { tokenHash: digest("session", token) },
    include: { user: true },
  });
  if (!session || session.expiresAt.getTime() <= Date.now()) return null;
  const user = session.user;
  // 通过验证才授予管理员权限。白名单移除后已有会话也立即失权。
  return user.role === "admin" && roleFor(user.email) !== "admin" ? { ...user, role: "user" } : user;
}

export async function requireUser(): Promise<User> {
  const user = await currentUser();
  if (!user) throw new ApiError(401, "请先登录");
  return user;
}

export async function requireAdmin(): Promise<User> {
  const user = await requireUser();
  if (user.role !== "admin" || user.restricted) throw new ApiError(403, "需要管理员权限");
  return user;
}
