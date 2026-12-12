import { z } from "zod";
import { ApiError } from "@/lib/http";

const email = z.string().trim().max(254).toLowerCase().pipe(z.email());
export const emailInput = z.strictObject({ email });
export const verifyInput = emailInput.extend({ code: z.string().trim().regex(/^[0-9]{6}$/) });
export const profileInput = z.strictObject({
  name: z.string().trim().min(1).max(32).regex(/^[^\p{Cc}\p{Cf}\u2028\u2029]+$/u),
  bio: z.string().trim().max(200).regex(/^[^\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f\u202a-\u202e\u2066-\u2069]*$/u),
  avatar: z.enum(["paw", "star", "moon", "flower", "cat", "sun"]),
}).partial().refine((patch) => Object.keys(patch).length > 0);

const maxBytes = 8192;

export async function input<T>(req: Request, schema: z.ZodType<T>, message: string): Promise<T> {
  if (req.headers.get("content-type")?.split(";")[0].trim().toLowerCase() !== "application/json") {
    throw new ApiError(415, "请提交 JSON 格式的数据");
  }
  if (Number(req.headers.get("content-length")) > maxBytes) {
    throw new ApiError(413, "提交内容过长");
  }
  if (!req.body) throw new ApiError(400, "请填写请求内容");
  const reader = req.body.getReader();
  const decoder = new TextDecoder("utf-8", { fatal: true });
  let bytes = 0;
  let text = "";
  let json: unknown;
  try {
    while (true) {
      const chunk = await reader.read();
      if (chunk.done) break;
      bytes += chunk.value.byteLength;
      if (bytes > maxBytes) {
        void reader.cancel().catch(() => {});
        throw new ApiError(413, "提交内容过长");
      }
      text += decoder.decode(chunk.value, { stream: true });
    }
    json = JSON.parse(text + decoder.decode());
  } catch (error) {
    if (error instanceof ApiError) throw error;
    throw new ApiError(400, "请求内容格式错误");
  } finally {
    reader.releaseLock();
  }
  const result = schema.safeParse(json);
  if (!result.success) throw new ApiError(400, message);
  return result.data;
}
