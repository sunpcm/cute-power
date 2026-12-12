import { blankFrames, paint, storyboard, type Pictures } from "./canvas";
import { Rhythm, sample, trigger, type Trigger } from "./motion";
import { maxThemeBytes, validateTheme, type Part, type Theme } from "./validate";

export async function loadTheme(src: string | undefined, bytes: Uint8Array | undefined, signal: AbortSignal) {
  if (bytes) return validateTheme(bytes);
  if (!src) throw new Error("请先选择主题文件。");
  const url = new URL(src, location.origin);
  if (url.origin !== location.origin || !/^\/api\/themes\/[^/]+\/file$/.test(url.pathname)) {
    throw new Error("仅支持本站主题文件。");
  }
  const response = await fetch(url, { signal, mode: "same-origin", redirect: "error", cache: "no-store" });
  if (!response.ok || !response.body) throw new Error("主题暂不可用，请检查访问权限或版本。");
  const reader = response.body.getReader();
  const parts: Uint8Array[] = [];
  let total = 0;
  for (;;) {
    const { value, done } = await reader.read();
    if (done) break;
    total += value.byteLength;
    if (total > maxThemeBytes) {
      await reader.cancel();
      throw new Error("主题超过 32 MiB，无法预览。");
    }
    parts.push(value);
  }
  const data = new Uint8Array(total);
  let offset = 0;
  for (const part of parts) {
    data.set(part, offset);
    offset += part.length;
  }
  return validateTheme(data);
}

export async function decode(theme: Theme, pictures: Pictures, signal: AbortSignal, maxSide: number) {
  // Decode serially so large source bitmaps are not all expanded at once.
  for (const [id, asset] of theme.images) {
    signal.throwIfAborted();
    const source = new Blob([asset.bytes], { type: asset.mime });
    const image = await createImageBitmap(source);
    if (signal.aborted) {
      image.close();
      signal.throwIfAborted();
    }
    const longest = Math.max(image.width, image.height);
    if (longest <= maxSide) {
      pictures.set(id, image);
    } else {
      try {
        const ratio = maxSide / longest;
        const resized = await createImageBitmap(image, {
          resizeWidth: Math.max(1, Math.round(image.width * ratio)),
          resizeHeight: Math.max(1, Math.round(image.height * ratio)),
          resizeQuality: "high",
        });
        if (signal.aborted) resized.close();
        else pictures.set(id, resized);
      } finally {
        image.close();
      }
    }
  }
}

export function mountPlayer(canvas: HTMLCanvasElement, theme: Theme, pictures: Pictures,
  mode: "interactive" | "cover" | "card", updateCount: (count: number) => void) {
  const c = canvas.getContext("2d");
  if (!c) throw new Error("浏览器无法使用画布。");
  const interactive = mode === "interactive";
  const board = storyboard(theme, blankFrames(pictures));
  let rhythm = new Rhythm();
  let events: Trigger[] = [];
  let raf = 0, reset = 0, idle = true;

  function render(now: number) {
    events = events.filter(e => e.end > now);
    const samples = idle ? board.poster : events.flatMap(e => sample(theme, e, now));
    // Do not flash an empty card while a delayed layer is waiting to start.
    const visible = !interactive && !samples.some(s => s.opacity * s.scale > 0) ? board.poster : samples;
    const box = interactive ? board.stage : visible === board.poster ? board.still : board.card;
    paint(c!, visible, box, pictures, interactive);
  }
  function frame() {
    render(performance.now());
    raf = events.length ? requestAnimationFrame(frame) : 0;
    if (!raf && !interactive) showPoster();
  }
  function play(parts: Part[], now: number, gentle = false) {
    idle = false;
    for (const part of parts) {
      const next = trigger(theme, part, now, gentle, interactive ? Math.random : () => 0);
      if (!next.layers.length) continue;
      events.push(next);
      if (events.filter(e => e.part === part).length > 32) {
        events.splice(events.findIndex(e => e.part === part), 1);
      }
    }
    if (!raf) frame();
  }
  function showPoster() {
    cancelAnimationFrame(raf);
    raf = 0;
    events = [];
    idle = true;
    render(performance.now());
  }
  function resize() {
    const dpr = Math.min(3, window.devicePixelRatio || 1);
    canvas.width = Math.max(1, Math.round(canvas.clientWidth * dpr));
    canvas.height = Math.max(1, Math.round(canvas.clientHeight * dpr));
    render(performance.now());
  }
  function hover() {
    if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) return;
    events = [];
    play([board.part], performance.now());
  }
  const observer = new ResizeObserver(resize);
  observer.observe(canvas);
  resize();
  const target = canvas.closest("a") ?? canvas;
  if (mode === "card") {
    target.addEventListener("pointerenter", hover);
    target.addEventListener("pointerleave", showPoster);
    target.addEventListener("focus", hover);
    target.addEventListener("blur", showPoster);
  }

  return {
    empty: board.poster.length === 0,
    demo(part: Part) {
      events = [];
      play([part], performance.now());
    },
    pulse(gentle: boolean) {
      const now = performance.now();
      const parts = rhythm.pulse(now, gentle);
      if (!parts.length) return;
      play(parts, now, gentle);
      if (!gentle) {
        updateCount(rhythm.count);
        window.clearTimeout(reset);
        reset = window.setTimeout(() => updateCount(0), 2001);
      }
    },
    reset() {
      window.clearTimeout(reset);
      rhythm = new Rhythm();
      updateCount(0);
      showPoster();
    },
    dispose() {
      cancelAnimationFrame(raf);
      window.clearTimeout(reset);
      observer.disconnect();
      target.removeEventListener("pointerenter", hover);
      target.removeEventListener("pointerleave", showPoster);
      target.removeEventListener("focus", hover);
      target.removeEventListener("blur", showPoster);
    },
  };
}
