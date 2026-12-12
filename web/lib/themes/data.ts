import type { Prisma } from "@prisma/client";
import { db } from "@/lib/db";
import { ApiError } from "@/lib/http";
import { isOwner, permittedNumber, unavailable, type Viewer } from "./policy";

export type Tx = Prisma.TransactionClient;
export const publicWhere = {
  deletedAt: null, sourceId: null, visibility: "public", status: "approved", owner: { restricted: false },
} satisfies Prisma.ThemeWhereInput;

export function include(viewer: Viewer) {
  return {
    owner: { select: { id: true, name: true, bio: true, avatar: true, restricted: true } },
    versions: {
      select: { number: true, size: true, format: true, sha256: true, note: true, createdAt: true },
      orderBy: { number: "desc" },
    },
    _count: { select: { favorites: true } },
    favorites: { where: { userId: viewer?.id ?? "" }, select: { id: true }, take: 1 },
  } as const;
}

export type Row = Prisma.ThemeGetPayload<{ include: ReturnType<typeof include> }>;
export function versionAt(theme: Row, number: number) {
  return theme.versions.find(item => item.number === number) ?? unavailable();
}

export function dto(row: Row, viewer: Viewer, shared?: number) {
  const { id, title, description, tags, license, visibility, status, official, featured,
    downloads, owner, createdAt, updatedAt, reason, deletedAt, sourceId } = row;
  const current = shared ?? row.current;
  const { size, format } = versionAt(row, current);
  return {
    id, title, description, tags, license, visibility, status, official, featured, current,
    downloads, favorites: row._count.favorites, favorited: row.favorites.length !== 0,
    owner: { id: owner.id, name: owner.name, avatar: owner.avatar, bio: owner.bio },
    createdAt, updatedAt, size, format,
    ...(shared === undefined && isOwner(row, viewer) ? { reason, deletedAt, sourceId } : {}),
  };
}

export function snapshot<T>(fn: (tx: Tx) => Promise<T>) {
  return db.$transaction(fn, { isolationLevel: "RepeatableRead" });
}

export function write<T>(fn: (tx: Tx) => Promise<T>) {
  return db.$transaction(fn, { isolationLevel: "ReadCommitted", maxWait: 5000, timeout: 30000 });
}

export async function lockUser(tx: Tx, id: string) {
  const [owner] = await tx.$queryRaw<{ restricted: boolean }[]>`SELECT restricted FROM "User" WHERE id = ${id} FOR NO KEY UPDATE`;
  if (!owner) throw new ApiError(401, "请重新登录");
  return owner;
}

export async function lockTheme(tx: Tx, id: string) {
  await tx.$queryRaw`SELECT id FROM "Theme" WHERE id = ${id} FOR NO KEY UPDATE`;
}

export async function usedBytes(tx: Tx, ownerId: string) {
  const result = await tx.version.aggregate({ where: { theme: { ownerId } }, _sum: { size: true } });
  return result._sum.size ?? 0;
}

export async function find(tx: Tx, id: string, viewer: Viewer) {
  const row = await tx.theme.findUnique({ where: { id }, include: include(viewer) });
  return row ?? unavailable();
}

export async function resolveFile(tx: Tx, id: string, viewer: Viewer, version?: number, share?: string) {
  const row = await find(tx, id, viewer);
  const grant = share === undefined ? undefined : await tx.share.findUnique({ where: { token: share } });
  const number = permittedNumber(row, viewer, version, grant);
  return { row, version: versionAt(row, number), shareId: grant?.id ?? null };
}
