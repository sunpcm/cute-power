// Run against the generated loopback environment only. Never print config or raw SDK errors.
import { randomUUID } from "node:crypto";
import { readFileSync } from "node:fs";
import { parseEnv } from "node:util";
import {
  CreateBucketCommand, DeleteObjectCommand, GetObjectCommand, HeadBucketCommand,
  PutObjectCommand, S3Client,
} from "@aws-sdk/client-s3";
import nodemailer from "nodemailer";

const test = process.argv[2] === "--e2e";
if (process.argv.length !== (test ? 3 : 2)) throw new Error("用法：node scripts/dependencies.mjs [--e2e]");
const file = test ? ".env.e2e" : ".env";
const env = parseEnv(readFileSync(new URL("../" + file, import.meta.url), "utf8"));
const loopback = "127.0.0.1";
const Bucket = env.S3_BUCKET;
if (env.S3_ENDPOINT !== "http://" + loopback + ":" + (env.S3_PORT || 59106) ||
    !/^http:\/\/127\.0\.0\.1:\d+$/.test(env.S3_ENDPOINT) ||
    Bucket !== (test ? "cute-power-web06-e2e" : "cute-power-web06") ||
    env.SMTP_HOST !== loopback || !/^\d+$/.test(env.SMTP_PORT) ||
    !/^\d+$/.test(env.MAILPIT_PORT || "58026")) throw new Error("仅支持本机隔离环境");

const client = new S3Client({
  endpoint: env.S3_ENDPOINT, region: env.S3_REGION, forcePathStyle: true, maxAttempts: 2,
  credentials: { accessKeyId: env.S3_ACCESS_KEY_ID, secretAccessKey: env.S3_SECRET_ACCESS_KEY },
});
const Key = "local-check/" + randomUUID();
const body = Buffer.from(randomUUID());
let step = "S3 桶";
try {
  try {
    await client.send(new HeadBucketCommand({ Bucket }));
  } catch (error) {
    if (error.$metadata?.httpStatusCode !== 404) throw error;
    await client.send(new CreateBucketCommand({ Bucket }));
  }
  step = "S3 写入";
  await client.send(new PutObjectCommand({ Bucket, Key, Body: body, IfNoneMatch: "*" }));
  try {
    step = "S3 回读";
    const result = await client.send(new GetObjectCommand({ Bucket, Key }));
    if (!body.equals(await result.Body.transformToByteArray())) throw new Error();
    step = "S3 匿名读取应拒绝";
    const response = await fetch(`${env.S3_ENDPOINT}/${Bucket}/${Key}`, { redirect: "error" });
    if (response.status !== 403) throw new Error();
    console.log("S3 SDK 写入、逐字节回读及匿名 403 检查通过");
  } finally {
    await client.send(new DeleteObjectCommand({ Bucket, Key })).catch((error) => {
      step = "清理本次临时 S3 对象";
      throw error;
    });
  }
  step = "Mailpit SMTP";
  await nodemailer.createTransport({
    host: loopback, port: Number(env.SMTP_PORT), secure: false, connectionTimeout: 5000,
  }).verify();
  step = "Mailpit HTTP";
  const response = await fetch(`http://${loopback}:${env.MAILPIT_PORT || 58026}/readyz`, { redirect: "error" });
  if (!response.ok) throw new Error();
  console.log("Mailpit SMTP 握手和 HTTP 就绪检查通过");
} catch (error) {
  console.error(`${step}检查失败，HTTP ${error.$metadata?.httpStatusCode ?? "无"}`);
  process.exitCode = 1;
} finally {
  client.destroy();
}
