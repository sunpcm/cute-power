"use client";

import Link from "next/link";
import { useEffect, useRef, useState } from "react";
import { api } from "@/lib/client";
import { isLocalPage } from "@/app/login/mailpit";
import { message } from "./data";
import { useViewer } from "./Header";
import type { Me } from "./catalog";

export default function Login({ next, inboxUrl }: { next: string; inboxUrl: string | null }) {
  const user = useViewer();
  const [local, setLocal] = useState(false);
  useEffect(() => { setLocal(isLocalPage(window.location.origin)); }, []);
  const inbox = local ? inboxUrl : null;
  const [sent, setSent] = useState(false);
  const [email, setEmail] = useState("");
  const [code, setCode] = useState("");
  const [busy, setBusy] = useState(false);
  const [wait, setWait] = useState(0);
  const [error, setError] = useState("");
  const field = useRef<HTMLInputElement>(null);
  useEffect(() => {
    if (!wait) return;
    const timer = setTimeout(() => setWait(n => n - 1), 1000);
    return () => clearTimeout(timer);
  }, [wait]);
  useEffect(() => { if (sent) field.current?.focus(); }, [sent]);

  async function submit(verify: boolean) {
    if (busy) return;
    setBusy(true);
    setError("");
    try {
      if (verify) {
        const { user: account } = await api<{ user: Me }>("/api/auth/verify", {
          method: "POST", body: JSON.stringify({ email: email.trim(), code }),
        });
        const session = await api<{ user: Me | null }>("/api/auth/me");
        if (!session.user || session.user.id !== account.id) {
          throw new Error("登录状态未保存，请检查浏览器是否允许本站 Cookie 后重新登录");
        }
        location.replace(next);
        return;
      }
      await api("/api/auth/code", { method: "POST", body: JSON.stringify({ email: email.trim() }) });
      setCode("");
      setSent(true);
      setWait(60);
    } catch (err) {
      setError(message(err));
    }
    setBusy(false);
  }

  return <section className="pub-form cp-card">
    <h1 className="pub-h2">登录 cute power</h1>
    <p>使用邮箱验证码登录。首次验证成功后自动创建账号。</p>
    {inbox && <p>
      本机使用 Mailpit，邮件不会外发。请使用虚构邮箱，例如 demo@cute-power.test。
      <a href={inbox} target="_blank" rel="noopener noreferrer">打开本机收件箱</a>
    </p>}
    {user && <p>当前已登录为 {user.name}。<a href={next}>直接继续</a>，或验证另一个邮箱。</p>}
    <form onSubmit={event => { event.preventDefault(); submit(sent); }}>
      <label>邮箱
        <input className="cp-field" type="email" autoComplete={inbox ? "off" : "email"}
          placeholder={inbox ? "demo@cute-power.test" : "你的邮箱地址"} required maxLength={254}
          disabled={busy || sent} value={email} onChange={event => setEmail(event.target.value)}/>
      </label>
      {sent && <>
        <p role="status">{inbox
          ? "验证码已发到本机 Mailpit。请打开本机收件箱，找到发给所填地址的最新邮件，返回此页输入验证码。"
          : "验证码已发送，请检查收件箱或垃圾邮件。"}</p>
        <label>验证码
          <input className="cp-field" autoComplete="one-time-code" inputMode="numeric"
            ref={field} pattern="[0-9]{6}" required maxLength={6} placeholder="6 位数字"
            value={code} onChange={event => setCode(event.target.value)} disabled={busy}/>
        </label>
        <div className="pub-between">
          <button type="button" disabled={busy} onClick={() => { setSent(false); setCode(""); setError(""); }}>更换邮箱</button>
          <button type="button" disabled={busy || wait > 0} onClick={() => submit(false)}>{wait ? wait + " 秒后重发" : "重新发送验证码"}</button>
        </div>
      </>}
      {error && <p role="alert">{error}</p>}
      <button className="cp-btn primary" type="submit" disabled={busy}>
        {busy ? "请稍候…" : sent ? "登录" : "发送验证码"}
      </button>
    </form>
    <p>邮箱仅用于账号相关服务。<Link href="/privacy">查看隐私说明</Link></p>
  </section>;
}
