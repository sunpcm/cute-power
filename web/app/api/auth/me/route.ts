import { currentUser, requireUser } from "@/lib/auth";
import { me } from "@/lib/auth/identity";
import { input, profileInput } from "@/lib/auth/input";
import { db } from "@/lib/db";
import { route } from "@/lib/http";

export const GET = route(async () => {
  const user = await currentUser();
  return Response.json({ user: user ? me(user) : null });
});

export const PATCH = route(async (req) => {
  const user = await requireUser();
  const data = await input(req, profileInput, "请检查昵称（1 至 32 字）、简介（最多 200 字）和头像");
  const updated = await db.user.update({ where: { id: user.id }, data });
  return Response.json({ user: me({ ...updated, role: user.role }) });
});
