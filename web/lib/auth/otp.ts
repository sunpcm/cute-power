import { Prisma, type Verification } from "@prisma/client";
import { db } from "@/lib/db";
import { ApiError } from "@/lib/http";
import { codeMinutes, sendCode } from "@/lib/mailer";
import { digest, matchesCode, newCode, newToken, roleFor, sessionSeconds } from "./identity";

const minute = 60_000;
const hour = 60 * minute;
const maxAttempts = 5;
const maxSends = 5;

// 单实例总量上限，邮箱粒度的上限由数据库跨实例保证。
export function limiter(max: number) {
  let from = 0;
  let count = 0;
  return (now: number) => {
    if (now - from >= minute) {
      from = now;
      count = 0;
    }
    if (++count > max) throw new ApiError(429, "请求过于频繁，请稍后重试");
  };
}

const limitSend = limiter(60);
const limitVerify = limiter(300);

export function nextWindow(row: Verification | undefined, now: Date) {
  if (row && now.getTime() - row.sentAt.getTime() < minute) {
    throw new ApiError(429, "请在上次发送一分钟后重试");
  }
  if (!row || now.getTime() - row.windowFrom.getTime() >= hour) {
    return { windowFrom: now, sends: 1 };
  }
  if (row.sends >= maxSends) throw new ApiError(429, "发送次数已达上限，请稍后重试");
  return { windowFrom: row.windowFrom, sends: row.sends + 1 };
}

async function locked(tx: Prisma.TransactionClient, emailHash: string) {
  const [row] = await tx.$queryRaw<Verification[]>`
    SELECT * FROM "Verification" WHERE "emailHash" = ${emailHash} FOR UPDATE
  `;
  return row as Verification | undefined;
}

export async function issueCode(email: string) {
  limitSend(Date.now());
  const emailHash = digest("email", email);
  await db.verification.deleteMany({
    where: { windowFrom: { lt: new Date(Date.now() - 2 * hour) } },
  });
  const code = newCode();
  const pending = "pending:" + newToken();
  try {
    await db.$transaction(async (tx) => {
      const row = await locked(tx, emailHash);
      const now = new Date();
      const data = {
        ...nextWindow(row, now),
        emailHash, codeHash: pending, attempts: 0, sentAt: now,
        expiresAt: new Date(now.getTime() + codeMinutes * minute),
      };
      if (row) await tx.verification.update({ where: { id: row.id }, data });
      else await tx.verification.create({ data });
    });
  } catch (error) {
    // 首次并发申请时，还没有行可锁，唯一约束仅允许一笔预留成功。
    if (error instanceof Prisma.PrismaClientKnownRequestError && error.code === "P2002") {
      throw new ApiError(429, "请在上次发送一分钟后重试");
    }
    throw error;
  }

  // 外部 I/O 在事务之外。SMTP 确认前或失败后，预留值均无法登录。
  await sendCode(email, code);
  const activated = await db.verification.updateMany({
    where: { emailHash, codeHash: pending, expiresAt: { gt: new Date() } },
    data: { codeHash: digest("code", emailHash, code) },
  });
  if (!activated.count) throw new ApiError(409, "本次验证码已失效，请重新申请");
}

export async function verifyCode(email: string, code: string, previous?: string) {
  limitVerify(Date.now());
  const emailHash = digest("email", email);
  const token = newToken();
  const user = await db.$transaction(async (tx) => {
    const row = await locked(tx, emailHash);
    const now = new Date();
    if (!row || row.expiresAt <= now || row.attempts >= maxAttempts || !row.codeHash ||
        row.codeHash.startsWith("pending:")) return null;
    if (!matchesCode(row.codeHash, emailHash, code)) {
      // 先提交失败次数，事务外再返回错误。
      await tx.verification.update({
        where: { id: row.id }, data: { attempts: { increment: 1 } },
      });
      return null;
    }
    await tx.verification.update({
      where: { id: row.id }, data: { codeHash: "", expiresAt: now },
    });
    const role = roleFor(email);
    const account = await tx.user.upsert({
      where: { email }, update: { role },
      create: { email, role, name: "新朋友" },
    });
    await tx.session.deleteMany({
      where: { OR: [
        { expiresAt: { lte: now } },
        ...(previous ? [{ tokenHash: digest("session", previous) }] : []),
        ...(role === "admin" ? [{ userId: account.id }] : []),
      ] },
    });
    await tx.session.create({ data: {
      userId: account.id, tokenHash: digest("session", token),
      expiresAt: new Date(now.getTime() + sessionSeconds * 1000),
    } });
    return account;
  });
  if (!user) throw new ApiError(400, "验证码无效或已过期，请检查后重试");
  return { user, token };
}
