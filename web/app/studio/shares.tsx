"use client";

import { useEffect, useRef, useState } from "react";
import { Copy, QrCode } from "lucide-react";
import { api } from "@/lib/client";
import { message } from "@/components/data";
import { date, shareState, themePath, type Share, type WorkDetail } from "./model";
import { useTask } from "./ui";
import s from "./desk.module.css";

function Code({ url }: { url: string }) {
  const canvas = useRef<HTMLCanvasElement>(null);
  const [error, setError] = useState("");
  useEffect(() => {
    const target = canvas.current!;
    let alive = true;
    void import("qrcode").then(qr => {
      if (alive) return qr.toCanvas(target, url, { width: 204, margin: 4 });
    }).catch(err => { if (alive) setError(message(err)); });
    return () => { alive = false; };
  }, [url]);
  return error ? <p className={s.warning} role="alert">二维码生成失败 · {error}</p>
    : <canvas aria-label="分享二维码" role="img" ref={canvas} />;
}

export function ShareList({ shares, blocked, refresh }: { shares: Share[]; blocked: boolean; refresh: () => void }) {
  const [now, setNow] = useState(Date.now);
  useEffect(() => {
    const remaining = shares.map(item => item.expiresAt ? Date.parse(item.expiresAt) - now : 0).filter(ms => ms > 0);
    if (!remaining.length) return;
    const timer = window.setTimeout(() => setNow(Date.now()), Math.min(60000, ...remaining));
    return () => window.clearTimeout(timer);
  }, [shares, now]);
  if (!shares.length) return <p className={s.hint}>还没有分享链接。</p>;
  return <div className={s.stack}>
    {shares.map(item => <ShareRow key={item.id} item={item} now={now} blocked={blocked} refresh={refresh} />)}
  </div>;
}

function ShareRow({ item, now, blocked, refresh }: { item: Share; now: number; blocked: boolean; refresh: () => void }) {
  const task = useTask();
  const [show, setShow] = useState(false);
  const state = shareState(item, now);
  const live = state === "有效";
  const url = location.origin + "/s/" + encodeURIComponent(item.token);
  return <div className={s.line}>
    <div className={s.row}>
      <strong>v{item.number}</strong>
      <span className={s.badge}>{live && blocked ? "已暂停" : state}</span>
      <span className={s.hint}>{item.expiresAt ? date(item.expiresAt) + " 到期" : "长期有效"} · 创建于 {date(item.createdAt)}</span>
    </div>
    {live && !blocked && <input className="cp-field" aria-label="分享链接" value={url} readOnly onFocus={e => e.target.select()} />}
    {live && !blocked && /^https?:\/\/(localhost|127(?:\.\d{1,3}){3}|\[::1\])[:/]/.test(url) &&
      <p className={s.hint}>这是本机地址，其他设备无法通过链接或扫码打开。</p>}
    {live && <div className={s.row}>
      {!blocked && <>
        <button className="cp-btn" disabled={task.busy} onClick={() => task.run(async () => {
          try { await navigator.clipboard.writeText(url); }
          catch { throw new Error("无法使用剪贴板，请选中上面的链接手动复制。"); }
          return "已复制分享链接";
        })}><Copy size={16} />复制链接</button>
        <button className="cp-btn" aria-expanded={show} onClick={() => setShow(!show)}><QrCode size={16} />二维码</button>
        <a className="cp-btn" href={url} target="_blank" rel="noreferrer">打开</a>
      </>}
      <button className={`cp-btn ${s.danger}`} disabled={task.busy} onClick={() => {
        if (!confirm("撤销后，链接和二维码将立即失效。已下载的文件不受影响。确定撤销？")) return;
        void task.run(async () => {
          await api(themePath(item.themeId) + "/actions", { method: "POST", body: JSON.stringify({ action: "revoke", shareId: item.id }) });
          refresh();
        });
      }}>撤销分享</button>
    </div>}
    {show && live && !blocked && <Code url={url} />}
    {task.feedback}
  </div>;
}

export function Sharing({ data, restricted, refresh }: { data: WorkDetail; restricted: boolean; refresh: () => void }) {
  const task = useTask();
  const { theme, versions } = data;
  const blocked = restricted || theme.status === "hidden" || !!theme.sourceId;
  return <div className={s.stack}>
    {blocked ? <p className={s.warning}>云端副本、被锁定作品和受限制账号不能对外分享。</p> :
      <form className={s.stack} onSubmit={e => {
        e.preventDefault();
        const form = new FormData(e.currentTarget);
        void task.run(async () => {
          await api(themePath(theme.id) + "/actions", { method: "POST", body: JSON.stringify({
            action: "share", version: Number(form.get("version")), days: Number(form.get("days")),
          }) });
          refresh();
        });
      }}>
        <div className={s.pair}>
          <label>分享版本<select name="version" className="cp-field" defaultValue={theme.current}>
            {versions.map(v => <option key={v.number} value={v.number}>v{v.number} {v.number === theme.current && "（当前）"}</option>)}
          </select></label>
          <label>有效期<select name="days" className="cp-field" defaultValue={7}>
            {[1, 7, 30, 0].map(n => <option key={n} value={n}>{n ? n + " 天" : "永久"}</option>)}
          </select></label>
        </div>
        <p className={s.hint}>即使是私有作品，任何持有链接或二维码的人也能试打、下载该版本的原始文件（含素材和素材文件名）并保存副本。后续更新不会改变分享版本。</p>
        <button className="cp-btn primary" disabled={task.busy}>创建分享链接</button>
        {task.feedback}
      </form>}
    <ShareList shares={data.shares ?? []} blocked={blocked} refresh={refresh} />
  </div>;
}
