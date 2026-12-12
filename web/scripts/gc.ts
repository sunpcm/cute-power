import { db } from "@/lib/db";
import { collectObject, storedHashes } from "@/lib/storage";
import { write } from "@/lib/themes/data";
import { localStack } from "@/lib/themes/local";
import { RETENTION } from "@/lib/themes/policy";

async function gc() {
  localStack();
  const args = process.argv.slice(2);
  if (args.length > 1 || (args.length && args[0] !== "--apply")) throw new Error("参数无效");
  const apply = args[0] === "--apply";
  const where = { deletedAt: { lte: new Date(Date.now() - RETENTION) } };
  // Commit expiry first. Object deletion must never be rolled back into a
  // surviving Version reference. A failed second phase is safe to retry.
  const expired = apply ? (await db.theme.deleteMany({ where })).count : await db.theme.count({ where });
  console.log(`${apply ? "清除" : "预览"}超过 30 天的回收站作品 ${expired} 个`);
  let total = 0;
  for await (const hash of storedHashes()) {
    if (await write(tx => collectObject(tx, hash, apply))) total++;
  }
  console.log(`${apply ? "清除" : "预览当前"}无引用对象 ${total} 个`);
}

gc().catch(() => {
  console.error("清理未完成，请检查参数、本机环境、数据库与私有桶状态后重试");
  process.exitCode = 1;
}).finally(() => db.$disconnect());
