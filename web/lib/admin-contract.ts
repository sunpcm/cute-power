export const adminTabs = {
  pending: "待审核", themes: "作品管理", reports: "举报处理",
  users: "用户管理", tags: "分类标签", audits: "操作记录",
} as const;
export type AdminTab = keyof typeof adminTabs;
export const actions = {
  approve: "通过审核", reject: "驳回", hide: "下架并锁定", unhide: "解除锁定",
  feature: "设为精选", unfeature: "取消精选", restrict: "限制发布",
  unrestrict: "解除限制", addTag: "添加标签", removeTag: "移除标签", resolve: "处理举报",
} as const;
export type Action = keyof typeof actions;
export const themeActions = ["approve", "reject", "hide", "unhide", "feature", "unfeature"] as const;
export type ThemeAction = typeof themeActions[number];
export const needsReason = (action: Action) =>
  ["reject", "hide", "unhide", "resolve", "restrict", "unrestrict"].includes(action);

type Person = { id: string; name: string };
export type AdminUser = Person & { role: string; restricted: boolean; revision: string };
export const privateLabel = "非公开作品";
type ModerationTarget = { id: string; current: number; revision: string; status: string };
export type PublicReview = ModerationTarget & {
  owner: Person & { restricted: boolean };
  title: string; description: string; tags: string[]; visibility: "public";
  featured: boolean; official: boolean; license: string; reason: string; updatedAt: string;
  version: { sha256: string; note: string; size: number; format: number } | null;
};
export type AdminTheme = PublicReview | (ModerationTarget & {
  title: typeof privateLabel; visibility: "nonpublic";
});
export type AdminReport = {
  id: string; user: Person; reason: string; createdAt: string;
  theme: { id: string; title: string; deletedAt: string | null };
};
export type AdminAudit = {
  id: string; action: string; actor: Person; target: string; detail: string; createdAt: string;
};
export type AdminTag = { id: string; name: string };
export type AdminPage = {
  stats: { pending: number; published: number; reports: number; users: number; themes: number; downloads: number; usedBytes: number };
  total: number; page: number; limit: number;
} & (
  | { tab: "pending" | "themes"; items: AdminTheme[] }
  | { tab: "users"; items: AdminUser[] }
  | { tab: "reports"; items: AdminReport[] }
  | { tab: "tags"; items: AdminTag[] }
  | { tab: "audits"; items: AdminAudit[] }
);

type State = Pick<ModerationTarget, "status"> & {
  visibility: string; owner?: { restricted: boolean }; featured?: boolean; version?: PublicReview["version"];
};
export function allowedThemeActions(theme: State): ThemeAction[] {
  if (theme.status === "hidden") return ["unhide"];
  const allowed: ThemeAction[] = [];
  if (theme.visibility === "public") {
    if (theme.status === "pending") {
      if (theme.version && theme.owner?.restricted === false) allowed.push("approve");
      allowed.push("reject");
    }
    if (theme.status === "approved") {
      if (theme.featured) allowed.push("unfeature");
      else if (theme.version && theme.owner?.restricted === false) allowed.push("feature");
    }
  }
  allowed.push("hide");
  return allowed;
}
