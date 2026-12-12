import { requireAdmin } from "@/lib/auth";
import { input } from "@/lib/auth/input";
import { z } from "zod";
import { ApiError, route } from "@/lib/http";
import { adminPage, moderate } from "@/lib/admin";

export const GET = route(async (req) => {
  const actor = await requireAdmin();
  if (actor.restricted) throw new ApiError(403, "当前账号没有管理权限。");
  return Response.json(await adminPage(req.nextUrl.searchParams), { headers: { "Cache-Control": "private, no-store" } });
});

export const POST = route(async (req) => {
  const actor = await requireAdmin();
  const body = await input(req, z.unknown(), "无法读取管理操作。");
  await moderate(actor.id, body);
  return Response.json({ ok: true });
});
