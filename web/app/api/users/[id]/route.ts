import { authorFields } from "@/lib/auth/identity";
import { db } from "@/lib/db";
import { ApiError, route } from "@/lib/http";

export const GET = route(async (_req, ctx) => {
  const { id } = await ctx.params;
  if (typeof id !== "string" || !id || id.length > 128) throw new ApiError(404, "未找到该用户");
  const user = await db.user.findUnique({ where: { id }, select: authorFields });
  if (!user) throw new ApiError(404, "未找到该用户");
  return Response.json({ user });
});
