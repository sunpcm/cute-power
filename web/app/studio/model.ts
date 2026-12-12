import type { Theme, Version } from "@/components/catalog";

export const tabs = {
  owned: "我的作品", published: "已发布", saved: "云端副本", shares: "分享链接",
  favorites: "我的收藏", downloads: "下载记录", trash: "回收站", profile: "个人资料",
} as const;
export type Tab = keyof typeof tabs;
export const visibility = { private: "仅自己", link: "链接可见", public: "公开到市场" };
export const statuses: Record<string, string> = {
  draft: "草稿", pending: "待审核", approved: "已上架", rejected: "已驳回", hidden: "已锁定",
};
export type Work = Theme & {
  reason?: string; deletedAt?: string | null; sourceId?: string | null;
  downloadVersion?: number; downloadedAt?: string; downloadShare?: string;
};
export type Share = {
  id: string; themeId: string; token: string; number: number; createdAt: string;
  expiresAt: string | null; revokedAt: string | null;
};
export type Receipt = { title: string; number: number; createdAt: string };
export type Library = { items: Work[]; unavailable?: Receipt[]; usedBytes: number; quotaBytes: number; shares?: Share[] };
export type WorkDetail = { theme: Work; versions: Version[]; shares?: Share[] };
export type Checked = { file: File; bytes: Uint8Array; format: number };
export type Metadata = Pick<Work, "title" | "description" | "tags" | "license" | "visibility">;
export function readFields(form: FormData): Metadata {
  const title = String(form.get("title") ?? "").trim();
  const tags = [...new Set(String(form.get("tags") || "").split(/[,，、\n]/).map(s => s.trim()).filter(Boolean))];
  if (!title || title.length > 80) throw new Error("请输入 1 到 80 字的作品标题。");
  if (tags.length > 12 || tags.some(t => t.length > 32)) throw new Error("最多 12 个标签，每个不超过 32 字。");
  return {
    title, description: String(form.get("description") ?? "").trim(), tags,
    license: form.get("license") as Work["license"], visibility: form.get("visibility") as Work["visibility"],
  };
}
export function preflight(file: Pick<File, "name" | "size">, available: number) {
  if (!/\.cutepower$/i.test(file.name)) throw new Error("只支持 .cutepower 文件。");
  if (!file.size) throw new Error("文件为空，请重新导出。");
  if (file.size > 32 * 1024 * 1024) throw new Error("单个文件不能超过 32 MiB。");
  if (file.size > available) throw new Error("剩余空间不足，请先清理回收站或减小文件。");
}
export function shareState(share: Share, now: number) {
  if (share.revokedAt) return "已撤销";
  if (share.expiresAt && !(Date.parse(share.expiresAt) > now)) return "已到期";
  return "有效";
}
export function date(value: string) {
  return new Date(value).toLocaleString("zh-CN", { dateStyle: "medium", timeStyle: "short", hour12: false });
}
export const themePath = (id: string) => "/api/themes/" + encodeURIComponent(id);

export function downloadHistory(library: Pick<Library, "items" | "unavailable">) {
  const live = library.items.map(work => ({
    work, title: work.title, number: work.downloadVersion!, createdAt: work.downloadedAt!,
  }));
  const expired = (library.unavailable ?? []).map(({ title, number, createdAt }) =>
    ({ work: null, title, number, createdAt }));
  return [...live, ...expired].sort((a, b) => Date.parse(b.createdAt) - Date.parse(a.createdAt));
}
