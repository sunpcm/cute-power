"use client";

import { Download } from "lucide-react";
import { api, request } from "@/lib/client";
import { fileUrl } from "@/components/catalog";
import { themePath, type Work } from "./model";
import { useTask } from "./ui";
import s from "./desk.module.css";

export function act(id: string, fields: Record<string, unknown>) {
  return api(themePath(id) + "/actions", { method: "POST", body: JSON.stringify(fields) });
}

export function DownloadButton({ work, version = work.downloadVersion ?? work.current, refresh }: {
  work: Work; version?: number; refresh?: () => void;
}) {
  const task = useTask();
  return <div>
    <button className="cp-btn" disabled={task.busy} onClick={() => task.run(async () => {
      const response = await request(fileUrl(work.id, version, work.downloadShare, true));
      const file = await response.blob();
      if (!file.size || file.type !== "application/octet-stream") throw new Error("未收到有效的主题文件。");
      const a = document.createElement("a");
      a.href = URL.createObjectURL(file);
      a.download = work.title.replace(/[\\/:*?"<>|]/g, "_").replace(/(\.cutepower)+$/i, "") + ".cutepower";
      document.body.append(a);
      a.click();
      a.remove();
      setTimeout(() => URL.revokeObjectURL(a.href), 30000);
      refresh?.();
    })}><Download size={16} />下载 v{version}</button>
    {task.feedback}
  </div>;
}

export function PublicActions({ work, refresh, history }: {
  work: Work; refresh: (notice?: string) => void; history?: boolean;
}) {
  const task = useTask();
  const version = work.downloadVersion ?? work.current;
  const publicVersion = work.visibility === "public" && work.status === "approved" && work.current === version;
  return <div className={s.stack}>
    <div className={s.row}>
      <DownloadButton work={work} refresh={history ? refresh : undefined} />
      {(work.downloadShare || publicVersion) && <button className="cp-btn" disabled={task.busy} onClick={() => task.run(async () => {
        await act(work.id, { action: "copy", version, share: work.downloadShare });
        refresh("已保存至「云端副本」，仅自己可见。");
      })}>保存云端副本</button>}
      {publicVersion && <button className="cp-btn" disabled={task.busy} onClick={() => task.run(async () => {
        await act(work.id, { action: "favorite", value: !work.favorited });
        refresh();
      })}>{work.favorited ? "取消收藏" : "收藏"}</button>}
    </div>
    {task.feedback}
  </div>;
}
