import { cookies } from "next/headers";
import { cookieName, cookieOptions, digest } from "@/lib/auth/identity";
import { db } from "@/lib/db";
import { route } from "@/lib/http";

export const POST = route(async () => {
  const jar = await cookies();
  const token = jar.get(cookieName)?.value;
  if (token) await db.session.deleteMany({ where: { tokenHash: digest("session", token) } });
  jar.set(cookieName, "", cookieOptions(0));
  return Response.json({ ok: true });
});
