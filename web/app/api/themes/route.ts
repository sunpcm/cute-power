import { currentUser, requireUser } from "@/lib/auth";
import { route } from "@/lib/http";
import { fields, multipart, upload } from "@/lib/themes/input";
import { createTheme } from "@/lib/themes/mutations";
import { market } from "@/lib/themes/queries";

export const GET = route(async request =>
  Response.json(await market(request.nextUrl.searchParams, await currentUser())));

export const POST = route(async request => {
  const user = await requireUser();
  const form = await multipart(request);
  return Response.json(await createTheme(user, fields(form), await upload(form)), { status: 201 });
});
