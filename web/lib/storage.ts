import { createHash } from "node:crypto";
import {
  CreateBucketCommand, DeleteObjectCommand, GetObjectCommand, HeadBucketCommand,
  ListObjectsV2Command, PutObjectCommand, S3Client,
} from "@aws-sdk/client-s3";
import type { Prisma } from "@prisma/client";
import { ApiError } from "@/lib/http";

export const MAX_FILE_BYTES = 32 * 1024 * 1024;
const PREFIX = "themes/v1/sha256/";
type ObjectRef = { sha256: string; size: number };

export function fingerprint(bytes: Uint8Array) {
  return createHash("sha256").update(bytes).digest("hex");
}

export function objectKey(hash: string) {
  if (!/^[a-f0-9]{64}$/.test(hash)) throw new ApiError(500, "主题索引异常");
  return PREFIX + hash;
}

function connect() {
  const { S3_ENDPOINT, S3_BUCKET, S3_REGION, S3_ACCESS_KEY_ID, S3_SECRET_ACCESS_KEY } = process.env;
  if (!S3_ENDPOINT || !S3_BUCKET || !S3_REGION || !S3_ACCESS_KEY_ID || !S3_SECRET_ACCESS_KEY)
    throw new ApiError(503, "主题存储尚未配置");
  return {
    Bucket: S3_BUCKET,
    client: new S3Client({
      endpoint: S3_ENDPOINT, region: S3_REGION, forcePathStyle: true,
      credentials: { accessKeyId: S3_ACCESS_KEY_ID, secretAccessKey: S3_SECRET_ACCESS_KEY },
      maxAttempts: 2,
    }),
  };
}

let connection: ReturnType<typeof connect> | undefined;
function store() {
  return connection ??= connect();
}

function missing(error: unknown) {
  return (error as { $metadata?: { httpStatusCode?: number } })?.$metadata?.httpStatusCode === 404;
}

async function ensureBucket() {
  const { client, Bucket } = store();
  try {
    await client.send(new HeadBucketCommand({ Bucket }));
  } catch (error) {
    if (!missing(error)) throw error;
    try {
      await client.send(new CreateBucketCommand({ Bucket }));
    } catch (createError) {
      if (!(createError instanceof Error && createError.name === "BucketAlreadyOwnedByYou")) throw createError;
    }
  }
}

// Serializes object creation/reference and GC, including across processes.
export async function lockObject(tx: Prisma.TransactionClient, hash: string) {
  const key = objectKey(hash);
  await tx.$queryRaw`SELECT 1 FROM pg_advisory_xact_lock(hashtextextended(${key}, 0))`;
}

function verify(bytes: Uint8Array, ref: ObjectRef) {
  if (bytes.length !== ref.size || fingerprint(bytes) !== ref.sha256)
    throw new ApiError(502, "主题文件完整性校验失败");
}

async function read(ref: ObjectRef) {
  const { client, Bucket } = store();
  const result = await client.send(new GetObjectCommand({ Bucket, Key: objectKey(ref.sha256) }));
  if (!result.Body || result.ContentLength !== ref.size || ref.size > MAX_FILE_BYTES) {
    if (result.Body && "destroy" in result.Body) result.Body.destroy();
    throw new ApiError(502, "主题文件大小异常");
  }
  const bytes = await result.Body.transformToByteArray();
  verify(bytes, ref);
  return bytes;
}

function failure(error: unknown): never {
  if (error instanceof ApiError) throw error;
  throw new ApiError(503, "主题存储暂时不可用，请稍后再试");
}

export async function readObject(ref: ObjectRef) {
  try {
    return await read(ref);
  } catch (error) {
    failure(error);
  }
}

// Caller holds lockObject until the referencing Version commits. Never replace
// an existing object on a backend error. Check uploaded bytes again on readback.
export async function putObject(tx: Prisma.TransactionClient, ref: ObjectRef, bytes: Uint8Array) {
  verify(bytes, ref);
  await lockObject(tx, ref.sha256);
  try {
    await ensureBucket();
    try {
      await read(ref);
      return;
    } catch (error) {
      if (!missing(error)) throw error;
    }
    const { client, Bucket } = store();
    await client.send(new PutObjectCommand({
      Bucket, Key: objectKey(ref.sha256), Body: bytes, ContentLength: bytes.length,
      ContentType: "application/octet-stream", CacheControl: "private, no-store",
    }));
    await read(ref);
  } catch (error) {
    failure(error);
  }
}

export async function* storedHashes() {
  const { client, Bucket } = store();
  let cursor: string | undefined;
  do {
    const page = await client.send(new ListObjectsV2Command({ Bucket, Prefix: PREFIX, ContinuationToken: cursor }));
    for (const item of page.Contents ?? []) {
      const hash = item.Key?.slice(PREFIX.length);
      if (hash && /^[a-f0-9]{64}$/.test(hash) && item.Key === objectKey(hash)) yield hash;
    }
    cursor = page.NextContinuationToken;
  } while (cursor);
}

export async function collectObject(tx: Prisma.TransactionClient, hash: string, apply: boolean) {
  await lockObject(tx, hash);
  if (await tx.version.findFirst({ where: { sha256: hash }, select: { id: true } })) return false;
  if (apply) {
    const { client, Bucket } = store();
    await client.send(new DeleteObjectCommand({ Bucket, Key: objectKey(hash) }));
  }
  return true;
}
