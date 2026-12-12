import { requireUser } from "@/lib/auth";
import { route } from "@/lib/http";
import { library } from "@/lib/themes/queries";

export const GET = route(async request =>
  Response.json(await library(request.nextUrl.searchParams, await requireUser())));
