import type { Download, Share, User } from "@prisma/client";
import { dto, include, type Row, type Tx } from "./data";
import { published, validShare } from "./policy";

type Receipt = Pick<Download, "themeId" | "number" | "title" | "createdAt" | "shareId">;

export function receiptItem(receipt: Receipt, row: Row | undefined, share: Share | undefined, user: Pick<User, "id" | "role">, now: number) {
  if (!row || row.id !== receipt.themeId || row.deletedAt ||
      !row.versions.some(v => v.number === receipt.number)) return;
  // A receipt reuses exactly the original grant. Never inherit staff access,
  // a new link, or a fresh public revision via the user's history.
  let downloadShare: string | undefined;
  if (receipt.shareId !== null) {
    if (!share || share.id !== receipt.shareId || !validShare(row, share, receipt.number, now)) return;
    downloadShare = share.token;
  } else if (row.ownerId !== user.id && !(published(row) && row.current === receipt.number)) {
    return;
  }
  return {
    ...dto(row, user, receipt.number),
    title: receipt.title || "未记录标题",
    downloadVersion: receipt.number,
    downloadedAt: receipt.createdAt,
    ...(downloadShare && { downloadShare }),
  };
}

export async function history(tx: Tx, viewer: User) {
  const receipts = await tx.download.findMany({
    where: { userId: viewer.id },
    select: { themeId: true, number: true, title: true, createdAt: true, shareId: true },
    orderBy: [{ createdAt: "desc" }, { id: "desc" }],
  });
  const themeIds = [...new Set(receipts.map(r => r.themeId))];
  const shareIds = [...new Set(receipts.flatMap(r => r.shareId ? [r.shareId] : []))];
  const themes = await tx.theme.findMany({ where: { id: { in: themeIds } }, include: include(viewer) });
  const grants = await tx.share.findMany({ where: { id: { in: shareIds } } });
  const rows = new Map(themes.map(row => [row.id, row]));
  const shares = new Map(grants.map(share => [share.id, share]));
  const items = [];
  const unavailable = [];
  const now = Date.now();
  for (const receipt of receipts) {
    const { title, number, createdAt, shareId, themeId } = receipt;
    const item = receiptItem(receipt, rows.get(themeId), shareId ? shares.get(shareId) : undefined, viewer, now);
    if (item) items.push(item);
    else unavailable.push({ title: title || "未记录标题", number, createdAt });
  }
  return { items, unavailable };
}
