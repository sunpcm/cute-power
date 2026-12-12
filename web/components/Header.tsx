"use client";

import { createContext, useContext, useEffect, useRef, useState } from "react";
import Link from "next/link";
import { usePathname } from "next/navigation";
import { ChevronDown, Menu, X } from "lucide-react";
import { api } from "@/lib/client";
import type { Me } from "./catalog";
import { Avatar, message, useResource } from "./data";

const Viewer = createContext<Me | null | undefined>(undefined);
export const useViewer = () => useContext(Viewer);

export function Session({ children }: { children: React.ReactNode }) {
  const { data, error, retry } = useResource<{ user: Me | null }>("/api/auth/me");
  return <Viewer.Provider value={data?.user}>
    {error && <div role="alert" className="pub-warning">暂时无法确认登录状态 <button onClick={retry}>重试</button></div>}
    {children}
  </Viewer.Provider>;
}

export function loginPath() {
  if (typeof window === "undefined") return "/login";
  return "/login?next=" + encodeURIComponent(location.pathname + location.search + location.hash);
}

export function Header() {
  const viewer = useViewer();
  const path = usePathname();
  const [open, setOpen] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const head = useRef<HTMLElement>(null);
  const trigger = useRef<HTMLButtonElement>(null);

  useEffect(() => {
    if (!open) return;
    function close(event: Event) {
      if (!head.current?.contains(event.target as Node)) setOpen(false);
    }
    document.addEventListener("pointerdown", close);
    document.addEventListener("focusin", close);
    return () => {
      document.removeEventListener("pointerdown", close);
      document.removeEventListener("focusin", close);
    };
  }, [open]);

  async function logout() {
    setBusy(true);
    try {
      await api("/api/auth/logout", { method: "POST" });
      location.replace("/");
    } catch (err) {
      setError(message(err));
      setBusy(false);
    }
  }
  const nav = [["/", "首页"], ["/explore", "主题市场"], ["/studio", "创作中心"], ["/help", "使用指南"]];
  if (viewer?.role === "admin" && !viewer.restricted) nav.push(["/admin", "管理后台"]);
  const links = nav.map(([url, name]) =>
    <Link key={url} href={url} aria-current={path === url || path.startsWith(url + "/") ? "page" : undefined}>{name}</Link>);
  const login = <a className="cp-btn" href="/login" onClick={event => {
    if (path !== "/login") event.currentTarget.href = loginPath();
  }}>登录</a>;
  return <header ref={head} className="cp-wrap pub-head" onKeyDown={e => {
    if (e.key === "Escape" && open) { setOpen(false); trigger.current?.focus(); }
  }} onClick={event => { if ((event.target as Element).closest("a")) setOpen(false); }}>
    <Link className="pub-brand" href="/" aria-label="cute power 首页"><span aria-hidden />cute power</Link>
    <nav className="pub-nav" aria-label="主导航">{links}</nav>
    <div className="pub-account">
      {!viewer && login}
      <button type="button" className={viewer ? "pub-toggle" : "pub-toggle pub-mobile"} ref={trigger}
        aria-expanded={open} aria-controls="account" aria-label={viewer ? "账户与导航" : "导航菜单"} onClick={() => setOpen(!open)}>
        {viewer ? <><Avatar author={viewer} /><span>{viewer.name}</span><ChevronDown size={16} /></> :
          open ? <X /> : <Menu />}
      </button>
    </div>
    <nav id="account" className="pub-menu" aria-label="快捷菜单" hidden={!open}>
      <div className="pub-mobile">{links}</div>
      {viewer && <>
        <Link href="/studio?tab=profile">个人资料</Link>
        <Link href="/studio?tab=favorites">我的收藏</Link>
        <Link href="/studio?tab=downloads">下载记录</Link>
        <button disabled={busy} onClick={logout}>退出登录</button>
        {error && <p role="alert">{error}</p>}
      </>}
    </nav>
  </header>;
}
