"use client";

import { useEffect, useRef, useState } from "react";
import { Check, Copy, QrCode, X } from "lucide-react";

export default function Share({ path, privateLink }: { path: string; privateLink: boolean }) {
  const dialog = useRef<HTMLDialogElement>(null);
  const canvas = useRef<HTMLCanvasElement>(null);
  const input = useRef<HTMLInputElement>(null);
  const [link, setLink] = useState("");
  const [copied, setCopied] = useState(false);
  const [manual, setManual] = useState(false);
  const [error, setError] = useState(false);

  useEffect(() => {
    if (!link) return;
    let active = true;
    import("qrcode").then(qr => {
      if (active && canvas.current) return qr.default.toCanvas(canvas.current, link, {
        margin: 4, width: 228, color: { dark: "#32201c" },
      });
    }).catch(() => { if (active) setError(true); });
    return () => { active = false; };
  }, [link]);

  async function copy() {
    try {
      await navigator.clipboard.writeText(link);
      setCopied(true);
      setManual(false);
    } catch {
      input.current?.select();
      setManual(true);
    }
  }

  return <>
    <button className="cp-btn" onClick={() => {
      setLink(location.origin + path);
      setCopied(false);
      setManual(false);
      setError(false);
      dialog.current?.showModal();
    }}><QrCode size={17}/>分享</button>
    <dialog className="pub-qr" ref={dialog} aria-labelledby="share-title" onClose={() => setLink("")}>
      <div className="pub-between">
        <h2 className="pub-h2" id="share-title">分享试打</h2>
        <button aria-label="关闭" onClick={() => dialog.current?.close()}><X/></button>
      </div>
      <p>{privateLink ? "拿到链接的人都能试打、下载或保存这一版。请按作者意愿转发，链接失效后无法再打开。" :
        "这条链接指向当前公开版本，作品更新或下架后可能失效。"}</p>
      {error ? <p role="alert">二维码生成失败，可以复制链接。</p> :
        <canvas ref={canvas} aria-label="当前试打链接的二维码" role="img"/>}
      {/^https?:\/\/(localhost|127\.0\.0\.1|\[::1\])[:/]/.test(link) &&
        <p>当前是本机地址，其他设备扫码无法连接。</p>}
      <input aria-label="分享链接" className="cp-field" readOnly value={link} ref={input} onFocus={event => event.target.select()}/>
      <button className="cp-btn primary" onClick={copy}>{copied ? <><Check size={17}/>已复制链接</> : <><Copy size={17}/>复制链接</>}</button>
      {manual && <p role="status">浏览器无法自动复制，请手动复制选中的链接。</p>}
    </dialog>
  </>;
}
