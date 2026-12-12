import { inspectImage, type Asset } from "./image";

export type Part = "paw" | "head";
export type Point = { x: number; y: number };
export type Track = { time: number; value: number }[];
export type Layer = {
  id: string;
  size: number;
  duration: number;
  delay: number;
  effect: "classic" | "pop" | "fade";
  appearanceProbability: number;
  fadeInFraction: number;
  fadeOutFraction: number;
  path: { start: Point; control: Point; end: Point };
  positionEasing: "linear" | "easeIn" | "easeOut" | "easeInOut";
  opacityKeyframes?: Track;
  scaleKeyframes?: Track;
  frames: { id: string; holdMilliseconds: number }[];
};
export type Theme = {
  version: number;
  layers: Record<Part, Layer[]>;
  images: Map<string, Asset>;
};

export const maxThemeBytes = 32 * 1024 * 1024;
const parts = ["paw", "head"] as const;
type Fields = Record<string, unknown>;

function check(valid: unknown, message: string): asserts valid {
  if (!valid) throw new Error(message);
}

function object(value: unknown, fields: string): Fields {
  check(value && typeof value === "object" && !Array.isArray(value), "主题缺少必要的对象。");
  const allowed = fields.split(" ");
  check(Object.keys(value).every(k => allowed.includes(k)), "主题含有未支持的字段，请使用客户端重新导出。");
  return value as Fields;
}

function array(value: unknown, min: number, max: number, name: string): unknown[] {
  check(Array.isArray(value) && value.length >= min && value.length <= max, name + "数量不正确。");
  return value;
}

function num(value: unknown, low: number, high: number, name: string): number {
  check(typeof value === "number" && value >= low && value <= high, name + "缺失或超出允许范围。");
  return value;
}

function choice<T extends string>(value: unknown, options: readonly T[], name: string): T {
  check(typeof value === "string" && options.includes(value as T), name + "无效。");
  return value as T;
}

function uuid(value: unknown): string {
  check(typeof value === "string" &&
    /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value), "图层或图片标识不是 UUID。");
  return value.toUpperCase();
}

// Foundation and JSON.parse can pick different values for repeated keys.
// Check keys (including escaped spellings) before either runtime uses the data.
// JSON.parse is still responsible for the JSON grammar.
function parseDocument(input: Uint8Array): unknown {
  check(input instanceof Uint8Array && input.length > 0 && input.length <= maxThemeBytes,
    "请选择非空且不超过 32 MiB 的主题文件。");
  try {
    const text = new TextDecoder("utf-8", { fatal: true }).decode(input);
    const stack: Set<string>[] = [];
    let entries = 0;
    for (let i = 0; i < text.length; i++) {
      const c = text[i];
      if (c === '"') {
        const start = i;
        while (++i < text.length && text[i] !== '"') {
          if (text[i] === "\\") i++;
        }
        const end = i + 1;
        while (/\s/.test(text[i + 1] ?? "")) i++;
        if (text[i + 1] === ":") {
          if (end - start > 160) throw new Error();
          const key = JSON.parse(text.slice(start, end));
          const keys = stack[stack.length - 1];
          if (!keys || keys.has(key)) throw new Error();
          keys.add(key);
        }
      } else if (c === "{" || c === "[") {
        if (stack.length >= 12) throw new Error();
        stack.push(new Set());
      } else if (c === "}" || c === "]") {
        stack.pop();
      } else if (c === "," && ++entries > 12000) {
        throw new Error();
      }
    }
    return JSON.parse(text);
  } catch {
    throw new Error("主题须为有效 UTF-8 JSON，不能含重复字段或过深嵌套。");
  }
}

function point(value: unknown): Point {
  const p = object(value, "x y");
  return { x: num(p.x, -160, 160, "横坐标"), y: num(p.y, -160, 160, "纵坐标") };
}

function track(value: unknown, max: number): Track | undefined {
  if (value === undefined) return;
  const keys = array(value, 4, 4, "关键帧").map(item => {
    const k = object(item, "time value");
    return { time: num(k.time, 0, 1, "关键帧时间"), value: num(k.value, 0, max, "关键帧数值") };
  });
  check(keys[0].time === 0 && keys[3].time === 1 && keys.every((k, i) => !i || keys[i - 1].time < k.time),
    "四个关键帧时间必须从 0 严格递增至 1。");
  return keys;
}

function legacy(settings: Fields, part: Part) {
  const zero = { x: 0, y: 0 };
  return {
    id: "C0DEC0DE-0000-4000-8000-00000000000" + (part === "paw" ? "1" : "2"),
    size: settings[part + "Size"], duration: settings[part + "Duration"],
    delay: 0, effect: "classic", path: { start: zero, control: zero, end: zero },
  };
}

function parseLayer(value: unknown, part: Part, version: number): Layer {
  const l = object(value, "id size duration delay path effect appearanceProbability fadeInFraction fadeOutFraction opacityKeyframes scaleKeyframes positionEasing frames");
  const path = object(l.path, "start control end");
  const paw = part === "paw";
  const fraction = (v: unknown, fallback: number) => v === undefined ? fallback : num(v, 0, 1, "概率或淡入淡出比例");
  const fadeInFraction = fraction(l.fadeInFraction, 0.22);
  const fadeOutFraction = fraction(l.fadeOutFraction, 0.32);
  check(fadeInFraction + fadeOutFraction <= 1 + Number.EPSILON, "淡入与淡出比例之和不能超过 1。");
  const frames = l.frames === undefined ? [] : array(l.frames, 0, 32, "序列帧").map(item => {
    const f = object(item, "id holdMilliseconds");
    const holdMilliseconds = num(f.holdMilliseconds, 1, 5000, "帧停留时间");
    check(Number.isInteger(holdMilliseconds), "帧停留时间须为整数毫秒。");
    return { id: uuid(f.id), holdMilliseconds };
  });
  check(!frames.length || (frames.length >= 2 && version === 4), "序列帧需使用 v4 格式，每层 2 至 32 帧。");
  const positionEasing = l.positionEasing === undefined ? "linear" :
    choice(l.positionEasing, ["linear", "easeIn", "easeOut", "easeInOut"] as const, "位置缓动");
  check(version >= 3 || (l.opacityKeyframes === undefined && l.scaleKeyframes === undefined && positionEasing === "linear"),
    "自定义关键帧和非线性位置缓动需使用 v3 或更新格式。");
  return {
    id: uuid(l.id),
    size: num(l.size, paw ? 8 : 40, paw ? 64 : 160, "图层尺寸"),
    duration: num(l.duration, paw ? 0.2 : 0.6, paw ? 2 : 5, "图层时长"),
    delay: num(l.delay, 0, 2, "图层延迟"),
    effect: choice(l.effect, ["classic", "pop", "fade"] as const, "图层效果"),
    appearanceProbability: fraction(l.appearanceProbability, 1),
    fadeInFraction, fadeOutFraction, positionEasing, frames,
    path: { start: point(path.start), control: point(path.control), end: point(path.end) },
    opacityKeyframes: track(l.opacityKeyframes, 1),
    scaleKeyframes: track(l.scaleKeyframes, 2),
  };
}

function displayName(name: unknown) {
  check(typeof name === "string" && name.length > 0 && name.length <= 4096 && name.trim() &&
    !/[\/\\\x00-\x1f\x7f\ud800-\udfff]/u.test(name) && name !== "." && name !== "..", "图片名称无效。");
  if (name.length > 255) {
    const segments = new Intl.Segmenter().segment(name);
    check(Array.from(segments).length <= 255, "图片名称过长。");
  }
  return name;
}

export function validateTheme(input: Uint8Array): Theme {
  const doc = object(parseDocument(input), "format version settings images");
  check(doc.format === "cute-power-motion-theme", "请使用 .cutepower 主题文件，不能导入客户端状态文件。");
  const version = num(doc.version, 1, 4, "主题版本");
  check(Number.isInteger(version), "主题版本须为 1 至 4 的整数。");
  const settings = object(doc.settings, version === 1 ? "pawSize headSize pawDuration headDuration" : "layers");
  const groups = version === 1 ? undefined : object(settings.layers, "paw head");
  function group(part: Part) {
    const raw = groups ? array(groups[part], 1, 8, "每组图层") : [legacy(settings, part)];
    return raw.map(item => parseLayer(item, part, version));
  }
  const layers = { paw: group("paw"), head: group("head") };
  const ids = new Set<string>();
  const expected = new Map<string, Layer>();
  for (const layer of [...layers.paw, ...layers.head]) {
    for (const { id } of [layer, ...layer.frames]) {
      check(!ids.has(id), "图层和帧的标识不可重复。");
      ids.add(id);
    }
    for (const { id } of layer.frames.length ? layer.frames : [layer]) expected.set(id, layer);
  }

  const images = new Map<string, Asset>();
  const dimensions = new Map<string, string>();
  let bytes = 0, sequencePixels = 0, totalPixels = 0;
  for (const item of array(doc.images, 0, expected.size, "图片")) {
    const image = object(item, version === 1 ? "part name data" : "layerID name data");
    const id = version === 1 ? layers[choice(image.part, parts, "图片分组")][0].id : uuid(image.layerID);
    const layer = expected.get(id);
    check(layer && !images.has(id), "图片标识重复或没有对应的图层或帧。");
    const name = displayName(image.name);
    const asset = inspectImage(name, image.data, layer.frames.length > 0);
    bytes += asset.bytes.length;
    check(bytes <= 20 * 1024 * 1024, "图片合计不可超过 20 MiB。");
    totalPixels += asset.width * asset.height;
    check(totalPixels <= 48 * 1024 * 1024, "主题图片总像素超出网页预览上限。");
    if (layer.frames.length) {
      sequencePixels += asset.width * asset.height;
      check(sequencePixels <= 32 * 1024 * 1024, "主题序列帧累计像素超出上限。");
      const size = asset.width + "x" + asset.height;
      check(!dimensions.has(layer.id) || dimensions.get(layer.id) === size, "同一层的序列帧尺寸必须一致。");
      dimensions.set(layer.id, size);
    }
    images.set(id, asset);
  }
  for (const [id, layer] of expected) {
    check(!layer.frames.length || images.has(id), "序列帧图片缺失。");
  }
  return { version, layers, images };
}
