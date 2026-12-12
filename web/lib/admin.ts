import { createHash } from "node:crypto";
import type { Prisma } from "@prisma/client";
import { z } from "zod";
import { db } from "@/lib/db";
import { ApiError } from "@/lib/http";
import { adminTabs, type AdminTab, allowedThemeActions, needsReason, privateLabel, themeActions } from "./admin-contract";

const person = { id: true, name: true } as const;
const userSelect = { ...person, role: true, restricted: true, updatedAt: true } as const;
const themeSelect = {
  id: true, title: true, description: true, tags: true, license: true, status: true,
  visibility: true, official: true, featured: true, reason: true, current: true, updatedAt: true,
  owner: { select: { ...person, restricted: true } },
  versions: { select: { number: true, sha256: true, note: true, size: true, format: true } },
} as const;
type SelectedTheme = Prisma.ThemeGetPayload<{ select: typeof themeSelect }>;
const visibleToDesk: Prisma.ThemeWhereInput = {
  deletedAt: null, sourceId: null,
  OR: [{ visibility: "public" }, { status: "hidden" }, { reports: { some: { status: "open" } } }],
};
const pending = { deletedAt: null, sourceId: null, status: "pending", visibility: "public" };
const published = { deletedAt: null, sourceId: null, status: "approved", visibility: "public", owner: { restricted: false } };

function stamp<T extends object>(obj: T) {
  return { ...obj, revision: createHash("sha256").update(JSON.stringify(obj)).digest("hex") };
}
export function reviewSnapshot({ versions, ...theme }: SelectedTheme) {
  const version = versions.find((v) => v.number === theme.current) ?? null;
  return stamp({ ...theme, version });
}

// The complete snapshot stays server-side for conditional writes. Only a
// public original can cross the moderation boundary with its content.
function deskTheme(row: SelectedTheme) {
  const theme = reviewSnapshot(row);
  if (theme.visibility === "public") return { ...theme, visibility: "public" as const };
  const { id, status, current, revision } = theme;
  return { id, title: privateLabel, status, current, revision, visibility: "nonpublic" } as const;
}

function auditDetail(action: string, detail: string) {
  // The old format included an unrestricted title between the version and digest.
  if (themeActions.some(key => key === action) && /^v\d+ · /.test(detail)) {
    return "旧版作品记录，已隐藏详情";
  }
  return detail;
}

const filters = z.strictObject({
  tab: z.enum(Object.keys(adminTabs) as AdminTab[]).default("pending"),
  page: z.coerce.number().int().min(1).max(1000000).default(1),
  q: z.string().trim().max(80).default(""),
});
export async function adminPage(params: URLSearchParams) {
  const parsed = filters.safeParse(Object.fromEntries(params));
  if (!parsed.success) throw new ApiError(400, "请检查栏目、页码或搜索词。");
  const { q, page, tab } = parsed.data;
  const limit = 12;
  const paging = { skip: limit * (page - 1), take: limit };
  const contains = { contains: q.replace(/[\\%_]/g, "\\$&"), mode: "insensitive" as const };
  const [waiting, online, reports, users, totals, storage] = await Promise.all([
    db.theme.count({ where: pending }), db.theme.count({ where: published }),
    db.report.count({ where: { status: "open" } }), db.user.count(),
    db.theme.aggregate({ _count: true, _sum: { downloads: true } }),
    db.version.aggregate({ _sum: { size: true } }),
  ]);
  const result = {
    stats: { pending: waiting, published: online, reports, users, themes: totals._count, usedBytes: storage._sum.size ?? 0, downloads: totals._sum.downloads ?? 0 },
    tab, page, limit,
  };
  switch (tab) {
    case "pending":
    case "themes": {
      const where: Prisma.ThemeWhereInput = {
        AND: [tab === "pending" ? pending : visibleToDesk,
          q ? { OR: [{ id: q }, {
            visibility: "public", OR: [{ title: contains }, { owner: { name: contains } }, { tags: { has: q } }],
          }] } : {}],
      };
      const [total, rows] = await Promise.all([
        db.theme.count({ where }),
        db.theme.findMany({ ...paging, where, select: themeSelect,
          orderBy: [{ updatedAt: tab === "pending" ? "asc" : "desc" }, { id: "asc" }] }),
      ]);
      return { ...result, total, items: rows.map(deskTheme) };
    }
    case "users": {
      const where = q ? { OR: [{ id: q }, { name: contains }] } : {};
      const [total, rows] = await Promise.all([
        db.user.count({ where }),
        db.user.findMany({ ...paging, where, select: userSelect, orderBy: [{ createdAt: "desc" }, { id: "asc" }] }),
      ]);
      return { ...result, total, items: rows.map(stamp) };
    }
    case "reports": {
      const where = { status: "open", ...(q && { OR: [{ id: q }, { themeId: q }, { theme: { title: contains, visibility: "public", sourceId: null, deletedAt: null } }, { reason: contains }] }) };
      const [total, items] = await Promise.all([
        db.report.count({ where }),
        db.report.findMany({ ...paging, where, select: {
          id: true, createdAt: true, reason: true, user: { select: person },
          theme: { select: { id: true, title: true, deletedAt: true, visibility: true, sourceId: true } },
        }, orderBy: [{ createdAt: "asc" }, { id: "asc" }] }),
      ]);
      return { ...result, total, items: items.map(({ theme, ...report }) => ({
        ...report, theme: {
          id: theme.id, deletedAt: theme.deletedAt,
          title: theme.visibility === "public" && !theme.sourceId && !theme.deletedAt ? theme.title : privateLabel,
        },
      })) };
    }
    case "tags": {
      const where = q ? { OR: [{ id: q }, { name: contains }] } : {};
      const [total, items] = await Promise.all([
        db.tag.count({ where }),
        db.tag.findMany({ ...paging, where, select: { id: true, name: true }, orderBy: { name: "asc" } }),
      ]);
      return { ...result, total, items };
    }
    case "audits": {
      const where = q ? { OR: [{ id: q }, { actorId: q }, { actor: { name: contains } }, { target: contains }, { action: contains }] } : {};
      const [total, items] = await Promise.all([
        db.audit.count({ where }),
        db.audit.findMany({ ...paging, where, select: {
          id: true, action: true, actor: { select: person }, target: true, detail: true, createdAt: true,
        }, orderBy: [{ createdAt: "desc" }, { id: "asc" }] }),
      ]);
      return { ...result, total, items: items.map(log => ({
        ...log, detail: auditDetail(log.action, log.detail),
      })) };
    }
  }
}

const id = z.string().trim().min(1).max(128);
const revision = z.string().regex(/^[a-f0-9]{64}$/);
const reason = z.string().trim().min(1).max(300);
const command = z.discriminatedUnion("action", [
  z.strictObject({ action: z.enum(themeActions), id, revision, version: z.number().int().positive(), reason: reason.optional() }),
  z.strictObject({ action: z.enum(["restrict", "unrestrict"]), id, revision, reason }),
  z.strictObject({ action: z.literal("resolve"), id, reason }),
  z.strictObject({ action: z.literal("removeTag"), id }),
  z.strictObject({ action: z.literal("addTag"), name: z.string().trim().normalize().min(1).max(16).regex(/^[\p{L}\p{N}_-]+$/u) }),
]);
type Command = z.infer<typeof command>;
export function readCommand(input: unknown): Command {
  const parsed = command.safeParse(input);
  if (!parsed.success) throw new ApiError(400, "参数不完整或格式错误，请检查版本、标签和理由。");
  if (needsReason(parsed.data.action) && !("reason" in parsed.data && parsed.data.reason)) {
    throw new ApiError(400, "请填写操作理由。");
  }
  return parsed.data;
}

function conflict(): never {
  throw new ApiError(409, "内容或状态已变化，请刷新并重新核对后操作。");
}
function changed(result: { count: number }) {
  if (result.count !== 1) conflict();
}

async function apply(tx: Prisma.TransactionClient, actorId: string, cmd: Command) {
  const actor = await tx.user.findUnique({ where: { id: actorId }, select: { role: true, restricted: true } });
  if (actor?.role !== "admin" || actor.restricted) throw new ApiError(403, "当前账号没有管理权限。");
  const audit = async (target: string, detail: string) => {
    await tx.audit.create({ data: { actorId, action: cmd.action, target, detail } });
  };
  switch (cmd.action) {
    case "addTag": {
      const tag = await tx.tag.create({ data: { name: cmd.name } });
      return audit(tag.id, tag.name);
    }
    case "removeTag": {
      const tag = await tx.tag.delete({ where: { id: cmd.id } });
      return audit(tag.id, tag.name);
    }
    case "resolve": {
      const report = await tx.report.findUnique({ where: { id: cmd.id }, select: { themeId: true } });
      if (!report) conflict();
      changed(await tx.report.updateMany({ where: { id: cmd.id, status: "open" }, data: { status: "resolved" } }));
      return audit(cmd.id, `主题 ${report.themeId} · ${cmd.reason}`);
    }
    case "restrict":
    case "unrestrict": {
      const user = await tx.user.findUnique({ where: { id: cmd.id }, select: userSelect });
      if (!user || stamp(user).revision !== cmd.revision) conflict();
      if (user.id === actorId || user.role !== "user") throw new ApiError(403, "仅可调整普通用户的发布权限。");
      const restricted = cmd.action === "restrict";
      changed(await tx.user.updateMany({
        where: { id: user.id, role: "user", restricted: !restricted, updatedAt: user.updatedAt }, data: { restricted },
      }));
      return audit(user.id, cmd.reason);
    }
    default: {
      const row = await tx.theme.findFirst({ where: { id: cmd.id, ...visibleToDesk }, select: themeSelect });
      if (!row) conflict();
      const theme = reviewSnapshot(row);
      if (cmd.version !== theme.current || cmd.revision !== theme.revision ||
          !allowedThemeActions(theme).includes(cmd.action)) conflict();
      const updates = {
        approve: { status: "approved", featured: false, reason: "" },
        reject: { status: "rejected", featured: false, reason: cmd.reason },
        hide: { status: "hidden", featured: false, reason: cmd.reason },
        unhide: { status: theme.visibility === "public" ? "pending" : "draft", featured: false, reason: "" },
        feature: { featured: true },
        unfeature: { featured: false },
      };
      changed(await tx.theme.updateMany({
        where: { id: theme.id, current: cmd.version, status: theme.status, visibility: theme.visibility,
          deletedAt: null, updatedAt: theme.updatedAt, featured: theme.featured },
        data: updates[cmd.action],
      }));
      return audit(theme.id, [`版本 v${theme.current}`, theme.revision, cmd.reason].filter(Boolean).join(" · "));
    }
  }
}

export async function moderate(actorId: string, input: unknown) {
  const parsed = readCommand(input);
  try {
    await db.$transaction((tx) => apply(tx, actorId, parsed), { isolationLevel: "Serializable" });
  } catch (err) {
    const code = err && typeof err === "object" && "code" in err ? err.code : undefined;
    if (code === "P2002") throw new ApiError(409, "该标签已经存在。");
    if (code === "P2034" || code === "P2025") conflict();
    throw err;
  }
}
