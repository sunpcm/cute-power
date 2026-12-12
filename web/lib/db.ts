import { PrismaClient } from "@prisma/client";

const globalDb = globalThis as typeof globalThis & { cutePowerDb?: PrismaClient };
export const db = globalDb.cutePowerDb ?? new PrismaClient();
if (process.env.NODE_ENV !== "production") globalDb.cutePowerDb = db;
