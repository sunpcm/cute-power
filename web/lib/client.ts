/** Browser API. Keep requests on this origin, including when a server is misconfigured. */
export class ClientError extends Error {
  constructor(public readonly status: number, message: string) {
    super(message);
    this.name = "ClientError";
  }
}

export async function request(path: string, init: RequestInit = {}) {
  if (!path.startsWith("/api/") || /[\\\u0000-\u001f]/.test(path) ||
      !new URL(path, "https://local.invalid").pathname.startsWith("/api/")) {
    throw new Error("请求地址无效");
  }
  const headers = new Headers(init.headers);
  if (typeof init.body === "string" && !headers.has("Content-Type")) {
    headers.set("Content-Type", "application/json");
  }
  let response: Response;
  try {
    response = await fetch(path, {
      cache: "no-store", ...init, headers, credentials: "same-origin",
      mode: "same-origin", redirect: "error", referrerPolicy: "strict-origin",
    });
  } catch (error) {
    if (init.signal?.aborted) throw error;
    throw new Error("暂时无法连接主题中心，请检查网络后重试");
  }
  if (!response.ok) {
    const body = await response.json().catch(() => null);
    throw new ClientError(response.status,
      typeof body?.error === "string" && body.error.trim() ? body.error : "请求失败，请稍后重试");
  }
  return response;
}

export async function api<T>(path: string, init?: RequestInit): Promise<T> {
  const response = await request(path, init);
  return response.json().catch(() => { throw new Error("服务器响应异常，请稍后重试"); });
}
