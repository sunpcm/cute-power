"use client";

import { useEffect, useRef, useState } from "react";
import { Moon, Sun, RotateCcw, PawPrint, Sparkles } from "lucide-react";
import { decode, loadTheme, mountPlayer } from "./player";
import type { Pictures } from "./canvas";
import { TrialInput } from "./trial";
import s from "./ThemePlayer.module.css";

export type ThemePlayerProps = {
  src?: string;
  bytes?: Uint8Array;
  mode?: "card" | "interactive" | "cover";
  className?: string;
  title?: string;
};

export default function ThemePlayer({ src, bytes, mode = "card", className, title }: ThemePlayerProps) {
  const textarea = useRef<HTMLTextAreaElement>(null);
  const input = useRef(new TrialInput());
  const canvas = useRef<HTMLCanvasElement>(null);
  const player = useRef<ReturnType<typeof mountPlayer> | null>(null);
  const [retry, setRetry] = useState(0);
  const [state, setState] = useState("loading");
  const [count, setCount] = useState(0);
  const [dark, setDark] = useState(false);
  const interactive = mode === "interactive";

  useEffect(() => {
    const element = canvas.current!;
    let disposed = false;
    let stop: (() => void) | undefined;
    setCount(0);
    input.current = new TrialInput();
    if (textarea.current) textarea.current.value = "";

    function enter() {
      if (disposed || stop) return;
      const controller = new AbortController();
      const { signal } = controller;
      const pictures: Pictures = new Map();
      function release() {
        for (const bitmap of pictures.values()) bitmap.close();
        pictures.clear();
      }
      stop = () => {
        controller.abort();
        player.current?.dispose();
        player.current = null;
        release();
        element.width = element.height = 1;
        stop = undefined;
      };
      setState("loading");
      async function start() {
        try {
          const theme = await loadTheme(src, bytes, signal);
          signal.throwIfAborted();
          await decode(theme, pictures, signal, mode === "interactive" ? 1024 : 320);
          signal.throwIfAborted();
          player.current = mountPlayer(element, theme, pictures, mode, setCount);
          setState(player.current.empty ? "当前主题没有可见图层" : "ready");
        } catch (error) {
          release();
          if (!signal.aborted) {
            setState(error instanceof Error && /[\u4e00-\u9fff]/.test(error.message)
              ? error.message : "预览加载失败，请检查文件或网络。");
          }
        }
      }
      void start();
    }
    let observer: IntersectionObserver | undefined;
    if (mode === "card" && typeof IntersectionObserver !== "undefined") {
      observer = new IntersectionObserver(entries => {
        if (entries[entries.length - 1].isIntersecting) enter();
        else stop?.();
      });
      observer.observe(element);
    } else enter();
    return () => {
      disposed = true;
      observer?.disconnect();
      stop?.();
    };
  }, [src, bytes, mode, retry]);

  function resetTrial() {
    input.current = new TrialInput();
    player.current?.reset();
    if (textarea.current) {
      textarea.current.value = "";
      textarea.current.focus();
    }
  }

  const ready = state === "ready";
  return <div className={[s.root, s[mode], className].filter(Boolean).join(" ")}>
    <div className={[s.stage, dark ? s.dark : ""].join(" ")}>
      <canvas ref={canvas} role="img" aria-label={(title || "主题") + "动效预览"} />
      {interactive && <button type="button" className={s.toggle} aria-label={dark ? "切换浅色背景" : "切换深色背景"}
        aria-pressed={dark} onClick={() => setDark(v => !v)}>
        {dark ? <Sun size={17} /> : <Moon size={17} />}
      </button>}
      {!ready && <div className={s.notice} role="status">
        {state === "loading" ? "正在读取主题…" : state}
        {interactive && state !== "loading" && <button type="button" onClick={() => setRetry(n => n + 1)}>重试</button>}
      </div>}
    </div>
    {interactive && <div className={s.panel}>
      <div className={s.controls}>
        <button type="button" disabled={!ready} onClick={() => player.current?.demo("paw")}><PawPrint size={16} />普通演示</button>
        <button type="button" disabled={!ready} onClick={() => player.current?.demo("head")}><Sparkles size={16} />连击演示</button>
        <button type="button" disabled={!ready} onClick={resetTrial}><RotateCcw size={15} />重新试打</button>
      </div>
      <div className={s.trial}>
        <textarea ref={textarea} aria-label="本地试打" placeholder="在这里试打…" rows={2} disabled={!ready}
          spellCheck={false} autoComplete="off" autoCorrect="off" autoCapitalize="off" translate="no"
          onInput={e => {
            const event = e.nativeEvent as InputEvent;
            const kind = input.current.input(event.inputType, event.isComposing);
            if (kind) player.current?.pulse(kind === "gentle");
          }}
          onCompositionStart={() => input.current.begin()}
          onCompositionEnd={e => {
            if (input.current.finish(Boolean(e.data))) player.current?.pulse(false);
          }} />
        <span aria-label="连击进度">{count} / 8</span>
      </div>
      <p>连续输入 8 次触发连击，停顿超过 2 秒重新计数。试打内容仅留在本页。</p>
    </div>}
  </div>;
}
