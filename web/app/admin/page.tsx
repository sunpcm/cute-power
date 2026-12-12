"use client";

import { Suspense, useCallback, useEffect, useState } from "react";
import Link from "next/link";
import { useSearchParams } from "next/navigation";
import { ArrowLeft, ArrowRight, RotateCw, Search } from "lucide-react";
import {
  actions, adminTabs, allowedThemeActions, needsReason, privateLabel, type Action, type AdminPage,
  type AdminTab, type AdminTheme, type PublicReview,
} from "@/lib/admin-contract";
import { api, request } from "@/lib/client";
import { fileUrl, licenses, sizeLabel } from "@/components/catalog";
import { message, State, useResource } from "@/components/data";
import ThemePlayer from "@/renderer/ThemePlayer";
import { date, statuses, visibility } from "../studio/model";
import { Dialog, Gate, useTask } from "../studio/ui";
import s from "../studio/desk.module.css";

type Decision = {
  action: Action; title: string; id?: string; revision?: string; theme?: AdminTheme;
};
const effects: Partial<Record<Action, string>> = {
  approve: "审核通过后该版本在市场公开，任何人可下载原始文件和素材。",
  reject: "作品不会上架。作者可查看驳回理由并修改后重新提交。",
  hide: "停止展示和分享，作者不能再编辑、上传版本或分享此作品。作者可见操作理由。",
  unhide: "解除作品锁定，原有未过期且未撤销的链接可能恢复访问。公开作品仍须重新审核。",
  restrict: "将暂停此用户所有作品的公开展示和分享，禁止新增公开发布或分享。",
  unrestrict: "已批准作品和仍有效的分享链接将恢复对外访问。",
  resolve: "填写处理结果并关闭举报。需要下架时，请先单独处理作品。",
  removeTag: "仅移除分类建议。已上架作品使用的标签仍会被市场聚合。",
  feature: "作品将在主题市场的精选排序中优先展示。",
  unfeature: "取消精选后该作品仍可在市场查看。",
};
const searchLabels = {
  pending: "标题、作者、标签或作品 ID", themes: "标题、作者、标签或作品 ID",
  reports: "主题、举报原因或 ID", users: "昵称或用户 ID",
  tags: "标签名或 ID", audits: "操作者、目标 ID 或操作代码",
};
function url(tab: AdminTab, q = "", page = 1) {
  const params = new URLSearchParams({ tab, q, page: String(page) });
  return "/admin?" + params;
}
function Stats({ stats }: { stats: AdminPage["stats"] }) {
  const entries = [
    ["用户数", stats.users], ["主题总数", stats.themes], ["下载量", stats.downloads],
    ["逻辑用量", stats.usedBytes ? sizeLabel(stats.usedBytes) : "0 B"],
    ["待审核", stats.pending], ["已公开", stats.published], ["待处理举报", stats.reports],
  ];
  return <section className={s.stack} aria-label="数据概览">
    <dl className={s.stats}>
      {entries.map(([key, value]) => <div key={key}><dt>{key}</dt><dd>{value.toLocaleString()}</dd></div>)}
    </dl>
    <p className={s.hint}>主题总数、下载量均统计仍保留的作品（含回收站）。逻辑用量为全部版本文件大小之和，重复文件分别计入。</p>
  </section>;
}

function Review({ theme, ready }: { theme: PublicReview; ready: () => void }) {
  const [bytes, setBytes] = useState<Uint8Array>();
  const [error, setError] = useState("");
  const [attempt, setAttempt] = useState(0);
  useEffect(() => {
    const abort = new AbortController();
    const { signal } = abort;
    async function load() {
      const res = await request(fileUrl(theme.id, theme.current), { signal });
      const raw = await res.arrayBuffer();
      if (!crypto.subtle) throw new Error("当前环境不能校验摘要，请使用本机回环地址或 HTTPS。");
      const digest = new Uint8Array(await crypto.subtle.digest("SHA-256", raw));
      const hex = Array.from(digest, x => x.toString(16).padStart(2, "0")).join("");
      if (hex !== theme.version?.sha256) throw new Error("文件摘要与审核记录不一致，请刷新。");
      if (!signal.aborted) {
        setBytes(new Uint8Array(raw));
        ready();
      }
    }
    void load().catch(err => { if (!signal.aborted) setError(message(err)); });
    return () => abort.abort();
  }, [theme, attempt, ready]);
  if (!bytes) return <State error={error} retry={() => { setError(""); setAttempt(n => n + 1); }} />;
  return <ThemePlayer bytes={bytes} title={theme.title} mode="interactive" />;
}

function Details({ theme }: { theme: AdminTheme }) {
  if (theme.visibility !== "public") return <div className={s.stack}>
    <div className={s.row}>
      <h3>{privateLabel}</h3>
      <span className={s.badge}>{theme.status === "hidden" ? "已锁定" : "有待处理举报"}</span>
    </div>
    <p className={s.hint}>作品 ID　{theme.id}<br />仅可根据举报与作品 ID 处置，不能查看文件或作品资料。</p>
  </div>;
  return <div className={s.stack}>
    <div className={s.row}>
      <h3>{theme.title}</h3>
      <span className={s.badge}>{statuses[theme.status]}</span>
      {theme.featured && <span className={s.badge}>精选</span>}
      {theme.official && <span className={s.badge}>官方</span>}
      {theme.owner.restricted && <span className={s.badge}>作者已限制</span>}
    </div>
    <p className={s.hint}>v{theme.current} · {visibility[theme.visibility as keyof typeof visibility]} · {licenses[theme.license as keyof typeof licenses]} ·
      {" "}{theme.owner.name} · {date(theme.updatedAt)}</p>
    {theme.description && <p className={s.prose}>{theme.description}</p>}
    {theme.tags.length > 0 && <p className={s.hint}>{theme.tags.map(t => "#" + t).join("　")}</p>}
    {theme.version?.note && <p>版本说明　{theme.version.note}</p>}
    {theme.reason && <p className={s.warning}>{theme.reason}</p>}
  </div>;
}

function Confirm({ decision, close, done }: {
  decision: Decision; close: () => void; done: (notice: string) => void;
}) {
  const { action, title, id, theme, revision } = decision;
  const task = useTask();
  const review = action === "approve" || action === "feature";
  const [verified, setVerified] = useState(!review);
  const [confirmed, setConfirmed] = useState(false);
  const ready = useCallback(() => setVerified(true), []);
  return <Dialog title={actions[action]} busy={task.busy} close={close}>
    <div className={s.stack}>
      {theme ? <>
        <Details theme={theme} />
        {theme.visibility === "public" && <>
          <p className={s.hint}>主题 ID　{theme.id}<br />SHA-256　{theme.version?.sha256 || "找不到此版本"}</p>
          {review && <Review theme={theme} ready={ready} />}
        </>}
      </> : <><strong>{title}</strong>{id && <p className={s.hint}>操作对象　{id}</p>}</>}
      <form className={s.stack} onSubmit={e => {
        e.preventDefault();
        if (!verified || (theme && !confirmed)) return;
        const form = new FormData(e.currentTarget);
        void task.run(async () => {
          const body = JSON.stringify({ action, id, revision, version: theme?.current,
            name: form.get("name") ?? undefined, reason: form.get("reason") ?? undefined });
          await api("/api/admin", { method: "POST", body });
          done(actions[action] + "成功");
        });
      }}>
        {effects[action] && <p className={s.warning}>{effects[action]}</p>}
        {action === "addTag" && <label>标签名
          <input className="cp-field" required name="name" maxLength={16} placeholder="1–16 个字母、汉字、数字、下划线或短横线" />
        </label>}
        {needsReason(action) && <label>{action === "resolve" ? "处理结论" : "操作理由"}
          <textarea className="cp-field" rows={3} required maxLength={300} name="reason" placeholder="请说明原因，勿填写个人敏感信息" />
        </label>}
        {theme && <label className={s.consent}>
          <input type="checkbox" required disabled={!verified} checked={confirmed} onChange={e => setConfirmed(e.target.checked)} />
          {theme.visibility === "public" ?
            <span>已核对《{theme.title}》v{theme.current} 及作品资料，确认{actions[action]}。</span> :
            <span>已核对作品 ID 和处置依据，确认{actions[action]}。</span>}
        </label>}
        {task.feedback}
        <div className={s.row}>
          <button className="cp-btn primary" disabled={task.busy || !verified || (!!theme && !confirmed)}>确认{actions[action]}</button>
          <button className="cp-btn" type="button" onClick={close} disabled={task.busy}>取消</button>
        </div>
      </form>
    </div>
  </Dialog>;
}

function Rows({ data, choose }: { data: AdminPage; choose: (decision: Decision) => void }) {
  if (!data.items.length) return <State title="当前没有符合条件的记录" />;
  switch (data.tab) {
    case "pending":
    case "themes":
      return data.items.map(theme => <article className={`cp-card ${s.stack}`} key={theme.id}>
        <Details theme={theme} />
        <div className={s.row}>
          {theme.visibility === "public" ? <>
            {theme.version && <Link className={s.link} href={`/themes/${encodeURIComponent(theme.id)}?version=${theme.current}`}>查看 v{theme.current}</Link>}
            <Link className={s.link} href={url("users", theme.owner.id)}>查看作者</Link>
          </> : <Link className={s.link} href={url("reports", theme.id)}>查找关联举报</Link>}
          {allowedThemeActions(theme).map(action => <button className={action === "approve" ? "cp-btn primary" : "cp-btn"}
            key={action} onClick={() => choose({ action, title: theme.title, theme, id: theme.id, revision: theme.revision })}>
            {actions[action]}
          </button>)}
        </div>
      </article>);
    case "reports":
      return data.items.map(report => <article className={`cp-card ${s.stack}`} key={report.id}>
        <h3>{report.theme.title}</h3>
        <p className={s.hint}>作品 ID　{report.theme.id}</p>
        <p>{report.reason}</p>
        <p className={s.hint}>{report.user.name} · {date(report.createdAt)}</p>
        <div className={s.row}>
          {report.theme.deletedAt ? <span>作品已回收</span> : <Link className="cp-btn" href={url("themes", report.theme.id)}>核查作品</Link>}
          <button className="cp-btn" onClick={() => choose({ action: "resolve", title: report.theme.title + " · " + report.theme.id + " · " + report.reason, id: report.id })}>处理举报</button>
        </div>
      </article>);
    case "users":
      return data.items.map(user => {
        const action = user.restricted ? "unrestrict" : "restrict";
        return <article key={user.id} className={`cp-card ${s.between}`}>
          <div><h3>{user.name}</h3><p className={s.hint}>{user.id} · {user.role === "admin" ? "管理员" : user.restricted ? "已限制" : "普通用户"}</p></div>
          {user.role === "user" && <button className="cp-btn" onClick={() =>
            choose({ action, id: user.id, revision: user.revision, title: user.name })}>{actions[action]}</button>}
        </article>;
      });
    case "tags":
      return data.items.map(tag => <div key={tag.id} className={`cp-card ${s.between}`}>
        <strong>#{tag.name}</strong>
        <button className="cp-btn" onClick={() => choose({ action: "removeTag", id: tag.id, title: tag.name })}>移除标签</button>
      </div>);
    case "audits":
      return data.items.map(log => <article key={log.id} className={`cp-card ${s.stack}`}>
        <h3>{Object.hasOwn(actions, log.action) ? actions[log.action as Action] : log.action} · {log.actor.name}</h3>
        <p className={s.hint}>{date(log.createdAt)} · 操作者 {log.actor.id} · 目标 {log.target}</p>
        <p className={s.prose}>{log.detail}</p>
      </article>);
  }
}

function Board({ tab, q, page }: { tab: AdminTab; q: string; page: number }) {
  const { data, error, retry } = useResource<AdminPage>("/api" + url(tab, q, page));
  const [decision, choose] = useState<Decision>();
  const [notice, setNotice] = useState("");
  return <div className={s.stack}>
    <div className={s.between}>
      <h1>管理后台</h1>
      <button className="cp-btn" onClick={() => { setNotice(""); retry(); }}><RotateCw size={16} />刷新数据</button>
    </div>
    {data && <Stats stats={data.stats} />}
    <nav className={s.tabs} aria-label="管理栏目">
      {(Object.keys(adminTabs) as AdminTab[]).map(key =>
        <Link key={key} href={url(key)} aria-current={key === tab ? "page" : undefined}>{adminTabs[key]}</Link>)}
    </nav>
    <div className={s.between}>
      <form className={s.row} action="/admin">
        <input type="hidden" name="tab" value={tab} />
        <input className="cp-field" aria-label="搜索条件" name="q" placeholder={searchLabels[tab]} defaultValue={q} maxLength={80} />
        <button className="cp-btn"><Search size={16} />搜索</button>
        {q && <Link className={s.link} href={url(tab)}>清除</Link>}
      </form>
      {tab === "tags" && <button className="cp-btn primary" onClick={() => choose({ action: "addTag", title: "创建市场分类建议" })}>添加标签</button>}
    </div>
    {notice && <p className={s.notice} role="status">{notice}</p>}
    {!data ? <State error={error} retry={retry} /> : <>
      <Rows data={data} choose={choose} />
      <div className={s.row}>
        {page > 1 && <Link className="cp-btn" href={url(tab, q, page - 1)}><ArrowLeft size={16} />上一页</Link>}
        <span className={s.hint}>第 {page} 页 · 共 {data.total} 条</span>
        {page * data.limit < data.total && <Link className="cp-btn" href={url(tab, q, page + 1)}>下一页<ArrowRight size={16} /></Link>}
      </div>
    </>}
    {decision && <Confirm decision={decision} close={() => choose(undefined)}
      done={text => { choose(undefined); setNotice(text); retry(); }} />}
  </div>;
}
function Content() {
  const params = useSearchParams();
  const raw = params.get("tab") ?? "";
  const tab = Object.hasOwn(adminTabs, raw) ? raw as AdminTab : "pending";
  const q = params.get("q") ?? "";
  const page = Number(params.get("page") || 1);
  return <Gate admin>{() => <Board key={url(tab, q, page)} tab={tab} q={q} page={page} />}</Gate>;
}
export default function Page() {
  return <Suspense fallback={<State />}><Content /></Suspense>;
}
