import { emailInput, input } from "@/lib/auth/input";
import { issueCode } from "@/lib/auth/otp";
import { route } from "@/lib/http";

export const POST = route(async (req) => {
  const { email } = await input(req, emailInput, "请填写有效的邮箱地址");
  await issueCode(email);
  return Response.json({ ok: true });
});
