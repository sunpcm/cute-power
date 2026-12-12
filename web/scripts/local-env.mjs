import { randomBytes } from "node:crypto";
import { readFileSync, writeFileSync } from "node:fs";

const args = process.argv.slice(2);
if (args.length && (args.length !== 1 || args[0] !== "--e2e")) {
  throw new Error("用法：node scripts/local-env.mjs [--e2e]");
}

const test = args.length === 1;
const template = readFileSync(new URL("../.env.example", import.meta.url), "utf8");
const file = test ? ".env.e2e" : ".env";
const hex = (size) => randomBytes(size).toString("hex");
let content = template.replaceAll("__DB__", hex(24))
  .replace("__ID__", hex(10)).replace("__KEY__", hex(20)).replace("__AUTH__", hex(32));

if (test) {
  content = content.replace(/\b(3216|55436|59106|51026|58026)\b/g, (port) => String(Number(port) + 1))
    .replace("S3_BUCKET=cute-power-web06", "S3_BUCKET=cute-power-web06-e2e");
}

try {
  writeFileSync(new URL("../" + file, import.meta.url), content, { flag: "wx", mode: 0o600 });
  console.log(`已创建本机 web/${file}，请妥善保管并与持久卷配套使用。`);
} catch (error) {
  if (error.code !== "EEXIST") throw error;
  console.log(`保留已有 web/${file}，未重新生成。`);
}
