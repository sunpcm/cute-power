import { readFileSync } from "node:fs";
import { expect, test } from "vitest";
import { validateTheme } from "@/renderer/validate";
import { Rhythm, trigger, sample } from "@/renderer/motion";
import { storyboard } from "@/renderer/canvas";
import { TrialInput } from "@/renderer/trial";

const load = (name: string) => validateTheme(readFileSync("official/" + name + ".cutepower"));

test("组合中、上屏前后、延迟到达的 input 和取消候选均不重复计数", () => {
  const input = new TrialInput();
  const rhythm = new Rhythm();
  for (const commit of [true, false, true]) {
    const before = rhythm.count;
    input.begin();
    expect(input.input("insertText", true)).toBeUndefined();
    expect(input.input("insertFromComposition", false)).toBeUndefined();
    expect(input.input("insertCompositionText", false)).toBeUndefined();
    expect(input.input("deleteContentBackward", true)).toBeUndefined();
    if (input.finish(commit)) rhythm.pulse(500 + 150 * before, false);
    for (const kind of ["insertFromComposition", "insertCompositionText", "deleteCompositionText"]) {
      if (input.input(kind, false)) rhythm.pulse(600 + 150 * before, false);
    }
    expect(input.finish(true)).toBe(false);
    expect(rhythm.count).toBe(before + Number(commit));
  }
  expect(input.input("insertText", false)).toBe("text");
  expect(input.input("deleteContentBackward", false)).toBe("gentle");
  expect(input.input("insertFromPaste", false)).toBeUndefined();
});

test("普通输入合并、退格节流、连击一次、超过两秒重置", () => {
  const r = new Rhythm();
  expect(r.pulse(0, false)).toEqual(["paw"]);
  expect(r.pulse(34, false)).toEqual([]);
  expect(r.pulse(35, false)).toEqual(["paw"]);
  expect(r.pulse(100, true)).toEqual(["paw"]);
  expect(r.pulse(339, true)).toEqual([]);
  expect(r.pulse(340, true)).toEqual(["paw"]);
  expect(r.count).toBe(2);
  for (let i = 4; i < 9; i++) expect(r.pulse(i * 100, false)).toEqual(["paw"]);
  expect(r.pulse(900, false)).toEqual(["paw", "head"]);
  expect(r.pulse(2900, false)).toEqual(["paw"]);
  expect(r.count).toBe(8);
  r.pulse(4901, false);
  expect(r.count).toBe(1);
});

test("三帧跨 80 毫秒延迟，按 100/200/100 半开区间播放，全层共用轨道", () => {
  const theme = load("png-sequence");
  for (const born of [0, 987654321.25]) {
    const event = trigger(theme, "paw", born);
    const at = (t: number) => sample(theme, event, born + t)[0];
    const name = (t: number) => theme.images.get(at(t)?.imageID)?.name;
    expect([79.9, 80, 179.999, 180, 379.999, 380, 479.999, 480].map(name)).toEqual([
      undefined, "frame-10.png", "frame-10.png", "frame-2.png", "frame-2.png", "frame-1.png", "frame-1.png", undefined,
    ]);
    expect(event.end).toBe(born + 480);
    expect(at(280)).toMatchObject({ progress: 0.5, x: 45.75, y: -79.625 });
    expect(at(280).opacity).toBeCloseTo(0.825);
    expect(at(280).scale).toBeCloseTo(1.095);
  }
});

test("关键帧独立覆盖淡入淡出和缩放，位置缓动只影响路径", () => {
  const theme = load("keyframed-star");
  const event = trigger(theme, "paw", 0);
  expect(sample(theme, event, 124)).toEqual([]);
  expect(sample(theme, event, 125)[0]).toMatchObject({ opacity: 0, scale: 0.55 });
  expect(sample(theme, event, 300)[0].opacity).toBe(1);
  expect(sample(theme, event, 370)[0].scale).toBe(1.26);
  expect(sample(theme, event, 562.5)[0]).toMatchObject({ progress: 0.5, x: 45.75, y: -79.625 });
  expect(sample(theme, event, 1000)).toEqual([]);
});

test("随机只在触发时抽取，轻退格仅缩短静态 classic", () => {
  const t = load("doublePaw");
  expect(trigger(t, "paw", 0, false, () => 0.25).layers).toHaveLength(1);
  const hit = trigger(t, "paw", 0, false, () => 0.249);
  expect(sample(t, hit, 100)).toHaveLength(2);
  expect(sample(t, hit, 500)).toHaveLength(2);
  const classic = load("comboFirework");
  const gentle = trigger(classic, "paw", 0, true);
  expect(gentle.end).toBeCloseTo(420);
  expect(sample(classic, gentle, 120)[0]).toMatchObject({ opacity: 0.38, width: 13, scale: 1 });
  const sequence = load("png-sequence");
  sequence.layers.paw[0].effect = "classic";
  expect(trigger(sequence, "paw", 0, true).end).toBe(480);
});

test("封面取实际可见时刻，兼顾两秒延迟、低概率、序列与连击组", () => {
  const t = load("png-sequence");
  const l = t.layers.paw[0];
  l.delay = 2;
  l.appearanceProbability = 0.000001;
  const board = storyboard(t);
  expect(board.part).toBe("paw");
  expect(board.poster[0].opacity).toBeGreaterThan(0.8);
  expect(t.images.get(board.poster[0].imageID)?.name).toBe("frame-2.png");
  l.appearanceProbability = 0;
  expect(storyboard(t).part).toBe("head");
  const firework = storyboard(load("comboFirework"));
  expect(firework.part).toBe("head");
  expect(firework.poster).toHaveLength(4);
});

test("序列的透明长停留不会盖掉可见的 1 毫秒短帧", () => {
  const t = load("png-sequence");
  const frames = t.layers.paw[0].frames;
  [5000, 1, 3800].forEach((hold, i) => { frames[i].holdMilliseconds = hold; });
  const board = storyboard(t, new Set([frames[0].id, frames[2].id]));
  expect(board.poster[0].imageID).toBe(frames[1].id);
  expect(Number.isFinite(board.still.left)).toBe(true);
});
