import nodemailer from "nodemailer";
import { ApiError } from "@/lib/http";

export const codeMinutes = 10;

export async function sendCode(email: string, code: string): Promise<void> {
  const host = process.env.SMTP_HOST?.trim();
  const port = Number(process.env.SMTP_PORT);
  const from = process.env.SMTP_FROM?.trim();
  const user = process.env.SMTP_USER;
  const pass = process.env.SMTP_PASS;
  const secure = process.env.SMTP_SECURE ?? "false";
  if (!host || !from || !Number.isInteger(port) || port < 1 || port > 65535 ||
      !["true", "false"].includes(secure) || Boolean(user) !== Boolean(pass)) {
    throw new ApiError(503, "邮件服务尚未配置完成");
  }
  try {
    const transport = nodemailer.createTransport({
      host, port, secure: secure === "true",
      auth: user && pass ? { user, pass } : undefined,
      requireTLS: Boolean(user) && secure === "false",
      connectionTimeout: 5_000, greetingTimeout: 5_000, socketTimeout: 10_000,
      disableFileAccess: true, disableUrlAccess: true,
    });
    const result = await transport.sendMail({
      from, to: email, subject: "Cute Power 主题中心登录验证码",
      text: [
        "你正在登录 Cute Power 主题中心。",
        `验证码：${code}`,
        `${codeMinutes} 分钟内有效，仅可使用一次。请勿向任何人透露。`,
        "如非本人操作，请忽略这封邮件。",
      ].join("\n\n"),
    });
    if (result.accepted.length !== 1 || result.rejected.length) throw new Error();
  } catch {
    throw new ApiError(503, "验证码发送失败，请稍后重试");
  }
}
