import { randomBytes } from "node:crypto";
import type { User } from "@prisma/client";
import type { z } from "zod";
import { ApiError } from "@/lib/http";
import { lockObject, putObject, readObject } from "@/lib/storage";
import { dto, find, include, lockTheme, lockUser, resolveFile, usedBytes, versionAt, write, type Row, type Tx } from "./data";
import { type action, type Metadata, type upload } from "./input";
import { checkDistribution, checkSpace, DAY, published, RETENTION, review, unavailable } from "./policy";

type Upload = Awaited<ReturnType<typeof upload>>;
type Command = z.output<typeof action>;
const ok = { ok: true };

function ownerOnly(row: Row, user: User) {
  if (row.ownerId !== user.id) unavailable();
}

function unlocked(row: Row) {
  if (row.status === "hidden") throw new ApiError(403, "作品已被下架锁定，请联系管理员");
}

function revokeAll(tx: Tx, themeId: string) {
  return tx.share.updateMany({ where: { themeId, revokedAt: null }, data: { revokedAt: new Date() } });
}

async function enclosed<T>(id: string, user: User, run: (tx: Tx, row: Row) => Promise<T>) {
  return write(async tx => {
    await lockUser(tx, user.id);
    await lockTheme(tx, id);
    const row = await find(tx, id, user);
    return run(tx, row);
  });
}

export function createTheme(user: User, fields: Metadata, file: Upload) {
  return write(async tx => {
    const owner = await lockUser(tx, user.id);
    checkDistribution(owner.restricted, fields.visibility);
    checkSpace(await usedBytes(tx, user.id), file.info.size);
    await putObject(tx, file.info, file.bytes);
    const row = await tx.theme.create({
      data: {
        ...fields, ...review(fields.visibility), ownerId: user.id,
        versions: { create: { ...file.info, number: 1 } },
      },
      include: include(user),
    });
    return { theme: dto(row, user) };
  });
}

export function editTheme(id: string, user: User, fields: Partial<Metadata>) {
  return enclosed(id, user, async (tx, row) => {
    ownerOnly(row, user);
    if (row.deletedAt) unavailable();
    unlocked(row);
    if (row.sourceId && fields.license && fields.license !== row.license)
      throw new ApiError(403, "云端副本保留原作授权");
    const visibility = fields.visibility ?? row.visibility;
    checkDistribution(row.owner.restricted, visibility, row.sourceId);
    // Theme-level metadata has no historical snapshot. Never expose edited
    // private metadata through a link issued before it changed.
    const changed = (["title", "description", "tags", "license"] as const).some(key =>
      key in fields && JSON.stringify(fields[key]) !== JSON.stringify(row[key]));
    if (changed || (visibility === "private" && row.visibility !== "private")) await revokeAll(tx, id);
    const updated = await tx.theme.update({
      where: { id }, data: { ...fields, ...review(visibility) }, include: include(user),
    });
    return { theme: dto(updated, user) };
  });
}

export function trash(id: string, user: User) {
  return enclosed(id, user, async (tx, row) => {
    ownerOnly(row, user);
    if (row.deletedAt) unavailable();
    await revokeAll(tx, id);
    await tx.theme.update({ where: { id }, data: { deletedAt: new Date(), featured: false } });
    return ok;
  });
}

async function append(tx: Tx, row: Row, user: User, source: Upload | number) {
  ownerOnly(row, user);
  if (row.deletedAt) unavailable();
  unlocked(row);
  checkDistribution(row.owner.restricted, row.visibility, row.sourceId);
  const info = typeof source === "number" ? versionAt(row, source) : source.info;
  checkSpace(await usedBytes(tx, user.id), info.size, row.versions.length);
  if (typeof source === "number") {
    await lockObject(tx, info.sha256);
    await readObject(info);
  } else {
    await putObject(tx, info, source.bytes);
  }
  const current = row.current + 1;
  const { sha256, size, format } = info;
  const note = typeof source === "number" ? `恢复自第 ${source} 版` : info.note;
  const updated = await tx.theme.update({
    where: { id: row.id }, include: include(user),
    data: {
      current, ...review(row.visibility),
      versions: { create: { number: current, sha256, size, format, note } },
    },
  });
  return { theme: dto(updated, user) };
}

export function addVersion(id: string, user: User, file: Upload) {
  return enclosed(id, user, (tx, row) => append(tx, row, user, file));
}

async function saveCopy(tx: Tx, row: Row, user: User, cmd: Extract<Command, { action: "copy" }>) {
  // Never turn privileged review access into a personal copy.
  const { version } = await resolveFile(tx, row.id, null, cmd.version, cmd.share);
  const { size, format, sha256 } = version;
  checkSpace(await usedBytes(tx, user.id), size);
  await lockObject(tx, sha256);
  await readObject(version);
  const { id, title, description, license, tags } = row;
  const copy = await tx.theme.create({
    data: {
      title, description, license, tags, sourceId: id, ownerId: user.id,
      visibility: "private", status: "draft",
      versions: { create: { number: 1, size, format, sha256 } },
    },
    include: include(user),
  });
  return { theme: dto(copy, user) };
}

export function act(id: string, user: User, cmd: Command) {
  return enclosed(id, user, async (tx, row) => {
    if (cmd.action === "restoreTrash" || cmd.action === "purge") {
      ownerOnly(row, user);
      if (!row.deletedAt) throw new ApiError(409, "作品不在回收站");
      if (cmd.action === "purge") {
        await tx.theme.delete({ where: { id } });
      } else {
        if (Date.now() >= row.deletedAt.getTime() + RETENTION)
          throw new ApiError(410, "已超过 30 天恢复期限");
        // Restore never revives public access or bypasses a moderation lock.
        await tx.theme.update({
          where: { id }, data: {
            deletedAt: null, visibility: "private",
            ...(row.status === "hidden" ? {} : review("private")),
          },
        });
      }
      return ok;
    }
    if (row.deletedAt) unavailable();
    switch (cmd.action) {
      case "favorite": {
        const key = { themeId: id, userId: user.id };
        if (!cmd.value) {
          await tx.favorite.deleteMany({ where: key });
        } else {
          if (!published(row)) unavailable();
          await tx.favorite.upsert({ where: { userId_themeId: key }, create: key, update: {} });
        }
        return ok;
      }
      case "report": {
        await resolveFile(tx, id, null, undefined, cmd.share);
        await tx.report.create({ data: { themeId: id, userId: user.id, reason: cmd.reason } });
        return ok;
      }
      case "copy": return saveCopy(tx, row, user, cmd);
      case "restoreVersion":
        await append(tx, row, user, cmd.version);
        return ok;
      case "share": {
        ownerOnly(row, user);
        unlocked(row);
        checkDistribution(row.owner.restricted, "link", row.sourceId);
        versionAt(row, cmd.version);
        const share = await tx.share.create({
          data: {
            themeId: id, number: cmd.version, token: randomBytes(32).toString("base64url"),
            expiresAt: cmd.days ? new Date(Date.now() + cmd.days * DAY) : null,
          },
        });
        return { share };
      }
      case "revoke": {
        ownerOnly(row, user);
        const result = await tx.share.updateMany({
          where: { id: cmd.shareId, themeId: id, revokedAt: null }, data: { revokedAt: new Date() },
        });
        if (!result.count) throw new ApiError(404, "分享链接不存在或已撤销");
        return ok;
      }
    }
  });
}
