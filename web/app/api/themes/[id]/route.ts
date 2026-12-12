import { currentUser, requireUser } from "@/lib/auth";
import { route } from "@/lib/http";
import { body, parse, patch } from "@/lib/themes/input";
import { editTheme, trash } from "@/lib/themes/mutations";
import { detail } from "@/lib/themes/queries";

export const GET = route(async (_, context) => {
  const { id } = await context.params;
  return Response.json(await detail(id, await currentUser()));
});

export const PATCH = route(async (request, context) => {
  const { id } = await context.params;
  const user = await requireUser();
  const fields = parse(patch, await body(request), "请检查作品信息和授权范围");
  return Response.json(await editTheme(id, user, fields));
});

export const DELETE = route(async (_, context) => {
  const { id } = await context.params;
  return Response.json(await trash(id, await requireUser()));
});
