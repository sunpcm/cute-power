import { currentUser } from "@/lib/auth";
import { route } from "@/lib/http";
import { shared } from "@/lib/themes/queries";

export const GET = route(async (_, context) => {
  const { token } = await context.params;
  return Response.json(await shared(token, await currentUser()));
});
