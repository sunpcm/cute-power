import { requireUser } from "@/lib/auth";
import { route } from "@/lib/http";
import { multipart, upload } from "@/lib/themes/input";
import { addVersion } from "@/lib/themes/mutations";

export const POST = route(async (request, context) => {
  const { id } = await context.params;
  const user = await requireUser();
  const file = await upload(await multipart(request));
  return Response.json(await addVersion(id, user, file), { status: 201 });
});
