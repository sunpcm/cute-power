import { requireUser } from "@/lib/auth";
import { route } from "@/lib/http";
import { action, body, parse } from "@/lib/themes/input";
import { act } from "@/lib/themes/mutations";

export const POST = route(async (request, context) => {
  const { id } = await context.params;
  const user = await requireUser();
  return Response.json(await act(id, user, parse(action, await body(request))));
});
