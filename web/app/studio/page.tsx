"use client";

import { Suspense, useEffect, useState } from "react";
import Link from "next/link";
import { useRouter, useSearchParams } from "next/navigation";
import { CloudUpload, FolderOpen, Heart, History, Link2, Trash2, UserRound, Globe, Files } from "lucide-react";
import { api } from "@/lib/client";
import { sizeLabel, type Me } from "@/components/catalog";
import { Avatar, State, useResource } from "@/components/data";
import { act, DownloadButton, PublicActions } from "./actions";
import { Cover, Manager, type Panel } from "./manager";
import { date, downloadHistory, statuses, tabs, themePath, visibility, type Library, type Tab, type Work } from "./model";
import { ShareList } from "./shares";
import { Gate, Quota, useTask } from "./ui";
import s from "./desk.module.css";

const icons = { owned: FolderOpen, published: Globe, saved: Files, shares: Link2,
  favorites: Heart, downloads: History, trash: Trash2, profile: UserRound };
const hints = {
  owned: "在这里管理资料、版本与分享。每件作品最多保留 20 个版本。",
  published: "已通过审核、正在主题市场展示的作品。",
  saved: "独立保存的私有副本。保留原作授权，不可再次发布或分享。",
  shares: "每条链接固定一个版本。撤销链接不会删除已下载的文件。",
  favorites: "收藏只保留指向公开作品的入口。重要作品建议保存云端副本。",
  downloads: "按下载时间排列。链接到期、撤销、换版或权限变化后可能无法再下载，重要作品请及时保存云端副本。",
  trash: "回收站保留 30 天，期间仍占用空间。恢复后作品为私有，旧分享不会重新生效。",
};
const avatars = { paw: "爪印", star: "星星", moon: "月亮", flower: "花朵", cat: "小猫", sun: "太阳" };

function Profile({ user }: { user: Me }) {
  const task = useTask();
  const [avatar, setAvatar] = useState(user.avatar);
  const [saved] = useState(() => {
    try { return sessionStorage.getItem("cp-profile-saved") === user.id; } catch { return false; }
  });
  useEffect(() => {
    try { sessionStorage.removeItem("cp-profile-saved"); } catch { /* 关闭存储时跳过一次性提示 */ }
  }, []);
  return <form className="cp-card" onSubmit={e => {
    e.preventDefault();
    const form = new FormData(e.currentTarget);
    void task.run(async () => {
      await api("/api/auth/me", { method: "PATCH", body: JSON.stringify({ name: form.get("name"), bio: form.get("bio"), avatar }) });
      try { sessionStorage.setItem("cp-profile-saved", user.id); } catch { /* 仍需刷新导航中的个人资料 */ }
      location.reload();
    });
  }}>
    <fieldset className={s.stack} disabled={task.busy}>
      {saved && <p className={s.notice} role="status">资料已保存</p>}
      <div className={s.between}>
        <h2>个人资料</h2>
        <Link className={s.link} href={"/users/" + encodeURIComponent(user.id)}>查看公开主页</Link>
      </div>
      <p className={s.hint}>昵称、头像与简介会展示在公开主页。请勿填写私密信息。</p>
      <div className={s.row} role="group" aria-label="选择头像">
        {Object.entries(avatars).map(([key, name]) => <button key={key} className={s.avatar}
          type="button" aria-pressed={key === avatar} onClick={() => setAvatar(key)}>
          <Avatar author={{ ...user, avatar: key }} />{name}
        </button>)}
      </div>
      <label>昵称<input className="cp-field" name="name" maxLength={32} required defaultValue={user.name} /></label>
      <label>个人简介<textarea className="cp-field" name="bio" maxLength={200} rows={4} defaultValue={user.bio} /></label>
      {task.feedback}
      <button className="cp-btn primary">保存资料</button>
    </fieldset>
  </form>;
}

function TrashActions({ work, refresh, trash }: { work: Work; refresh: () => void; trash?: boolean }) {
  const task = useTask();
  function mutate(action: "trash" | "purge" | "restoreTrash") {
    const confirmation = {
      trash: "移入回收站将撤销所有分享链接，30 天内可恢复。",
      purge: "彻底删除会清除全部版本、分享和下载记录，且无法恢复。",
      restoreTrash: "恢复后仅自己可见，原分享链接仍失效。",
    };
    if (!confirm(`《${work.title}》${confirmation[action]}确定继续？`)) return;
    void task.run(async () => {
      if (action === "trash") await api(themePath(work.id), { method: "DELETE" });
      else await act(work.id, { action });
      refresh();
    });
  }
  return <div>
    <div className={s.row}>
      {trash && <button className="cp-btn" disabled={task.busy} onClick={() => mutate("restoreTrash")}>恢复作品</button>}
      <button className={`cp-btn ${s.danger}`} disabled={task.busy} onClick={() => mutate(trash ? "purge" : "trash")}>
        {trash ? "彻底删除" : "移入回收站"}
      </button>
    </div>
    {task.feedback}
  </div>;
}

function List({ data, tab, user, refresh, manage }: {
  data: Library; tab: Exclude<Tab, "profile">; user: Me; refresh: (notice?: string) => void; manage: (work: Work, panel: Panel) => void;
}) {
  const count = data.items.length + (tab === "downloads" ? data.unavailable?.length ?? 0 : 0);
  return <div className={s.stack}>
    <div>
      <h2>{tabs[tab]} <small>{count}</small></h2>
      <p className={s.hint}>{hints[tab]}</p>
    </div>
    {!count ? <div className={`cp-card ${s.empty}`}>
      <FolderOpen size={32} aria-hidden /><strong>还没有{tabs[tab].replace("我的", "")}</strong>
      {tab !== "trash" && <Link className="cp-btn" href={tab === "owned" ? "/studio/upload" : "/explore"}>
        {tab === "owned" ? "上传第一件作品" : "逛逛主题市场"}
      </Link>}
    </div> : tab === "downloads" ? downloadHistory(data).map(({ work, title, number, createdAt }, i) =>
      <article className={`cp-card ${s.between}`} key={createdAt + "-" + i}>
        <div><h3>{title} · v{number}</h3><p className={s.hint}>{date(createdAt)}</p></div>
        {work ? <PublicActions work={work} refresh={refresh} history /> :
          <span className={s.badge}>已失效 · 此版本不再可用</span>}
      </article>) : data.items.map(work => {
        const hidden = work.status === "hidden";
        return <article key={work.id} className={`cp-card ${s.stack}`}>
          <div className={s.work}>
            {tab !== "trash" && tab !== "shares" && <Cover work={work} />}
            <div className={s.stack}>
              <div>
                <div className={s.row}>
                  <h3>{work.title}</h3>
                  <span className={s.badge}>{work.sourceId ? "私有副本" : statuses[work.status]}</span>
                  {work.featured && <span className={s.badge}>精选</span>}
                </div>
                <p className={s.hint}>v{work.current} · {sizeLabel(work.size)} · {visibility[work.visibility]} · {
                  work.deletedAt ? date(work.deletedAt) + " 移入" : tab === "favorites" ? work.owner.name : date(work.updatedAt) + " 更新"
                }</p>
                {work.reason && <p className={s.warning}>{work.reason}</p>}
              </div>
              {tab === "favorites" ? <PublicActions work={work} refresh={refresh} /> :
                tab === "trash" ? <TrashActions work={work} refresh={refresh} trash /> :
                <div className={s.row}>
                  {!hidden && <button className="cp-btn" onClick={() => manage(work, "edit")}>编辑资料</button>}
                  <button className="cp-btn" onClick={() => manage(work, "versions")}>版本历史</button>
                  {!work.sourceId && <button className="cp-btn" onClick={() => manage(work, "share")}>分享</button>}
                  {tab !== "shares" && <>
                    <DownloadButton work={work} />
                    <TrashActions work={work} refresh={refresh} />
                  </>}
                </div>}
            </div>
          </div>
          {tab === "shares" && <ShareList shares={data.shares?.filter(item => item.themeId === work.id) ?? []}
            refresh={refresh} blocked={hidden || user.restricted} />}
        </article>;
      })}
  </div>;
}

function Desk({ user }: { user: Me }) {
  const search = useSearchParams();
  const router = useRouter();
  const raw = search.get("tab") ?? "";
  const tab = Object.hasOwn(tabs, raw) ? raw as Tab : "owned";
  const [result, setResult] = useState<{ tab: Tab; text: string }>();
  const workId = search.get("work");
  const panel = search.get("panel");
  const data = useResource<Library>("/api/me/themes?tab=" + (tab === "profile" ? "owned" : tab));
  const path = "/studio?tab=" + tab;
  return <>
    <div className={s.head}>
      <div><h1>创作中心</h1><p className={s.hint}>{user.name} 的主题库</p></div>
      <Link className="cp-btn primary" href="/studio/upload"><CloudUpload size={18} />上传主题</Link>
    </div>
    <div className={s.layout}>
      <aside className={s.sidebar}>
        <nav aria-label="个人中心" className={s.menu}>
          {(Object.keys(tabs) as Tab[]).map(key => {
            const Icon = icons[key];
            return <Link key={key} aria-current={tab === key ? "page" : undefined} href={"/studio?tab=" + key}>
              <Icon size={17} />{tabs[key]}
            </Link>;
          })}
        </nav>
        {data.data && <Quota data={data.data} />}
      </aside>
      <section>
        {result?.tab === tab && result.text && <p role="status" className={s.notice}>{result.text}</p>}
        {tab === "profile" ? <>
          <Profile user={user} />
        </> : data.data ?
          <List data={data.data} tab={tab} user={user} refresh={text => {
              setResult(text ? { tab, text } : undefined);
              data.retry();
            }}
            manage={(work, next) => router.replace(path + "&work=" + encodeURIComponent(work.id) + "&panel=" + next, { scroll: false })} />
          : <State error={data.error} retry={data.retry} />}
      </section>
    </div>
    {workId && <Manager key={workId} id={workId} initial={panel === "versions" || panel === "share" ? panel : "edit"}
      close={() => router.replace(path, { scroll: false })} user={user} refresh={data.retry} />}
  </>;
}

export default function Page() {
  return <Suspense fallback={<State />}><Gate>{user => <Desk user={user} />}</Gate></Suspense>;
}
