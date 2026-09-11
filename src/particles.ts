import * as vscode from 'vscode';

/**
 * 装饰器附件的可用 CSS 字段。
 *
 * 官方 d.ts 只声明了其中一部分，这里按 VS Code 打包产物里的真实实现补齐。
 * 附件（before / after）的样式由 workbench 的
 * `getCSSTextForModelDecorationContentClassName` 拼出来，它写入的字段恰好是：
 *
 *   - collectBorderSettingsCSSText：border / borderColor / borderRadius /
 *     borderSpacing / borderStyle / borderWidth（写了任何一个都会额外补 box-sizing:border-box）
 *   - contentIconPath / contentText
 *   - verticalAlign / fontStyle / fontWeight / fontSize / fontFamily / textDecoration /
 *     color / opacity / backgroundColor / margin / padding
 *   - width + height（两者同时给定时额外补一条 display:inline-block）
 *
 * 也就是说 fontSize / opacity / verticalAlign 这些都是**官方通道**，不必绕路注入。
 * 两个坑记在这里：
 *
 *   1. 除了 contentText，其余字段底层只写入字符串值（`typeof value === 'string'`），
 *      传数字会被静默丢弃，所以 opacity 要写成 '0.42' 这样的字符串。
 *   2. contentText 只取首行（`match(/^.*$/m)[0]`），并对 `\` 与 `'` 做转义，
 *      所以不能塞多行内容，也不要用单引号。
 */
export interface AttachmentOptions extends vscode.ThemableDecorationAttachmentRenderOptions {
  borderRadius?: string;
  /**
   * 注意：底层 collectCSSText 只会写入字符串值（`typeof value === 'string'`），
   * 传数字会被静默丢弃，所以这里必须是字符串，例如 '0.42'。
   */
  opacity?: string;
  letterSpacing?: string;
  verticalAlign?: string;
  padding?: string;
  /** 同理，必须带单位，例如 '8px' */
  fontSize?: string;
  fontFamily?: string;
}

export type ColorMode = 'code' | 'colorful' | 'rainbow' | 'fixed';

/** 单颗粒子的形状：圆点走 box-shadow，爱心走字形 */
export type ShapeName = 'dot' | 'heart';

/**
 * 用户可配置的形状策略。
 * auto 表示跟随风格预设（预设自己决定圆点还是爱心）；mix 是「圆点 + 爱心」混合。
 */
export type ShapeMode = 'auto' | 'dot' | 'heart' | 'mix';

export const SHAPE_MODES: ShapeMode[] = ['auto', 'dot', 'heart', 'mix'];

export type PresetName = 'particles' | 'fireworks' | 'flames' | 'magic' | 'hearts';

export const PRESET_NAMES: PresetName[] = ['particles', 'fireworks', 'flames', 'magic', 'hearts'];

/**
 * 爱心字形（U+2661 空心 / U+2665 实心）后面跟一个 VS15 变体选择符：不加的话
 * macOS / Windows 有可能把它当 emoji 渲染成固定的彩色图案，那样我们设的 color 就被无视了。
 */
const HOLLOW_HEART = '\u2661\uFE0E';
const SOLID_HEART = '\u2665\uFE0E';

/** 混合形状里爱心的占比 */
const MIX_HEART_RATIO = 0.45;
/** 爱心默认的实心占比：实心 ♥ 更抢眼、也更挡字，所以让空心 ♡ 占多数 */
export const HEART_SOLID_RATIO = 0.3;
/**
 * 爱心可读的最小字号(px)。小于这个尺寸时 ♥ 会糊成一个方点、♡ 的描边也细到看不见，
 * 所以「把任意风格改成爱心」时要把尺寸抬到这条线以上，否则改了个寂寞。
 * 6px 是实测出来的：再小一档空心 ♡ 的笔画就不到 1px 了（Retina 上还能看见，1x 屏开始糊）。
 */
const HEART_MIN_SIZE = 6;
/**
 * 尺寸不足下限时的随机跨度(px)。不用「一刀切到 HEART_MIN_SIZE」是为了保住大小参差：
 * 小尺寸风格（比如 magic 的 1~3px）被强制成爱心时，整簇都一样大反而呆板。
 */
const HEART_MIN_SPAN = 2;
/** 爱心的最大倾角(度)与量化步长：让每颗心姿态不同，量化是为了少生成几个 CSS 类 */
const HEART_TILT = 18;
const TILT_STEP = 6;

export interface ParticlePreset {
  /** 每次输入的粒子数区间 */
  count: [number, number];
  /** 粒子尺寸区间(px)：圆点是直径，爱心是字号（约等于心形高度） */
  size: [number, number];
  /** 水平初速度区间(px/帧，60fps 基准) */
  vx: [number, number];
  /** 垂直初速度区间(px/帧，60fps 基准)，负值向上 */
  vy: [number, number];
  /** 重力加速度(px/帧²) */
  gravity: number;
  /** 每帧透明度衰减系数 */
  decay: number;
  /** 随机彩虹色概率(0~1)，用于在代码取色基础上混入随机色 */
  rainbow?: number;
  /** 原地的爆闪粒子数量 */
  flash?: number;
  /** 该风格默认的形状；'mix' 表示圆点与爱心混着出。缺省 dot */
  shape?: ShapeName | 'mix';
  /** 爱心里的实心占比，缺省 HEART_SOLID_RATIO */
  solid?: number;
}

/**
 * 五种风格。
 *
 * particles 的数值与 POWERMODE 原版（sqlsec 的 activate-power-mode）一一对应：
 * count 5~15、size 2~3、vx -1~1、vy -3.5~-1.5、gravity 0.075、alpha *= 0.96。
 * 原版默认是方块 + 取前景色，这里同样保留「小方块」的手感（圆点是它的柔化版），
 * 颜色则交给 powermode.colorMode 决定。
 */
export const PRESETS: Record<PresetName, ParticlePreset> = {
  particles: {
    count: [5, 15],
    size: [2, 3],
    vx: [-1, 1],
    vy: [-3.5, -1.5],
    gravity: 0.075,
    decay: 0.96,
    shape: 'dot',
  },
  fireworks: {
    count: [26, 52],
    size: [2, 4],
    vx: [-3.5, 3.5],
    vy: [-4.5, 1],
    gravity: 0.1,
    decay: 0.945,
    flash: 3,
    shape: 'dot',
  },
  flames: {
    count: [10, 22],
    size: [2, 5],
    vx: [-1, 1],
    vy: [-4.5, -1.5],
    gravity: -0.02,
    decay: 0.95,
    rainbow: 0.15,
    shape: 'dot',
  },
  magic: {
    count: [8, 16],
    size: [1, 3],
    vx: [-1.5, 1.5],
    vy: [-2.5, -0.5],
    gravity: 0.02,
    decay: 0.93,
    rainbow: 0.35,
    shape: 'dot',
  },
  /**
   * 爱心：取代原来的 explosion。原来的爆裂是 45~90 颗、直径最大 5px、另加 8 颗
   * 贴在光标上的爆闪，一簇糊在字上，既不好看也挡字。这里改成：
   *   - 数量砍到 5~11，尺寸 6~10px，但**没有**爆闪粒子；
   *   - 以空心 ♡ 为主（实心只占三成），心形内部是透的——实测 80px 下 ♡ 的墨量只占
   *     中心区域的 9.8%，♥ 是 32.2%，也就是说压在字上时文字仍然读得清；
   *   - 只向上飘、几乎不受重力，像一小串气泡浮起来，半秒内就离开正文行。
   */
  hearts: {
    count: [5, 11],
    size: [6, 10],
    vx: [-1.2, 1.2],
    vy: [-3.2, -1.2],
    gravity: -0.008,
    decay: 0.952,
    rainbow: 0.2,
    shape: 'heart',
    solid: 0.3,
  },
};

export interface Particle {
  /** 所属文档 */
  uri: string;
  /** 锚定的文档字符偏移（特效从这里迸发） */
  offset: number;
  /** 相对锚点的像素偏移 */
  x: number;
  y: number;
  /** 速度 */
  vx: number;
  vy: number;
  /** 重力 / 衰减，逐粒子保存以便不同风格同时存在 */
  gravity: number;
  decay: number;
  alpha: number;
  size: number;
  color: string;
  /** 形状：圆点用 box-shadow 画，爱心用字形 */
  shape: ShapeName;
  /** 爱心是否实心（♥ / ♡）；圆点恒为 false */
  solid: boolean;
  /** 爱心倾角(度)，0 表示摆正；圆点恒为 0 */
  tilt: number;
  /** 原地爆闪粒子（不移动） */
  fixed?: boolean;
  /**
   * 渲染期的装饰器配置对象，逐粒子复用同一个实例。
   * 原先每帧要为每个粒子重建 options / renderOptions / before 三个对象，连按删除时
   * 200 粒子 × 30fps ≈ 1.8 万个对象/秒，是可见的 GC 压力来源。这里由扩展侧在首次
   * 渲染时填充，之后每帧只改 CSS 字符串，不再重新分配。
   *
   * head / tail 是形状相关的常量片段：head 是定位之前的部分，tail 是之后的部分，
   * 每帧只往两者中间填 left/top，省掉逐帧重新拼形状与颜色的开销。
   */
  renderCache?: {
    options: vscode.DecorationOptions;
    before: AttachmentOptions;
    head: string;
    tail: string;
  };
}

export function randomFloat(min: number, max: number): number {
  return Math.random() * (max - min) + min;
}

export function randomInt(min: number, max: number): number {
  return Math.floor(randomFloat(min, max + 1));
}

export function randomPick<T>(list: readonly T[]): T {
  return list[Math.floor(Math.random() * list.length)];
}

/** 随机彩虹色（HSLA 字符串）：每颗粒子各自独立取色相，最花 */
export function randomColor(): string {
  const hue = randomFloat(0, 360);
  return `hsla(${hue.toFixed(0)}, 100%, ${randomFloat(55, 75).toFixed(0)}%, 1)`;
}

/**
 * 多彩色系（对应 POWERMODE 原版的 colorful 模式）。
 *
 * 和 rainbow 的区别在于「一次迸发一个色系」：先随机一个基础色相，簇内每颗粒子只在
 * ±10° 内微扰、亮度在 50%~80% 之间浮动。这样一簇粒子看起来是一朵同色系的花火，
 * 而不是一把打翻的调色盘——原版就是这么写的（`hsla(c(t-10,t+10), 100%, c(50,80)%, 1)`）。
 *
 * 返回的是一个取色函数，每次按键调用一次，由它闭包住本次的基础色相。
 */
export function colorfulPalette(): () => string {
  const base = randomFloat(0, 360);
  return () =>
    `hsla(${randomFloat(base - 10, base + 10).toFixed(0)}, 100%, ${randomFloat(
      50,
      80
    ).toFixed(0)}%, 1)`;
}

export interface BurstContext {
  uri: string;
  offset: number;
  multiplier: number;
  /**
   * 逐粒子取色函数，由调用方按颜色模式给出（固定 / 彩虹 / 多彩色系 / 语法高亮色）。
   * 之所以改成函数而不是「一个基础色 + 一个彩虹概率」：多彩模式需要按整簇共享一个
   * 基础色相，色相本身得在生成粒子时才定，交给调用方包一层闭包最省事。
   */
  nextColor: () => string;
  /** 本风格最终生效的形状，'mix' 表示圆点与爱心混着出 */
  shape: ShapeName | 'mix';
  /** 爱心中实心的占比 */
  solidRatio: number;
  /**
   * 单次迸发粒子数的缩放系数（缺省 1）。长按降载时用它把迸发规模整体砍半——
   * 在生成前缩放，比「先生成再裁掉」少一次分配和一轮随机数开销。
   */
  countScale?: number;
}

/**
 * 把「风格自带的形状」和「用户配置的形状策略」合成本次迸发真正使用的形状。
 * auto 时跟随风格；否则以用户配置为准，实心比例统一走默认值。
 */
export function resolveShape(
  preset: ParticlePreset,
  mode: ShapeMode
): { shape: ShapeName | 'mix'; solidRatio: number } {
  if (mode === 'auto') {
    return { shape: preset.shape ?? 'dot', solidRatio: preset.solid ?? HEART_SOLID_RATIO };
  }
  return { shape: mode, solidRatio: HEART_SOLID_RATIO };
}

/** 在锚点处生成一次迸发 */
export function spawnBurst(preset: ParticlePreset, ctx: BurstContext): Particle[] {
  const scale = ctx.countScale ?? 1;
  const count = Math.max(
    1,
    Math.round(randomInt(preset.count[0], preset.count[1]) * ctx.multiplier * scale)
  );
  const result: Particle[] = [];
  for (let i = 0; i < count; i++) {
    result.push(makeParticle(preset, ctx));
  }
  const flash = Math.round((preset.flash ?? 0) * scale);
  for (let i = 0; i < flash; i++) {
    const p = makeParticle(preset, ctx);
    p.fixed = true;
    p.x = randomFloat(-4, 4);
    p.y = randomFloat(-4, 2);
    p.size = randomFloat(preset.size[0], preset.size[1] + 2);
    // 爆闪是「压在插入符上的一团」，透明度压低一档，免得把正在打的字糊掉
    p.alpha = 0.45;
    p.decay = Math.min(p.decay, 0.88);
    result.push(p);
  }
  return result;
}

function makeParticle(preset: ParticlePreset, ctx: BurstContext): Particle {
  const shape = pickShape(ctx.shape);
  const base = randomFloat(preset.size[0], preset.size[1]);
  // 爱心要够大才看得出是心形：「把别的风格改成爱心」时把不足下限的尺寸抬上来，
  // 抬的时候保留一点随机（6~8px），免得整簇爱心大小完全一样。
  const size =
    shape !== 'heart' || base >= HEART_MIN_SIZE
      ? base
      : HEART_MIN_SIZE + randomFloat(0, HEART_MIN_SPAN);
  return {
    uri: ctx.uri,
    offset: ctx.offset,
    x: randomFloat(-2, 2),
    y: 0,
    vx: randomFloat(preset.vx[0], preset.vx[1]),
    vy: randomFloat(preset.vy[0], preset.vy[1]),
    gravity: preset.gravity,
    decay: Math.min(0.995, preset.decay + randomFloat(-0.005, 0.005)),
    alpha: 1,
    size,
    color: ctx.nextColor(),
    shape,
    solid: shape === 'heart' && Math.random() < ctx.solidRatio,
    tilt:
      shape === 'heart'
        ? Math.round(randomFloat(-HEART_TILT, HEART_TILT) / TILT_STEP) * TILT_STEP
        : 0,
  };
}

function pickShape(shape: ShapeName | 'mix'): ShapeName {
  if (shape !== 'mix') {
    return shape;
  }
  return Math.random() < MIX_HEART_RATIO ? 'heart' : 'dot';
}

export const HEART_GLYPHS = { hollow: HOLLOW_HEART, solid: SOLID_HEART };
