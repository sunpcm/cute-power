"use client";

import { useRef, useState } from "react";
import { FileUp, CircleCheck } from "lucide-react";
import { compatibility, licenses, sizeLabel } from "@/components/catalog";
import { message } from "@/components/data";
import ThemePlayer from "@/renderer/ThemePlayer";
import { validateTheme } from "@/renderer/validate";
import { preflight, visibility, type Checked, type Work } from "./model";
import s from "./desk.module.css";

export function Fields({ work, restricted }: {
  work?: Work; restricted: boolean;
}) {
  const [access, setAccess] = useState(restricted || work?.sourceId ? "private" : work?.visibility ?? "private");
  return <div className={s.stack}>
    <label>作品标题
      <input className="cp-field" name="title" defaultValue={work?.title} maxLength={80} required placeholder="给作品起个名字" />
    </label>
    <label>作品说明
      <textarea className="cp-field" name="description" defaultValue={work?.description} rows={3} maxLength={2000}
        placeholder="介绍动效、适合的背景或素材来源…" />
    </label>
    <label>标签
      <input className="cp-field" name="tags" defaultValue={work?.tags.join("，")} placeholder="用逗号分隔，最多 12 个" />
    </label>
    <div className={s.pair}>
      <label>使用授权
        <select className="cp-field" name="license" defaultValue={work?.license ?? "personal"}>
          {Object.entries(licenses).map(([key, label]) =>
            <option key={key} value={key} disabled={!!work?.sourceId && key !== work.license}>{label}</option>)}
        </select>
      </label>
      <label>可见范围
        <select className="cp-field" name="visibility" value={access} onChange={e => setAccess(e.target.value as Work["visibility"])}>
          {Object.entries(visibility).map(([key, label]) =>
            <option key={key} value={key} disabled={key !== "private" && (restricted || !!work?.sourceId)}>{label}</option>)}
        </select>
      </label>
    </div>
    <p className={s.hint}>
      {access === "public" ? "公开作品提交后需要审核。修改资料或更新版本后需重新审核。"
        : access === "link" ? "保存后请在「分享」中创建指定版本的链接。持有链接的人可试打和下载。"
          : "仅自己可见。单独创建的分享链接也能访问指定版本，请在「分享」中管理或撤销。"}
      {work?.sourceId && " 云端副本须遵守原作授权。"}
    </p>
  </div>;
}

export function FilePicker({ value, change, available }: {
  value?: Checked; change: (value?: Checked) => void; available: number;
}) {
  const sequence = useRef(0);
  const [checking, setChecking] = useState(false);
  const [error, setError] = useState("");
  async function choose(files: FileList) {
    if (!files.length) return;
    const attempt = ++sequence.current;
    change(undefined);
    setChecking(true);
    setError("");
    try {
      if (files.length !== 1) throw new Error("请一次选择一个主题文件。");
      const file = files[0];
      preflight(file, available);
      const bytes = new Uint8Array(await file.arrayBuffer());
      if (sequence.current !== attempt) return;
      const format = validateTheme(bytes).version;
      change({ file, bytes, format });
    } catch (err) {
      if (sequence.current === attempt) setError(message(err));
    } finally {
      if (sequence.current === attempt) setChecking(false);
    }
  }
  return <div className={s.stack}>
    <label className={s.drop} onDragOver={e => e.preventDefault()} onDrop={e => {
      e.preventDefault();
      if (!e.currentTarget.querySelector("input:disabled")) void choose(e.dataTransfer.files);
    }}>
      <FileUp size={26} aria-hidden />
      <strong>{value ? "重新选择文件" : "选择或拖入主题文件"}</strong>
      <span>仅 .cutepower · 最大 32 MiB</span>
      <input type="file" accept=".cutepower" aria-label="选择主题文件" onChange={e => {
        if (e.target.files) void choose(e.target.files);
        e.target.value = "";
      }} />
    </label>
    {checking && <p role="status">本机预检中…</p>}
    {error && <p className={s.warning} role="alert">{error}</p>}
    {value && <>
      <div>
        <p role="status" className={s.row}><CircleCheck size={18} aria-hidden />预检通过 · {value.file.name}</p>
        <p className={s.hint}>{sizeLabel(value.file.size)} · 格式 v{value.format} · {compatibility(value.format)}</p>
      </div>
      <ThemePlayer mode="interactive" bytes={value.bytes} title={value.file.name} />
    </>}
  </div>;
}
