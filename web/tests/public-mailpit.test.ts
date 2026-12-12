import { describe, expect, it } from "vitest";
import { isLocalPage, localInboxUrl } from "@/app/login/mailpit";

const origin = "http://127.0.0.1:3216";
const host = "127.0.0.1:3216";

describe("登录页本机 Mailpit 判定", () => {
  it.each(["mailpit", "127.0.0.1"])("允许本机 SMTP %s，仅生成收件箱根地址", smtp => {
    expect(localInboxUrl(origin, smtp, "58026", host)).toBe("http://127.0.0.1:58026/");
    expect(localInboxUrl(origin, smtp, "65535", host)).toBe("http://127.0.0.1:65535/");
  });

  it("支持自定义 Web 端口和浏览器省略的默认 HTTP 端口", () => {
    expect(localInboxUrl("http://127.0.0.1:4700", "mailpit", "1", "127.0.0.1:4700")).toBe("http://127.0.0.1:1/");
    expect(localInboxUrl("http://127.0.0.1:80", "mailpit", "8025", "127.0.0.1")).toBe("http://127.0.0.1:8025/");
    expect(isLocalPage("http://127.0.0.1")).toBe(true);
    expect(isLocalPage(origin)).toBe(true);
  });

  it("未传入配置或请求主机与配置不一致时不展示", () => {
    expect(localInboxUrl(undefined, "mailpit", "58026", host)).toBeNull();
    expect(localInboxUrl("http://127.0.0.1", "mailpit", "58026", "127.0.0.1")).toBeNull();
    for (const value of [null, "localhost:3216", "127.0.0.1:3217", "app.test"]) {
      expect(localInboxUrl(origin, "mailpit", "58026", value)).toBeNull();
    }
    for (const smtp of [undefined, "localhost", "smtp.test", "mailpit.test", "MAILPIT", "127.0.0.1 "]) {
      expect(localInboxUrl(origin, smtp, "58026", host)).toBeNull();
    }
  });

  it("客户端和服务器都拒绝非指定回环地址及非纯来源", () => {
    for (const value of ["https://127.0.0.1:3216", "http://localhost:3216", "http://127.0.0.1.test:3216",
      "http://127.0.0.2:3216", "http://[::1]:3216", origin + "/", origin + "?q=1", origin + "#fragment"]) {
      expect(isLocalPage(value)).toBe(false);
      expect(localInboxUrl(value, "mailpit", "58026", host)).toBeNull();
    }
  });

  it("两个端口都只接受 1 到 65535 的规范十进制整数", () => {
    for (const value of [undefined, "", "0", "0001", "65536", "-1", "+80", "1.2", "1e3", "80 ", "80\n", "80/?x"]) {
      expect(localInboxUrl(origin, "mailpit", value, host)).toBeNull();
      const address = "127.0.0.1:" + value;
      expect(localInboxUrl("http://" + address, "mailpit", "58026", address)).toBeNull();
      expect(isLocalPage("http://" + address)).toBe(false);
    }
  });
});
