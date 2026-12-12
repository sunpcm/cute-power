import { durationMs, sample, smooth, trigger, type Sample } from "./motion";
import type { Theme } from "./validate";

type Context = CanvasRenderingContext2D;
export type Pictures = Map<string, ImageBitmap>;

function ellipse(c: Context, x: number, y: number, w: number, h: number, tilt = 0, stroke = false) {
  c.beginPath();
  c.ellipse(x, y, w / 2, h / 2, tilt, 0, Math.PI * 2);
  c.fill();
  if (stroke) c.stroke();
}

// Paths are in the same local coordinates as HeiziArtwork.swift.
function paw(c: Context, width: number) {
  c.scale(width, width);
  c.lineWidth = Math.max(0.55 / width, 0.045);
  c.fillStyle = "#f2b333";
  c.strokeStyle = "#241a14";
  for (const sign of [-1, 1]) {
    ellipse(c, sign * 0.255, -0.22, 0.2, 0.26, sign * 0.35, true);
    ellipse(c, sign * 0.095, -0.32, 0.17, 0.27, sign * 0.12, true);
  }
  const pad = new Path2D("M0 -.035 C-.11 -.125 -.225 -.06 -.24 .1 C-.26 .285 -.12 .42 0 .43 C.12 .42 .26 .285 .24 .1 C.225 -.06 .11 -.125 0 -.035Z");
  c.fill(pad);
  c.stroke(pad);
  c.fillStyle = "rgba(255,232,166,.45)";
  ellipse(c, -0.04, 0.1225, 0.09, 0.055);
}

function cat(c: Context, s: Sample, visible: number) {
  const r = Math.min(s.width * 0.23, s.height * 0.46);
  const blink = smooth(1 - Math.abs(s.phase - 0.56) / 0.065);
  const open = 1 - blink * 0.88;
  const bob = Math.sin(s.phase * Math.PI * 5) * r * 0.025 * visible;
  c.translate(s.width / 2 - r * 0.88 + (1 - visible) * r * 2.32,
    -s.height / 2 + r * 0.92 + (1 - visible) * r * 0.52 + bob);
  c.scale(r, r);
  const shape = new Path2D("M-.75 -.18 L-.67 -.94 -.17 -.56 Q0 -.64 .17 -.56 L.67 -.94 .75 -.18 C.87 .38 .58 .76 .2 .78 C.07 .73 -.07 .73 -.2 .78 C-.58 .76 -.87 .38 -.75 -.18Z");
  c.fillStyle = "#09080b";
  c.strokeStyle = "#facc6b";
  c.lineWidth = Math.max(0.7 / r, 0.055);
  c.fill(shape);
  c.stroke(shape);
  c.clip(shape);
  c.fillStyle = "rgba(209,77,79,.72)";
  c.fill(new Path2D("M-.55 -.55 L-.51 -.83 -.29 -.57Z M.29 -.57 L.51 -.83 .55 -.55Z"));
  for (const x of [-0.28, 0.28]) {
    const h = 0.08 + 0.11 * open;
    c.fillStyle = "#ffc93d";
    ellipse(c, x, 0.02, 0.29, h);
    if (open > 0.24) {
      c.fillStyle = "#09080b";
      ellipse(c, x, 0.02, 0.0725, h * 0.78);
    }
  }
  c.fillStyle = "#d14d4f";
  c.fill(new Path2D("M-.075 .3 L.075 .3 0 .39Z"));
  c.strokeStyle = "rgba(250,204,107,.8)";
  c.lineWidth = Math.max(0.55 / r, 0.025);
  c.stroke(new Path2D("M0 .39 C-.01 .48 -.08 .5 -.13 .49 M0 .39 C.01 .48 .08 .5 .13 .49"));
}

function draw(c: Context, s: Sample, pictures: Pictures) {
  if (s.scale <= 0 || s.opacity <= 0) return;
  const image = pictures.get(s.imageID);
  if (!image && s.layer.frames.length) return;
  c.save();
  c.lineJoin = c.lineCap = "round";
  c.translate(s.x, s.y);
  c.scale(s.scale, s.scale);
  c.globalAlpha = s.opacity;
  if (s.part === "head") {
    c.beginPath();
    c.rect(-s.width / 2, -s.height / 2, s.width, s.height);
    c.clip();
    const visible = Math.min(smooth(s.phase / 0.28), 1 - smooth((s.phase - 0.76) / 0.24));
    if (image) {
      c.translate((1 - visible) * s.width, (1 - visible) * s.height * 0.26);
      if (!s.layer.opacityKeyframes) c.globalAlpha *= visible;
    } else if (visible > 0) cat(c, s, visible);
  } else if (!image) paw(c, s.width);
  if (image) {
    const ratio = Math.min(s.width / image.width, s.height / image.height);
    const w = image.width * ratio, h = image.height * ratio;
    c.imageSmoothingQuality = "high";
    c.drawImage(image, -w / 2, -h / 2, w, h);
  }
  c.restore();
}

type Bounds = { left: number; right: number; top: number; bottom: number };
function bounds(): Bounds {
  return { left: Infinity, right: -Infinity, top: Infinity, bottom: -Infinity };
}
function include(box: Bounds, s: Sample, theme: Theme) {
  const isCat = s.part === "head" && !theme.images.has(s.imageID);
  const asset = theme.images.get(s.imageID);
  const ratio = asset ? Math.min(s.width / asset.width, s.height / asset.height) : 1;
  const w = (asset ? asset.width * ratio : s.width) * s.scale;
  const h = (asset ? asset.height * ratio : s.height) * s.scale;
  box.left = Math.min(box.left, s.x - w * (isCat ? -0.1 : 0.5));
  box.right = Math.max(box.right, s.x + w / 2);
  box.top = Math.min(box.top, s.y - h / 2);
  box.bottom = Math.max(box.bottom, s.y + h * (isCat ? 0.15 : 0.5));
}

// A sequence may have a fully transparent lead-in, hold or tail. Only
// exclude such frames when picking a still. Playback keeps all their holds.
export function blankFrames(pictures: Pictures) {
  const blank = new Set<string>();
  const canvas = document.createElement("canvas");
  canvas.width = canvas.height = 32;
  const ctx = canvas.getContext("2d", { willReadFrequently: true });
  if (!ctx) return blank;
  for (const [id, picture] of pictures) {
    ctx.clearRect(0, 0, 32, 32);
    ctx.drawImage(picture, 0, 0, 32, 32);
    const pixels = ctx.getImageData(0, 0, 32, 32).data;
    if (!pixels.some((x, i) => i % 4 === 3 && x)) blank.add(id);
  }
  return blank;
}

// Pick one real instant, never a collage of frames from different timestamps.
// A deterministic zero roll shows eligible rare layers in the poster only.
export function storyboard(theme: Theme, blank = new Set<string>()) {
  const pawEvent = trigger(theme, "paw", 0, false, () => 0);
  const headEvent = trigger(theme, "head", 0, false, () => 0);
  const headFirst = headEvent.layers.some(l => l.frames.length) ||
    (!pawEvent.layers.some(l => l.frames.length) && headEvent.layers.some(l => theme.images.has(l.id)));
  const candidates = headFirst ? [headEvent, pawEvent] : [pawEvent, headEvent];
  const stage = bounds();
  const card = bounds();
  let poster: Sample[] = [], selected = candidates[0];
  for (const event of candidates) {
    const times = new Set<number>();
    for (const l of event.layers) {
      const start = l.delay * 1000;
      for (let i = 0; i <= 48; i++) times.add(start + durationMs(l) * i / 49);
      for (const k of [...l.opacityKeyframes ?? [], ...l.scaleKeyframes ?? []]) {
        times.add(start + durationMs(l) * k.time);
      }
      let ms = start;
      for (const frame of l.frames) {
        times.add(ms + frame.holdMilliseconds / 2);
        ms += frame.holdMilliseconds;
      }
    }
    const choose = !poster.length;
    let best = 0;
    for (const time of times) {
      const shots = sample(theme, event, time);
      let score = 0;
      for (const s of shots) {
        if (!s.opacity || !s.scale || blank.has(s.imageID)) continue;
        include(stage, s, theme);
        if (choose) include(card, s, theme);
        const featured = s.layer.frames.length || s.layer.appearanceProbability < 1 ? 1.3 : 1;
        const reveal = s.part === "head" ? Math.min(smooth(s.phase / 0.28), smooth((1 - s.phase) / 0.24)) : 1;
        score += featured * reveal * s.opacity * s.scale * (1 - Math.abs(s.progress - 0.45) * 0.4);
      }
      if (choose && score > best) {
        poster = shots;
        selected = event;
        best = score;
      }
    }
  }
  const still = bounds();
  for (const s of poster) {
    if (s.opacity && s.scale && !blank.has(s.imageID)) include(still, s, theme);
  }
  return { poster, part: selected.part, stage, card, still };
}

export function paint(c: Context, samples: Sample[], box: Bounds, pictures: Pictures, interactive: boolean) {
  const { width, height } = c.canvas;
  c.setTransform(1, 0, 0, 1, 0, 0);
  c.clearRect(0, 0, width, height);
  if (!samples.length || !Number.isFinite(box.left)) return;
  const minSize = interactive ? 112 : 56;
  const scale = Math.min(width / Math.max(minSize, box.right - box.left),
    height / Math.max(minSize, box.bottom - box.top)) * (interactive ? 0.84 : 0.73);
  c.translate(width / 2, height / 2);
  c.scale(scale, scale);
  c.translate(-(box.left + box.right) / 2, -(box.top + box.bottom) / 2);
  for (const s of samples) draw(c, s, pictures);
}
