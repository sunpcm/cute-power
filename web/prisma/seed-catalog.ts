import { readFile } from "node:fs/promises";
import { z } from "zod";
import { fingerprint } from "@/lib/storage";
import { checkFile, metadata } from "@/lib/themes/input";

const catalog = z.array(metadata.omit({ visibility: true, license: true }).extend({
  file: z.string().regex(/^[^/\\\0]+\.cutepower$/),
  featured: z.boolean(),
})).min(1);

export async function readCatalog() {
  const contents = await readFile("official/catalog.json", "utf8");
  const entries = catalog.parse(JSON.parse(contents));
  if (new Set(entries.map(entry => entry.file)).size !== entries.length)
    throw new Error("官方目录文件名重复");
  return Promise.all(entries.map(async ({ file, ...fields }) => {
    const bytes = await readFile("official/" + file);
    const info = checkFile(bytes);
    const id = "official_" + fingerprint(Buffer.from(file)).slice(0, 32);
    return { id, fields, bytes, info };
  }));
}
