import type { Prisma, User } from "@prisma/client";
import { dto, find, include, publicWhere, snapshot, usedBytes, versionAt } from "./data";
import { history } from "./history";
import { listing, parse, tab, token } from "./input";
import { isOwner, permittedNumber, QUOTA, unavailable, type Viewer } from "./policy";

const recent = [{ createdAt: "desc" }, { id: "asc" }] satisfies Prisma.ThemeOrderByWithRelationInput[];

export function market(params: URLSearchParams, viewer: Viewer) {
  const { q, sort, tag, owner, page, limit } = parse(listing, Object.fromEntries(params));
  const contains = { contains: q.replace(/[\\%_]/g, "\\$&"), mode: "insensitive" as const };
  const where: Prisma.ThemeWhereInput = {
    ...publicWhere,
    ...(q && { OR: [{ title: contains }, { description: contains }, { tags: { has: q } }, { owner: { name: contains } }] }),
    ...(owner && { ownerId: owner }),
    ...(tag && { tags: { has: tag } }),
  };
  const orderBy: Prisma.ThemeOrderByWithRelationInput[] =
    sort === "new" ? recent : sort === "popular"
      ? [{ downloads: "desc" }, { favorites: { _count: "desc" } }, ...recent]
      : [{ featured: "desc" }, ...recent];
  return snapshot(async tx => {
    const total = await tx.theme.count({ where });
    const rows = await tx.theme.findMany({
      where, orderBy, skip: (page - 1) * limit, take: limit, include: include(viewer),
    });
    const tags = await tx.$queryRaw<{ name: string }[]>`
      SELECT name FROM "Tag"
      UNION
      SELECT unnest(t.tags) AS name FROM "Theme" t JOIN "User" u ON u.id = t."ownerId"
      WHERE t.visibility = 'public' AND t.status = 'approved' AND t."deletedAt" IS NULL
        AND t."sourceId" IS NULL AND NOT u.restricted
      ORDER BY name`;
    return { items: rows.map(row => dto(row, viewer)), total, tags: tags.map(t => t.name) };
  });
}

export function detail(id: string, viewer: Viewer) {
  return snapshot(async tx => {
    const row = await find(tx, id, viewer);
    const number = permittedNumber(row, viewer);
    const theme = dto(row, viewer);
    if (!isOwner(row, viewer)) return { theme, versions: [versionAt(row, number)] };
    const shares = await tx.share.findMany({ where: { themeId: id }, orderBy: recent });
    return { theme, versions: row.versions, shares };
  });
}

export function shared(raw: string, viewer: Viewer) {
  if (!token.safeParse(raw).success) unavailable();
  return snapshot(async tx => {
    const grant = await tx.share.findUnique({ where: { token: raw } });
    if (!grant) unavailable();
    const row = await find(tx, grant.themeId, viewer);
    const number = permittedNumber(row, viewer, undefined, grant);
    return { theme: dto(row, viewer, number), versions: [versionAt(row, number)], number };
  });
}

export function library(params: URLSearchParams, viewer: User) {
  const mode = parse(tab, params.get("tab") ?? undefined);
  const ownerId = viewer.id;
  return snapshot(async tx => {
    const usage = { usedBytes: await usedBytes(tx, ownerId), quotaBytes: QUOTA };
    if (mode === "downloads") {
      return { ...usage, ...await history(tx, viewer) };
    }
    const active = { ownerId, deletedAt: null };
    const filters = {
      owned: active,
      published: { ...publicWhere, ownerId },
      favorites: { ...publicWhere, favorites: { some: { userId: ownerId } } },
      trash: { ownerId, deletedAt: { not: null } },
      shares: { ...active, shares: { some: {} } },
      saved: { ...active, sourceId: { not: null } },
    } satisfies Record<typeof mode, Prisma.ThemeWhereInput>;
    const rows = await tx.theme.findMany({
      where: filters[mode], include: include(viewer), orderBy: [{ updatedAt: "desc" }, { id: "asc" }],
    });
    const shares = mode === "shares"
      ? await tx.share.findMany({ where: { theme: active }, orderBy: recent }) : undefined;
    return { ...usage, items: rows.map(row => dto(row, viewer)), shares };
  });
}
