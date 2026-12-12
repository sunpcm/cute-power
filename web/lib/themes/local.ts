import { existsSync } from "node:fs";

// CLI only. Keep the destructive sweep and fixture loader within the paired,
// dedicated local stacks. The web runtime receives its configuration separately.
export function localStack() {
  if (existsSync(".env") && !process.env.DATABASE_URL) process.loadEnvFile(".env");
  const { DATABASE_URL, S3_ENDPOINT, S3_BUCKET } = process.env;
  if (!DATABASE_URL) throw new Error("缺少本机数据库配置");
  const url = new URL(DATABASE_URL);
  const test = S3_BUCKET === "cute-power-web06-e2e";
  const docker = url.host === "db:5432" && S3_ENDPOINT === "http://s3:9000";
  const native = url.host === "127.0.0.1:" + (test ? 55437 : 55436) &&
    S3_ENDPOINT === "http://127.0.0.1:" + (test ? 59107 : 59106);
  if (!["postgresql:", "postgres:"].includes(url.protocol) || url.pathname !== "/cutepower" ||
      url.search || (!test && S3_BUCKET !== "cute-power-web06") || !(docker || native))
    throw new Error("仅可在配套的主题中心本机环境运行");
}
