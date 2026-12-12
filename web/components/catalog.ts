export interface Author {
  id: string;
  name: string;
  avatar: string;
  bio: string;
}
export interface Me extends Author {
  email: string;
  role: "user" | "admin";
  restricted: boolean;
}
export interface Theme {
  id: string;
  title: string;
  description: string;
  tags: string[];
  license: "personal" | "attribution" | "free";
  visibility: "public" | "link" | "private";
  status: string;
  official: boolean;
  featured: boolean;
  current: number;
  downloads: number;
  favorites: number;
  favorited: boolean;
  owner: Author;
  updatedAt: string;
  size: number;
  format: number;
}
export interface Version {
  number: number;
  size: number;
  format: number;
  sha256: string;
  note: string;
  createdAt: string;
}
export type Detail = { theme: Theme; versions: Version[]; number?: number };
export type Listing = { items: Theme[]; total: number; tags: string[] };
export type Query = Record<string, string | string[] | undefined>;

export const licenses = {
  personal: "仅限个人使用",
  attribution: "使用需署名",
  free: "自由使用",
};

export function compatibility(format: number) {
  if (format === 4) return "需要 0.5.0 构建 11 或更新版本（PNG 序列），公开版 0.4.0 无法导入";
  if (format === 3) return "需要 0.4.0 构建 10 或更新版本（关键帧）";
  return "建议使用 0.4.0 构建 10 或更新版本";
}

export function sizeLabel(bytes: number) {
  return bytes >= 1048576 ? (bytes / 1048576).toFixed(1) + " MiB" :
    Math.max(1, Math.ceil(bytes / 1024)) + " KiB";
}

export function fileUrl(id: string, version: number, share?: string, download = false) {
  const query = new URLSearchParams({ version: String(version) });
  if (share) query.set("share", share);
  if (download) query.set("download", "1");
  return "/api/themes/" + encodeURIComponent(id) + "/file?" + query;
}

export function selectedVersion(data: Detail, requested?: string) {
  const number = data.number ?? (requested === undefined ? data.theme.current :
    /^[1-9]\d*$/.test(requested) ? Number(requested) : NaN);
  return data.versions.find(item => item.number === number);
}

export function safeNext(raw?: string) {
  if (!raw?.startsWith("/") || /[\\\u0000-\u001f\u007f]/.test(raw) || raw.startsWith("//")) return "/studio";
  const dest = new URL(raw, "https://local.invalid");
  if (!/^\/(?:$|(?:explore|help|privacy|studio|admin|themes|s|users)(?:\/[a-zA-Z0-9_-]+)*\/?$)/.test(dest.pathname)) return "/studio";
  return dest.pathname + dest.search + dest.hash;
}

export function first(value: Query[string]) {
  return Array.isArray(value) ? value[0] : value;
}

export function filters(query: Query) {
  const sort = first(query.sort);
  const page = first(query.page) || "";
  return {
    q: first(query.q)?.trim() || "",
    sort: sort === "popular" || sort === "new" ? sort : "featured",
    tag: first(query.tag) || "",
    page: /^[1-9]\d{0,5}$/.test(page) ? Number(page) : 1,
  };
}

// The catalog supplies names without usage counts. Prefer the product's
// common categories only when they actually occur in the response.
const commonTags = ["猫爪", "星星", "连击", "内置", "关键帧", "序列帧"];

export function marketTags(tags: string[], selected: string, narrow: boolean) {
  const available = new Set(tags);
  available.delete("");
  const ordered = [...new Set([
    ...(selected ? [selected] : []),
    ...commonTags.filter(tag => available.has(tag)),
    ...available,
  ])];
  const limit = narrow ? 6 : 12;
  return { visible: ordered.slice(0, limit), more: ordered.slice(limit) };
}

export function listingUrl(path: string, params: Record<string, string | number>) {
  const query = new URLSearchParams();
  for (const [key, value] of Object.entries(params)) {
    if (value && !(key === "page" && value === 1)) query.set(key, String(value));
  }
  return path + (query.size ? "?" + query : "");
}
