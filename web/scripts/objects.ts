import { mkdir, readFile, writeFile } from "node:fs/promises";
import { join } from "node:path";
import { db } from "@/lib/db";
import { objectKey, putObject, readObject } from "@/lib/storage";
import { write } from "@/lib/themes/data";
import { localStack } from "@/lib/themes/local";

// Run with writers stopped. The matching DB dump is the manifest, including
// private, historical, and trashed themes. Never export unreferenced blobs.
async function main() {
  const [mode, directory, ...extra] = process.argv.slice(2);
  if (extra.length || !(mode === "verify" ? !directory : ["export", "restore"].includes(mode) && directory))
    throw new Error("参数错误");
  localStack();
  const refs = await db.version.findMany({
    select: { sha256: true, size: true }, distinct: ["sha256", "size"],
  });
  if (mode === "export") await mkdir(directory, { mode: 0o700 });
  for (const ref of refs) {
    objectKey(ref.sha256); // Validate digest before using it as a local file name.
    if (mode === "restore") {
      const data = await readFile(join(directory, ref.sha256));
      // putObject verifies the bytes, rejects corrupt existing objects and re-reads new ones.
      await write(tx => putObject(tx, ref, data));
    } else {
      const bytes = await readObject(ref);
      if (mode === "export") {
        await writeFile(join(directory, ref.sha256), bytes, { flag: "wx", mode: 0o600 });
      }
    }
  }
  console.log(`${mode} 完成，已核对 ${refs.length} 个主题对象`);
}

main().catch(() => {
  console.error("对象操作未完成，请核对本机环境、命令、目录权限、数据库与对象完整性。");
  process.exitCode = 1;
}).finally(() => db.$disconnect());
