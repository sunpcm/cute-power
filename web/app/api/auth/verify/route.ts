import { cookies } from "next/headers";
import { cookieName, cookieOptions, me } from "@/lib/auth/identity";
import { input, verifyInput } from "@/lib/auth/input";
import { verifyCode } from "@/lib/auth/otp";
import { route } from "@/lib/http";

export const POST = route(async (req) => {
  const { email, code } = await input(req, verifyInput, "请填写有效的邮箱和六位数字验证码");
  const jar = await cookies();
  const options = cookieOptions();
  const { user, token } = await verifyCode(email, code, jar.get(cookieName)?.value);
  jar.set(cookieName, token, options);
  return Response.json({ user: me(user) });
});
