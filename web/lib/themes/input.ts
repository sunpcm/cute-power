import { z } from "zod";
import { ApiError } from "@/lib/http";
import { validateTheme } from "@/renderer/validate";
import { fingerprint, MAX_FILE_BYTES } from "@/lib/storage";

const text = (limit: number) => z.string().trim().max(limit).refine(s => !/[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F\uD800-\uDFFF]/u.test(s));
const line = (limit: number) => text(limit).min(1).refine(s => !/[\r\n\t]/.test(s));
export const metadata = z.strictObject({
  title: line(80),
  description: text(2000),
  tags: z.array(line(32)).max(12).transform(tags => [...new Set(tags)]),
  license: z.enum(["personal", "attribution", "free"]),
  visibility: z.enum(["private", "link", "public"]),
});
export type Metadata = z.output<typeof metadata>;
export const patch = metadata.partial().refine(data => Object.keys(data).length > 0);
const version = z.int().positive().max(2147483647);
export const token = z.string().regex(/^[a-zA-Z0-9_-]{43}$/);
export const action = z.discriminatedUnion("action", [
  z.strictObject({ action: z.literal("favorite"), value: z.boolean() }),
  z.strictObject({ action: z.literal("copy"), version: version.optional(), share: token.optional() }),
  z.strictObject({ action: z.literal("share"), version, days: z.literal([0, 1, 7, 30]) }),
  z.strictObject({ action: z.literal("revoke"), shareId: line(128) }),
  z.strictObject({ action: z.literal("restoreVersion"), version }),
  z.strictObject({ action: z.literal("restoreTrash") }),
  z.strictObject({ action: z.literal("purge") }),
  z.strictObject({ action: z.literal("report"), reason: text(1000).min(1), share: token.optional() }),
]);
const positive = z.string().regex(/^[1-9]\d*$/).transform(Number).pipe(version);
export const listing = z.object({
  q: text(120).default(""),
  sort: z.enum(["featured", "new", "popular"]).default("featured"),
  tag: text(32).default(""),
  owner: text(128).default(""),
  page: positive.pipe(z.number().max(1000000)).default(1),
  limit: positive.pipe(z.number().max(100)).default(12),
});
export const tab = z.enum(["owned", "published", "downloads", "favorites", "trash", "shares", "saved"]).default("owned");
export const fileQuery = z.object({
  version: positive.optional(),
  share: token.optional(),
  download: z.enum(["0", "1"]).optional(),
});

export function parse<T>(schema: z.ZodType<T>, value: unknown, message = "请求参数有误") {
  const result = schema.safeParse(value);
  if (!result.success) throw new ApiError(400, message);
  return result.data;
}

async function bounded(request: Request, limit: number) {
  const tooLarge = () => new ApiError(413, "请求过大，单个主题文件不能超过 32 MiB");
  if (Number(request.headers.get("content-length")) > limit) throw tooLarge();
  const reader = request.body?.getReader();
  if (!reader) throw new ApiError(400, "请求内容为空");
  const chunks: Uint8Array[] = [];
  let total = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    total += value.byteLength;
    if (total > limit) {
      await reader.cancel();
      throw tooLarge();
    }
    chunks.push(value);
  }
  return Buffer.concat(chunks, total);
}

export async function body(request: Request) {
  const bytes = await bounded(request, 64 * 1024);
  try {
    return JSON.parse(bytes.toString("utf8")) as unknown;
  } catch {
    throw new ApiError(400, "请提交有效的 JSON");
  }
}

export async function multipart(request: Request) {
  const type = request.headers.get("content-type") ?? "";
  if (!/^multipart\/form-data\s*;/i.test(type)) throw new ApiError(415, "请使用表单上传主题");
  const bytes = await bounded(request, MAX_FILE_BYTES + 128 * 1024);
  try {
    return await new Response(bytes, { headers: { "Content-Type": type } }).formData();
  } catch {
    throw new ApiError(400, "上传表单不完整");
  }
}

export function fields(form: FormData): Metadata {
  const tags = form.get("tags") ?? "[]";
  let list: unknown;
  try {
    list = JSON.parse(String(tags));
  } catch {
    throw new ApiError(400, "标签格式有误");
  }
  return parse(metadata, {
    title: form.get("title"),
    description: form.get("description") ?? "",
    tags: list,
    license: form.get("license") ?? "personal",
    visibility: form.get("visibility") ?? "private",
  }, "请检查标题（1–80 字）、说明（最多 2000 字）、标签（最多 12 个，每个最多 32 字）、授权与可见性");
}

export function checkFile(bytes: Uint8Array) {
  if (!bytes.length) throw new ApiError(400, "请上传非空主题文件");
  if (bytes.length > MAX_FILE_BYTES) throw new ApiError(413, "主题文件不能超过 32 MiB");
  let format: number;
  try {
    format = validateTheme(bytes).version;
  } catch (error) {
    throw new ApiError(422, error instanceof Error ? error.message.slice(0, 240) : "主题格式无效");
  }
  return { format, sha256: fingerprint(bytes), size: bytes.length };
}

export async function upload(form: FormData) {
  const file = form.get("file");
  if (!file || typeof file === "string" || !/\.cutepower$/i.test(file.name))
    throw new ApiError(400, "请上传 .cutepower 文件");
  const note = parse(text(500), form.get("note") ?? "", "版本说明不能超过 500 字");
  const bytes = new Uint8Array(await file.arrayBuffer());
  return { bytes, info: { ...checkFile(bytes), note } };
}
