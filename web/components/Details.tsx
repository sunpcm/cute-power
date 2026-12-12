"use client";

import { useState } from "react";
import Link from "next/link";
import { ArrowLeft, BookmarkPlus, Download, Flag, Heart } from "lucide-react";
import { api, ClientError, request } from "@/lib/client";
import ThemePlayer from "@/renderer/ThemePlayer";
import { Byline, message, State, useResource } from "./data";
import { loginPath, useViewer } from "./Header";
import { compatibility, fileUrl, licenses, selectedVersion, sizeLabel, type Detail, type Theme, type Version } from "./catalog";
import Share from "./Share";

async function downloadFile(theme: Theme, version: Version, share?: string) {
  const response = await request(fileUrl(theme.id, version.number, share, true));
  const bytes = await response.blob();
  if (bytes.size !== version.size || !bytes.size || bytes.type !== "application/octet-stream")
    throw new Error("收到的文件与所选版本不符，请刷新后重试");
  const link = document.createElement("a");
  link.href = URL.createObjectURL(bytes);
  link.download = theme.title.replace(/[\\/:*?"<>|]/g, "_").replace(/(\.cutepower)+$/i, "") + ".cutepower";
  document.body.append(link);
  link.click();
  link.remove();
  setTimeout(() => URL.revokeObjectURL(link.href), 60_000);
}

function Actions({ theme, version, share }: { theme: Theme; version: Version; share?: string }) {
  const viewer = useViewer();
  const [busy, setBusy] = useState("");
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const [saved, setSaved] = useState(false);
  const [favorite, setFavorite] = useState(theme.favorited);
  const [reports, setReports] = useState(false);
  const [reported, setReported] = useState(false);
  const [downloads, setDownloads] = useState(theme.downloads);
  const published = theme.visibility === "public" && theme.status === "approved";
  const current = published && theme.current === version.number && !share;
  const path = "/themes/" + encodeURIComponent(theme.id);
  const external = current || !!share;
  const count = theme.favorites + Number(favorite) - Number(theme.favorited);

  function signIn() { location.assign(loginPath()); }
  async function perform(action: "download" | "favorite" | "copy" | "report", reason?: string) {
    if (busy) return;
    if (action !== "download" && viewer === null) return signIn();
    setBusy(action);
    setError("");
    setNotice("");
    try {
      if (action === "download") {
        await downloadFile(theme, version, share);
        setDownloads(n => n + 1);
        setNotice("已交给浏览器下载，请在下载列表查看。");
        return;
      }
      const body = action === "favorite" ? { action, value: !favorite } :
        action === "copy" ? { action, version: version.number, share } : { action, reason, share };
      await api("/api" + path + "/actions", { method: "POST", body: JSON.stringify(body) });
      if (action === "favorite") {
        setFavorite(!favorite);
        setNotice(favorite ? "已取消收藏" : "已加入我的收藏");
      } else if (action === "copy") {
        setSaved(true);
        setNotice("已保存独立的私有副本，不能再次发布或分享。");
      } else {
        setReports(false);
        setReported(true);
        setNotice("举报已提交，等待管理员处理。");
      }
    } catch (err) {
      if (err instanceof ClientError && err.status === 401) signIn();
      else setError(message(err));
    } finally {
      setBusy("");
    }
  }

  return <div className="pub-actions">
    <div className="pub-row">
      <button disabled={!!busy} className="cp-btn primary" onClick={() => perform("download")}>
        <Download size={17}/>{busy === "download" ? "下载中…" : "下载 .cutepower"}
      </button>
      {external && <Share path={share ? "/s/" + encodeURIComponent(share) : path + "?version=" + version.number} privateLink={!!share}/>}
      {current && <button className="cp-btn" disabled={!!busy} aria-pressed={favorite} onClick={() => perform("favorite")}>
        <Heart size={17} fill={favorite ? "currentColor" : "none"}/>{favorite ? "取消收藏" : "收藏"} {count}
      </button>}
      {external && <button className="cp-btn" disabled={!!busy || saved} onClick={() => perform("copy")}>
        <BookmarkPlus size={17}/>{saved ? "已保存" : busy === "copy" ? "正在保存…" : "保存到我的主题"}
      </button>}
    </div>
    <div className="pub-between">
      <small>{downloads} 次下载</small>
      {external && <button className="pub-link" disabled={reported || !!busy}
        aria-expanded={reports} onClick={() => viewer === null ? signIn() : setReports(!reports)}>
        <Flag size={14}/>{reported ? "已举报" : reports ? "取消举报" : "举报"}
      </button>}
    </div>
    {reports && <form className="pub-report" onSubmit={event => {
      event.preventDefault();
      const text = String(new FormData(event.currentTarget).get("reason")).trim();
      if (text) perform("report", text);
      else setError("请填写举报原因");
    }}>
      <label>举报原因<textarea name="reason" className="cp-field" required maxLength={1000} placeholder="请描述问题，避免填写个人信息"/></label>
      <button disabled={!!busy} className="cp-btn" type="submit">提交举报</button>
    </form>}
    {error && <p role="alert">{error}</p>}
    {notice && <p role="status">{notice}</p>}
    {saved && <Link className="pub-link" href="/studio?tab=saved">查看保存的副本 →</Link>}
  </div>;
}

export function Details({ id, share, version }: { id?: string; share?: string; version?: string }) {
  const path = "/themes/" + encodeURIComponent(id || "");
  const { data, error, status, retry } = useResource<Detail>(share ? "/api/shares/" + encodeURIComponent(share) : "/api" + path);
  const selected = data && selectedVersion(data, version);
  const theme = data?.theme;
  return <main className="cp-wrap pub-page">
    <Link className="pub-link" href="/explore"><ArrowLeft size={16}/>主题市场</Link>
    {!data || !theme ? <div className="pub-state">
      <State title={error && status === 404 ? share ? "分享已失效或不存在" : "主题不可用" : undefined} error={error} retry={retry}/>
      {error && !share && status === 404 && <button className="cp-btn" onClick={() => location.assign(loginPath())}>切换到有权访问的账户</button>}
    </div> : !selected ? <div className="pub-state">
      <p role="alert">这个版本不存在或未对你开放。</p>
      {!share && <Link className="cp-btn" href={path}>查看当前版本</Link>}
    </div> : <>
      <div className="pub-detail">
        <div className="pub-title">
          <p className="pub-kicker">{share ? "链接分享 · 固定版本" : theme.official ? "官方主题" : "动效主题"} · 第 {selected.number} 版</p>
          <h1 className="pub-h1">{theme.title}</h1>
          <Byline author={theme.owner}/>
        </div>
        <div className="pub-player">
          <ThemePlayer src={fileUrl(theme.id, selected.number, share)} mode="interactive" title={theme.title}/>
          <p>网页预览与 Mac 上的实际效果可能略有差异。</p>
        </div>
        <div className="pub-info">
          <p className="pub-description">{theme.description}</p>
          <div className="pub-tags">{theme.tags.map(tag =>
            <Link href={"/explore?tag=" + encodeURIComponent(tag)} key={tag}>{tag}</Link>)}</div>
          <div className="pub-license">
            <strong>{licenses[theme.license]}</strong> · {sizeLabel(selected.size)} · 格式 v{selected.format}
            {theme.license === "attribution" && <p>署名请注明《{theme.title}》与作者 {theme.owner.name}。</p>}
            <p>{compatibility(selected.format)}</p>
          </div>
          <Actions theme={theme} version={selected} share={share}/>
          <Link className="pub-link" href="/help#import">如何在 Mac 上导入？</Link>
        </div>
      </div>
      <section className="pub-versions">
        <h2 className="pub-h2">版本记录</h2>
        {data.versions.map(v => <div key={v.number}>
          {share || v.number === selected.number ? <strong>第 {v.number} 版 · 当前预览</strong> :
            <Link className="pub-link" href={path + "?version=" + v.number}>查看第 {v.number} 版</Link>}
          <span>{v.createdAt.slice(0, 10)} · 格式 v{v.format} · {sizeLabel(v.size)}</span>
          {v.note && <p>{v.note}</p>}
          <details><summary>SHA-256 校验值</summary><code>{v.sha256}</code></details>
        </div>)}
      </section>
    </>}
  </main>;
}
