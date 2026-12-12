"use client";

import { Suspense, useRef, useState, type FormEvent } from "react";
import Link from "next/link";
import { useSearchParams } from "next/navigation";
import { ArrowLeft, CloudUpload } from "lucide-react";
import { api } from "@/lib/client";
import { State, useResource } from "@/components/data";
import type { Me } from "@/components/catalog";
import { Fields, FilePicker } from "../editor";
import { Gate, Quota, useTask } from "../ui";
import { readFields, themePath, type Checked, type Library, type Work, type WorkDetail } from "../model";
import s from "../desk.module.css";

function UploadForm({ user, data, detail }: { user: Me; data: Library; detail?: WorkDetail }) {
  const task = useTask();
  const [checked, setChecked] = useState<Checked>();
  const [consent, setConsent] = useState(false);
  const [saved, setSaved] = useState<Work>();
  const form = useRef<HTMLFormElement>(null);
  const work = detail?.theme;
  const lastDefault = useRef("");
  function change(value?: Checked) {
    setChecked(value);
    setConsent(false);
    const title = form.current?.elements.namedItem("title");
    if (title instanceof HTMLInputElement && value && (!title.value || title.value === lastDefault.current)) {
      lastDefault.current = value.file.name.replace(/\.cutepower$/i, "").slice(0, 80);
      title.value = lastDefault.current;
    }
  }
  function submit(e: FormEvent<HTMLFormElement>) {
    e.preventDefault();
    if (!checked || !consent) return;
    const fields = new FormData(e.currentTarget);
    void task.run(async () => {
      const body = new FormData();
      body.append("file", checked.file);
      if (work) body.append("note", String(fields.get("note") ?? "").trim());
      else {
        for (const [key, value] of Object.entries(readFields(fields))) {
          body.append(key, Array.isArray(value) ? JSON.stringify(value) : value);
        }
      }
      const result = await api<{ theme: Work }>(work ? themePath(work.id) + "/versions" : "/api/themes", {
        method: "POST", body,
      });
      setSaved(result.theme);
      window.scrollTo(0, 0);
    });
  }
  if (saved) return <section className={`cp-card ${s.empty}`} role="status">
    <h2>{saved.title} · v{saved.current} 已保存</h2>
    <p>{saved.status === "pending" ? "已提交审核，通过后在主题市场展示。" :
      saved.visibility === "link" ? "请创建分享链接，再发给想分享的人。" : "作品已私有保存。"}</p>
    <div className={s.row}>
      <Link className="cp-btn primary" href={"/studio?work=" + encodeURIComponent(saved.id) + (saved.visibility === "link" ? "&panel=share" : "")}>管理作品</Link>
      <Link className="cp-btn" href={"/themes/" + encodeURIComponent(saved.id)}>查看作品</Link>
    </div>
  </section>;
  if (work && (work.owner.id !== user.id || work.status === "hidden" || (user.restricted && work.visibility !== "private"))) {
    return <State error="当前无法为该作品上传版本，请检查作品归属、发布权限和锁定状态。" />;
  }
  if (detail && detail.versions.length >= 20) return <State error="已达 20 个版本上限，请另存为新作品。原版不会被自动删除。" />;
  return <>
    <div className={s.head}>
      <div><h1>{work ? "上传新版本" : "上传主题"}</h1>
        <p className={s.hint}>{work ? `${work.title} · 当前 v${work.current} · 已用 ${detail!.versions.length}/20 版` :
          "从 Mac 动效工作台导出 .cutepower，在这里预检和试打。"}</p>
      </div>
      <Quota data={data} />
    </div>
    <div className={s.split}>
      <section className={`cp-card ${s.stack}`}>
        <h2>01　选择与试打</h2>
        <p className={s.hint}>预检在浏览器内完成。只有确认并提交后才会上传原始文件。</p>
        <fieldset disabled={task.busy}>
          <FilePicker value={checked} change={change} available={data.quotaBytes - data.usedBytes} />
        </fieldset>
      </section>
      <form ref={form} className="cp-card" onSubmit={submit}>
        <fieldset disabled={task.busy} className={s.stack}>
          <h2>02　{work ? "版本说明" : "填写作品信息"}</h2>
          {work ? <>
            <label>本次更新<textarea className="cp-field" name="note" rows={4} maxLength={500} placeholder="介绍这个版本的变化…" /></label>
            <p className={s.hint}>保留历史版本，原分享链接仍指向原版。公开作品需要重新审核。</p>
          </> : <Fields restricted={user.restricted} />}
          <label className={s.consent}>
            <input type="checkbox" required checked={consent} onChange={e => setConsent(e.target.checked)} />
            <span>我确认有权上传。公开或分享后，接收者可下载完整原始主题，包含内嵌素材和素材文件名。我已检查隐私并同意上传。</span>
          </label>
          {task.feedback}
          <div className={s.row}>
            <button className="cp-btn primary" disabled={!checked || !consent || task.busy}>
              <CloudUpload size={18} />{work ? "上传新版本" : "确认上传"}
            </button>
            {!task.busy && <Link className="cp-btn" href="/studio">取消</Link>}
          </div>
        </fieldset>
      </form>
    </div>
  </>;
}

function Upload({ user, id }: { user: Me; id: string }) {
  const data = useResource<Library>("/api/me/themes?tab=owned");
  if (!data.data) return <State error={data.error} retry={data.retry} />;
  return id ? <VersionUpload user={user} data={data.data} id={id} /> : <UploadForm user={user} data={data.data} />;
}
function VersionUpload({ user, data, id }: { user: Me; data: Library; id: string }) {
  const detail = useResource<WorkDetail>(themePath(id));
  if (!detail.data) return <State error={detail.error} retry={detail.retry} />;
  return <UploadForm user={user} data={data} detail={detail.data} />;
}
function Content() {
  const id = useSearchParams().get("theme") ?? "";
  return <Gate>{user => <>
    <Link className={s.back} href="/studio"><ArrowLeft size={16} />创作中心</Link>
    <Upload key={id} user={user} id={id} />
  </>}</Gate>;
}
export default function Page() {
  return <Suspense fallback={<State />}><Content /></Suspense>;
}
