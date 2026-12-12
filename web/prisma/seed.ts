import { db } from "@/lib/db";
import { putObject } from "@/lib/storage";
import { lockUser, write } from "@/lib/themes/data";
import { readCatalog } from "./seed-catalog";
import { localStack } from "@/lib/themes/local";

// This internal account deliberately cannot pass the email login schema.
const ownerId = "seed_official_cute_power";
const email = "internal:official-catalog";

async function seed() {
  localStack();
  const assets = await readCatalog();
  const owner = await db.user.upsert({
    where: { id: ownerId }, update: {},
    create: { id: ownerId, email, name: "Cute Power 官方", avatar: "cat", bio: "内置动效与创作示例" },
  });
  if (owner.email !== email || owner.role !== "user") throw new Error("官方目录身份冲突");
  let created = 0;
  for (const { id, fields, bytes, info } of assets) {
    const inserted = await write(async tx => {
      await lockUser(tx, ownerId);
      const existing = await tx.theme.findUnique({
        where: { id },
        select: { official: true, ownerId: true, versions: { where: { number: 1 }, select: { sha256: true } } },
      });
      if (existing && (!existing.official || existing.ownerId !== ownerId ||
          existing.versions[0]?.sha256 !== info.sha256)) throw new Error("官方目录与已保存作品冲突");
      await putObject(tx, info, bytes);
      if (existing) return false;
      await tx.theme.create({ data: {
        ...fields, id, ownerId, official: true, visibility: "public", status: "approved",
        license: "personal", versions: { create: { ...info, number: 1 } },
      } });
      return true;
    });
    if (inserted) created++;
  }
  console.log(`官方主题校验完成，共 ${assets.length} 个，新增 ${created} 个`);
}

seed().catch(() => {
  console.error("官方主题初始化失败，请检查本机环境、迁移、目录格式、已有版本摘要及私有存储。未覆盖已有作品。");
  process.exitCode = 1;
}).finally(() => db.$disconnect());
