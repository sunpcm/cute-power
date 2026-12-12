import { currentUser } from "@/lib/auth";
import { route } from "@/lib/http";
import { fileResponse } from "@/lib/themes/files";

export const GET = route(async (request, context) => {
  const { id } = await context.params;
  return fileResponse(id, request, await currentUser());
});
