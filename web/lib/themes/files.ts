import type { Prisma } from "@prisma/client";
import { readObject } from "@/lib/storage";
import { lockTheme, resolveFile, snapshot, write } from "./data";
import { fileQuery, parse } from "./input";
import { unavailable, type Viewer } from "./policy";

export function filename(title: string) {
  const base = title.replace(/[\\/:*?"<>|\u0000-\u001f\u007f]/gu, "_")
    .replace(/(?:\.cutepower)+$/i, "").trim() || "cute-power";
  const encoded = encodeURIComponent(Array.from(base).slice(0, 56).join("") + ".cutepower")
    .replace(/['()*]/g, c => "%" + c.charCodeAt(0).toString(16).toUpperCase());
  return 'attachment; filename="cute-power.cutepower"; filename*=UTF-8\'\'' + encoded;
}

async function record(tx: Prisma.TransactionClient, id: string, viewer: Viewer, number: number, title: string, shareId: string | null) {
  // Counters do not change the moderation revision (updatedAt).
  await tx.$executeRaw`UPDATE "Theme" SET downloads = downloads + 1 WHERE id = ${id}`;
  if (viewer) await tx.download.create({ data: { themeId: id, userId: viewer.id, number, title, shareId } });
}

export async function fileResponse(id: string, request: Request, viewer: Viewer) {
  const { share, version, download } = parse(fileQuery, Object.fromEntries(new URL(request.url).searchParams));
  const count = request.method === "GET" && download === "1";
  const resolve = (tx: Prisma.TransactionClient) => resolveFile(tx, id, viewer, version, share);
  const before = await snapshot(resolve);
  const bytes = await readObject(before.version);
  // Do not hold DB locks during the network read. Check the grant again before
  // delivering bytes so concurrent revocation, deletion or review takes effect.
  const response = await write(async tx => {
    if (count) await lockTheme(tx, id);
    const after = await resolve(tx);
    if (after.version.number !== before.version.number || after.version.sha256 !== before.version.sha256)
      unavailable();
    const headers = new Headers({
      "Content-Type": "application/octet-stream",
      "Content-Length": String(bytes.byteLength),
      "Cache-Control": "private, no-store",
      "Cross-Origin-Resource-Policy": "same-origin",
      "Referrer-Policy": "no-referrer",
    });
    if (download === "1") headers.set("Content-Disposition", filename(after.row.title));
    const result = new Response(request.method === "HEAD" ? null : new Uint8Array(bytes), { headers });
    if (count) await record(tx, id, viewer, after.version.number, after.row.title, after.shareId);
    return result;
  });
  return response;
}
