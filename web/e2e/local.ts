// Keep write tests off the default instance. Do not inherit a real APP_ORIGIN or SMTP host.
function local(port: string, reserved: number) {
  if (!/^\d{4,5}$/.test(port) || Number(port) > 65535 || Number(port) === reserved)
    throw new Error("请使用独立验收项目端口");
  return "http://127.0.0.1:" + Number(port);
}

export const origin = local(process.env.E2E_WEB_PORT ?? "3217", 3216);
const mailbox = local(process.env.E2E_MAILPIT_PORT ?? "58027", 58026);
type Mail = { ID: string; To: { Address: string }[] };

async function mailpit(path: string) {
  const res = await fetch(mailbox + "/api/v1/" + path, { redirect: "error", signal: AbortSignal.timeout(5000) });
  if (!res.ok) throw new Error("Mailpit HTTP " + res.status);
  return res.json();
}

export async function deliveries(email: string): Promise<Set<string>> {
  const { messages }: { messages: Mail[] } = await mailpit("messages?limit=100");
  return new Set(messages.filter(m => m.To.some(to => to.Address === email)).map(m => m.ID));
}

export async function freshCode(email: string, previous: Set<string>) {
  for (let retry = 0; retry < 30; retry++) {
    const id = [...await deliveries(email)].find(id => !previous.has(id));
    if (id) {
      const { Text }: { Text: string } = await mailpit("message/" + encodeURIComponent(id));
      const match = /验证码[：:]\s*(\d{6})\b/u.exec(Text);
      if (match) return match[1];
      throw new Error("Mailpit 新邮件缺少验证码");
    }
    await new Promise(resolve => setTimeout(resolve, 400));
  }
  throw new Error("Mailpit 未收到本轮登录邮件");
}
