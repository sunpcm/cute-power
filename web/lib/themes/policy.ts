import type { Share, Theme, User } from "@prisma/client";
import { ApiError } from "@/lib/http";

export const QUOTA = 500 * 1024 * 1024;
export const VERSION_LIMIT = 20;
export const DAY = 86400000;
export const RETENTION = 30 * DAY;

export type Viewer = Pick<User, "id" | "role"> | null;
type State = Pick<Theme, "id" | "ownerId" | "visibility" | "status" | "current" | "deletedAt" | "sourceId"> &
  { owner: Pick<User, "restricted"> };
type Grant = Pick<Share, "themeId" | "number" | "expiresAt" | "revokedAt">;

export function unavailable(): never {
  throw new ApiError(404, "主题或版本不存在，或已停止分享");
}

function exposed(theme: State) {
  return !theme.deletedAt && !theme.owner.restricted && theme.status !== "hidden" && theme.sourceId === null;
}

export function published(theme: State) {
  return exposed(theme) && theme.status === "approved" && theme.visibility === "public";
}

export function isOwner(theme: State, viewer: Viewer) {
  return viewer?.id === theme.ownerId;
}

export function validShare(theme: State, grant: Grant, requested: number | undefined, now: number) {
  return exposed(theme) && grant.themeId === theme.id && !grant.revokedAt &&
    (!grant.expiresAt || grant.expiresAt.getTime() > now) &&
    (requested === undefined || requested === grant.number);
}

// Supplying a share always selects the narrower grant, even for staff and owners.
// An invalid grant must never fall through to ordinary public access.
export function permittedNumber(theme: State, viewer: Viewer, requested?: number, grant?: Grant | null, now = Date.now()) {
  if (theme.deletedAt) unavailable();
  if (grant !== undefined) {
    if (!grant || !validShare(theme, grant, requested, now)) unavailable();
    return grant.number;
  }
  const number = requested ?? theme.current;
  if (isOwner(theme, viewer)) return number;
  // Review concerns the public submission, never prior drafts or personal copies.
  if (number !== theme.current) unavailable();
  const canReview = viewer?.role === "admin" && theme.visibility === "public" && theme.sourceId === null;
  if (!canReview && !published(theme)) unavailable();
  return number;
}

export function checkSpace(used: number, size: number, versions = 0) {
  if (versions >= VERSION_LIMIT) throw new ApiError(409, "已达到 20 个版本上限，请另存为新作品");
  if (used + size > QUOTA) throw new ApiError(409, "存储空间不足（500 MiB），请先清理回收站");
}

export function checkDistribution(restricted: boolean, visibility: string, sourceId?: string | null) {
  if (visibility === "private") return;
  if (sourceId) throw new ApiError(403, "云端副本仅供个人保存，不能再次分享或发布");
  if (restricted) throw new ApiError(403, "当前账号已被限制发布和分享");
}

export function review(visibility: string) {
  return { status: visibility === "public" ? "pending" : "draft", reason: "", featured: false };
}
