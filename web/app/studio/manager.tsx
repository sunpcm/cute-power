"use client";

import Link from "next/link";
import { useState } from "react";
import { api } from "@/lib/client";
import { fileUrl, sizeLabel, type Me } from "@/components/catalog";
import { State, useResource } from "@/components/data";
import ThemePlayer from "@/renderer/ThemePlayer";
import { act, DownloadButton } from "./actions";
import { Fields } from "./editor";
import { date, readFields, statuses, themePath, type WorkDetail } from "./model";
import { Sharing } from "./shares";
import { Dialog, useTask } from "./ui";
import s from "./desk.module.css";

const panels = { edit: "编辑资料", versions: "版本历史", share: "分享" };
export type Panel = keyof typeof panels;
export function Manager({ id, initial, close, user, refresh }: {
  id: string; initial: Panel; close: () => void; user: Me; refresh: () => void;
}) {
  const detail = useResource<WorkDetail>(themePath(id));
  const [panel, setPanel] = useState<Panel>(initial);
  const task = useTask();
  function reload() {
    detail.retry();
    refresh();
  }
  const data = detail.data;
  const work = data?.theme;
  if (!work || !data || work.owner.id !== user.id) {
    return <Dialog title="管理作品" close={close}>
      <State error={work ? "只能管理自己的作品。" : detail.error} retry={detail.retry} />
    </Dialog>;
  }
  const locked = work.status === "hidden";
  const full = data.versions.length >= 20;
  return <Dialog title={work.title} close={close} busy={task.busy}>
    <div className={s.stack}>
      <div className={s.row}>
        <span className={s.badge}>{statuses[work.status]}</span>
        <span>v{work.current} · {data.versions.length} / 20 版</span>
        <Link className={s.link} href={"/themes/" + encodeURIComponent(id)}>查看详情</Link>
      </div>
      {work.reason && <p className={s.warning}>{work.reason}</p>}
      <nav className={s.tabs} aria-label="作品设置">
        {(Object.keys(panels) as Panel[]).map(key =>
          <button key={key} disabled={task.busy} aria-pressed={panel === key} onClick={() => setPanel(key)}>{panels[key]}</button>)}
      </nav>
      {panel === "edit" && (locked ? <p>作品已锁定，暂时不能编辑。</p> :
        <form onSubmit={e => {
          e.preventDefault();
          const fields = new FormData(e.currentTarget);
          void task.run(async () => {
            const body = JSON.stringify(readFields(fields));
            await api(themePath(id), { method: "PATCH", body });
            reload();
            return "作品资料已更新";
          });
        }}>
          <fieldset className={s.stack} disabled={task.busy}>
            <Fields work={work} restricted={user.restricted} />
            <p className={s.hint}>修改标题、说明、标签、授权或切换为私有，将撤销之前的分享链接。</p>
            <button className="cp-btn primary">保存修改</button>
          </fieldset>
        </form>)}
      {panel === "versions" && <div className={s.stack}>
        {full ? <p className={s.warning}>已达 20 版上限，请另存为新作品。不会自动删除任何版本。</p> :
          !locked && <Link className="cp-btn primary" href={"/studio/upload?theme=" + encodeURIComponent(id)}>上传新版本</Link>}
        {data.versions.map(v => <div key={v.number} className={s.line}>
          <div className={s.row}>
            <strong>v{v.number}{v.number === work.current && " · 当前"}</strong>
            <span className={s.hint}>{date(v.createdAt)} · {sizeLabel(v.size)} · 格式 v{v.format}</span>
          </div>
          {v.note && <p>{v.note}</p>}
          <div className={s.row}>
            <DownloadButton work={work} version={v.number} />
            <Link className="cp-btn" href={`/themes/${encodeURIComponent(id)}?version=${v.number}`}>试打</Link>
            {!locked && !full && v.number !== work.current &&
              <button className="cp-btn" disabled={task.busy} onClick={() => {
                if (!confirm(`将 v${v.number} 恢复为新版本，保留当前版本并占用空间。公开作品将重新审核。确认继续？`)) return;
                void task.run(async () => {
                  await act(id, { action: "restoreVersion", version: v.number });
                  reload();
                  return "已恢复为新版本";
                });
              }}>恢复此版本</button>}
          </div>
        </div>)}
      </div>}
      {panel === "share" && <Sharing data={data} restricted={user.restricted} refresh={reload} />}
      {task.feedback}
    </div>
  </Dialog>;
}

export function Cover({ work }: { work: WorkDetail["theme"] }) {
  return <Link className={s.cover} href={"/themes/" + encodeURIComponent(work.id)} aria-label={"查看" + work.title}>
    <ThemePlayer src={fileUrl(work.id, work.current)} title={work.title} mode="card" />
  </Link>;
}
