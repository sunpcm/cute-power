import type { NextRequest } from "next/server";

export class ApiError extends Error {
  constructor(readonly status: number, message: string) {
    super(message);
    this.name = "ApiError";
  }
}

export function appOrigin(): URL | undefined {
  const value = process.env.APP_ORIGIN;
  if (!value && process.env.NODE_ENV !== "production") return undefined;
  const url = new URL(value ?? "");
  if (!["https:", "http:"].includes(url.protocol) || url.username || url.password ||
      url.pathname !== "/" || url.search || url.hash) {
    throw new Error("APP_ORIGIN 配置错误");
  }
  return url;
}

export function isLoopback(url: URL): boolean {
  return ["127.0.0.1", "localhost", "[::1]"].includes(url.hostname);
}

function checkOrigin(request: NextRequest) {
  const origin = request.headers.get("origin");
  const read = request.method === "GET" || request.method === "HEAD";
  const site = request.headers.get("sec-fetch-site");
  if (site === "cross-site" || site === "same-site") {
    throw new ApiError(403, "仅允许本站请求");
  }
  if (read && !origin) return;

  // 反向代理后以外部公开地址为准，不信任客户端提交的转发头。
  let expected = appOrigin();
  if (!expected) {
    const local = new URL(request.url);
    const host = request.headers.get("host");
    if (host) local.host = host;
    if (isLoopback(local)) expected = local;
  }
  if (!origin || !expected || origin !== expected.origin) {
    throw new ApiError(403, "仅允许本站请求");
  }
}

type Handler = (request: NextRequest, context: any) => Promise<Response>;

export function route(fn: Handler): Handler {
  return async (request, context) => {
    try {
      checkOrigin(request);
      const response = await fn(request, context);
      if (!response.headers.has("Cache-Control")) response.headers.set("Cache-Control", "private, no-store");
      response.headers.set("X-Content-Type-Options", "nosniff");
      return response;
    } catch (error) {
      const known = error instanceof ApiError;
      return Response.json({ error: known ? error.message : "服务暂时不可用，请稍后重试" }, {
        status: known ? error.status : 500,
        headers: { "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff" },
      });
    }
  };
}
