"use client";

import Link from "next/link";
import { useEffect, useId, useRef, useState, type ReactNode } from "react";
import { X } from "lucide-react";
import { useViewer, loginPath } from "@/components/Header";
import { message, State } from "@/components/data";
import { sizeLabel, type Me } from "@/components/catalog";
import type { Library } from "./model";
import s from "./desk.module.css";

export function Gate({ admin, children }: { admin?: boolean; children: (user: Me) => ReactNode }) {
  const user = useViewer();
  if (user === undefined) return <State />;
  if (!user || (admin && (user.role !== "admin" || user.restricted))) {
    return <main className={`cp-wrap ${s.desk}`}>
      <div className={`cp-card ${s.empty}`}>
        <h1>{admin ? "管理后台" : "创作中心"}</h1>
        {user ? <><p>当前账号没有管理权限。</p><Link className="cp-btn" href="/studio">返回创作中心</Link></>
          : <><p>请先登录，再继续访问。</p><Link className="cp-btn primary" href={loginPath()}>登录后继续</Link></>}
      </div>
    </main>;
  }
  return <main className={`cp-wrap ${s.desk}`}>
    {user.restricted && <p className={s.warning} role="alert">账号已被限制发布，当前无法对外展示或分享作品。</p>}
    {children(user)}
  </main>;
}

export function Dialog({ title, busy, close, children }: {
  title: string; busy?: boolean; close: () => void; children: ReactNode;
}) {
  const dialog = useRef<HTMLDialogElement>(null);
  const id = useId();
  useEffect(() => {
    const node = dialog.current!;
    node.showModal();
    return () => node.close();
  }, []);
  return <dialog ref={dialog} className={s.dialog} aria-labelledby={id}
    onCancel={(e) => { e.preventDefault(); if (!busy) close(); }}>
    <div className={s.dialogHead}>
      <h2 id={id}>{title}</h2>
      <button type="button" className="cp-btn" aria-label="关闭" onClick={close} disabled={busy}><X size={18} /></button>
    </div>
    <div className={s.body}>{children}</div>
  </dialog>;
}

export function useTask() {
  const lock = useRef(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  async function run(task: () => Promise<string | void>) {
    if (lock.current) return;
    lock.current = true;
    setBusy(true);
    setError("");
    setNotice("");
    try {
      setNotice((await task()) || "");
    } catch (err) {
      setError(message(err));
    } finally {
      lock.current = false;
      setBusy(false);
    }
  }
  return {
    busy, run, error,
    feedback: error ? <p role="alert" className={s.warning}>{error}</p> :
      busy || notice ? <p role="status" className={s.notice}>{busy ? "正在处理…" : notice}</p> : null,
  };
}

export function Quota({ data }: { data: Pick<Library, "usedBytes" | "quotaBytes"> }) {
  return <div className={s.quota}>
    <p>云端空间　{data.usedBytes ? sizeLabel(data.usedBytes) : "0 B"} / {sizeLabel(data.quotaBytes)}</p>
    <progress aria-label="云端空间使用量" value={data.usedBytes} max={data.quotaBytes} />
  </div>;
}
