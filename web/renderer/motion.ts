import type { Layer, Part, Theme, Track } from "./validate";

export type Trigger = {
  part: Part;
  born: number;
  gentle: boolean;
  layers: Layer[];
  end: number;
};
export type Sample = {
  part: Part;
  layer: Layer;
  imageID: string;
  x: number;
  y: number;
  width: number;
  height: number;
  opacity: number;
  scale: number;
  progress: number;
  phase: number;
};

// Monotonic milliseconds throughout, including absolute frame boundaries.
// The world origin is the trial caret, with a positive y axis pointing down.
export function durationMs(layer: Layer, gentle = false) {
  if (layer.frames.length) return layer.frames.reduce((ms, f) => ms + f.holdMilliseconds, 0);
  return layer.duration * 1000 * (gentle && layer.effect === "classic" ? 0.42 / 0.62 : 1);
}

export function trigger(theme: Theme, part: Part, born: number, gentle = false, roll = Math.random): Trigger {
  gentle = gentle && part === "paw";
  const layers = theme.layers[part].filter(l => l.appearanceProbability === 1 ||
    (l.appearanceProbability > 0 && roll() < l.appearanceProbability));
  const end = Math.max(born, ...layers.map(l => born + l.delay * 1000 + durationMs(l, gentle)));
  return { part, born, gentle, layers, end };
}

export class Rhythm {
  count = 0;
  last = -Infinity;
  private backspace = -Infinity;

  pulse(now: number, gentle: boolean): Part[] {
    if (gentle) {
      if (now - this.backspace < 240) return [];
      this.backspace = now;
      return ["paw"];
    }
    if (now - this.last < 35) return [];
    if (now - this.last > 2000) this.count = 0;
    this.last = now;
    const peek = this.count === 7;
    this.count = Math.min(8, this.count + 1);
    return peek ? ["paw", "head"] : ["paw"];
  }
}

export function smooth(t: number) {
  const x = Math.min(1, Math.max(0, t));
  return x * x * (3 - 2 * x);
}

function keyframed(track: Track, t: number) {
  for (let i = 1; i < track.length; i++) {
    const a = track[i - 1], b = track[i];
    if (t === b.time) return b.value;
    if (t < b.time) return a.value + (b.value - a.value) * ((t - a.time) / (b.time - a.time));
  }
  return track[track.length - 1].value;
}

function offset(layer: Layer, t: number) {
  const { start, control, end } = layer.path;
  const u = layer.positionEasing === "easeIn" ? t * t
    : layer.positionEasing === "easeOut" ? t * (2 - t)
    : layer.positionEasing === "easeInOut" ? (t < 0.5 ? 2 * t * t : 1 - 2 * (1 - t) ** 2)
    : t;
  const at = (axis: "x" | "y") => (1 - u) ** 2 * start[axis] +
    2 * u * (1 - u) * control[axis] + u * u * end[axis];
  return { x: at("x"), y: at("y") };
}

function scaleAt(layer: Layer, t: number, age: number, paw: boolean) {
  if (layer.scaleKeyframes) return keyframed(layer.scaleKeyframes, t);
  if (layer.effect === "classic" && paw) return 1 - 0.12 * (1 - Math.min(1, age / 120)) ** 3;
  if (layer.effect !== "pop") return 1;
  if (t < 0.18) return 0.48 + smooth(t / 0.18) * 0.7;
  if (t < 0.32) return 1.18 - smooth((t - 0.18) / 0.14) * 0.18;
  return 1 - smooth((t - 0.78) / 0.22) * 0.38;
}

function alphaAt(layer: Layer, t: number, age: number, paw: boolean, gentle: boolean) {
  const classic = layer.effect === "classic";
  const attenuation = gentle ? (classic ? 0.38 / 0.82 : 0.55) : 1;
  if (layer.opacityKeyframes) return keyframed(layer.opacityKeyframes, t) * attenuation;
  if (classic) return paw
    ? (gentle ? 0.38 : 0.82) * Math.min(1, (1 - t) / 0.42)
    : Math.min(1, age / 180, (1 - t) / 0.12);
  const enter = layer.effect === "pop" ? 0.08 : layer.fadeInFraction;
  const exit = layer.effect === "pop" ? 0.12 : layer.fadeOutFraction;
  return Math.min(enter ? smooth(t / enter) : 1, exit ? smooth((1 - t) / exit) : 1) * attenuation;
}

export function sample(theme: Theme, event: Trigger, now: number): Sample[] {
  const { part, born, gentle } = event;
  const paw = part === "paw";
  const samples: Sample[] = [];
  for (const layer of event.layers) {
    const start = born + layer.delay * 1000;
    const duration = durationMs(layer, gentle);
    if (now < start || now >= start + duration) continue;
    const age = now - start;
    const progress = Math.min(1, age / duration);
    let imageID = layer.id;
    let elapsed = 0;
    for (const frame of layer.frames) {
      elapsed += frame.holdMilliseconds;
      if (now < start + elapsed) {
        imageID = frame.id;
        break;
      }
    }
    const move = offset(layer, progress);
    const scale = scaleAt(layer, progress, age, paw);
    const opacity = alphaAt(layer, progress, age, paw, gentle);
    const width = layer.size * (gentle ? 13 / 19 : 1);
    const height = paw ? width : width * 60 / 96;
    const anchor = paw ? width : theme.layers.paw[0].size;
    const baseY = -Math.max(gentle ? 6 : 12, anchor / 2 + 2) - (paw ? 0 : 6 + height / 2);
    // Fit the view to the art, retaining the desktop's caret-safe lower edge.
    const safeScale = layer.scaleKeyframes ? scale : Math.max(1, scale);
    const y = Math.min(baseY + move.y, baseY + (1 - safeScale) * height / 2);
    const x = (paw ? 0 : 20 - width / 2) + move.x;
    samples.push({ part, layer, imageID, x, y, width, height, scale, opacity, progress,
      phase: paw || layer.effect === "classic" ? progress : 0.7 });
  }
  return samples;
}
