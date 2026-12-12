import { db } from "@/lib/db";
import { ApiError, route } from "@/lib/http";

export const dynamic = "force-dynamic";

export const GET = route(async () => {
  try {
    await db.$queryRaw`SELECT 1`;
    return Response.json({ ok: true });
  } catch {
    throw new ApiError(503, "数据库暂时不可用");
  }
});
