import { readFileSync, readdirSync } from "node:fs";
import sharp from "sharp";
import { expect, test } from "vitest";
import { validateTheme } from "@/renderer/validate";
import { storyboard } from "@/renderer/canvas";
import { sample, trigger } from "@/renderer/motion";

function file(name: string) { return readFileSync("official/" + name); }
function raw(name = "png-sequence") { return JSON.parse(file(name + ".cutepower").toString()); }
function parse(data: unknown) { return validateTheme(Buffer.from(JSON.stringify(data))); }

test("官方目录完整、六份原始文件逐字节一致，每个主题两组都能播放", () => {
  const entries: {file:string;title:string;tags:string[];description:string;featured:boolean}[] =
    JSON.parse(file("catalog.json").toString());
  expect(entries).toHaveLength(12);
  expect(entries.map(e => e.file).sort()).toEqual(readdirSync("official").filter(n => n.endsWith(".cutepower")).sort());
  for (const item of entries) {
    expect(item.file).toMatch(/^[a-zA-Z0-9-]+\.cutepower$/);
    expect(item.title && item.description && item.tags.length).toBeTruthy();
    expect(typeof item.featured).toBe("boolean");
    const data = file(item.file);
    if (item.tags.includes("内置") || item.tags.includes("示例")) {
      const folder = item.tags.includes("内置") ? "../Resources/BuiltInThemes/" : "../docs/";
      expect(data.equals(readFileSync(folder + item.file))).toBe(true);
    }
    const theme = validateTheme(data);
    expect(storyboard(theme).poster.length).toBeGreaterThan(0);
    for (const part of ["paw", "head"] as const) {
      expect(sample(theme, trigger(theme, part, 0, false, () => 0), 350).some(s => s.opacity > 0)).toBe(true);
    }
  }
});

test("v1 分组映射到固定 ID，v2 缺省扩展与内置图保持兼容", () => {
  const { data } = raw().images[0];
  const old = parse({
    format:"cute-power-motion-theme", version:1,
    settings:{ pawSize:31, pawDuration:0.62, headSize:128, headDuration:3.8 },
    images:[{ part:"head", name:"旧图.png", data }],
  });
  expect(old.layers.head[0]).toMatchObject({ id:"C0DEC0DE-0000-4000-8000-000000000002", size:128, duration:3.8 });
  expect(old.images.get(old.layers.head[0].id)?.name).toBe("旧图.png");
  expect(old.images.has(old.layers.paw[0].id)).toBe(false);
  expect(parse(raw("double-paw")).layers.paw[1]).toMatchObject({
    appearanceProbability:1, fadeInFraction:0.22, fadeOutFraction:0.32, positionEasing:"linear", frames:[],
  });
});

test("拒绝不完整、重复键、非法 UTF-8、超限、未知格式和客户端状态", () => {
  for (const data of [new Uint8Array(),new Uint8Array(32*1024*1024+1),new Uint8Array([0xff]),Buffer.from("{")]) {
    expect(() => validateTheme(data)).toThrow(/[\u4e00-\u9fff]/);
  }
  const text = JSON.stringify(raw()).replace('{"format"', '{"ver\\u0073ion":3,"format"');
  expect(() => validateTheme(Buffer.from(text))).toThrow(/重复/);
  for (const patch of [{version:0},{version:5},{version:2.5},{version:"4"},{version:3},
    {format:"cute-power-motion-theme-state"},{images:null},{settings:{}},{url:"other"}]) {
    expect(() => parse({...raw(),...patch})).toThrow();
  }
});

test("严格区分可选默认值、显式坏值、图层数、曲线及序列约束", () => {
  for (const patch of [
    {id:"wrong"},{size:7},{size:65},{duration:2.01},{delay:-0.01},{delay:2.1},{effect:"spring"},
    {appearanceProbability:null},{appearanceProbability:1.1},{fadeInFraction:0.8,fadeOutFraction:0.201},
    {scaleKeyframes:null},{opacityKeyframes:[]},{positionEasing:"cubic"},{frames:null},
  ]) {
    const doc = raw();
    Object.assign(doc.settings.layers.paw[0],patch);
    expect(() => parse(doc)).toThrow();
  }
  const edits: Array<(d:ReturnType<typeof raw>) => void> = [
    d => { d.settings.layers.head = []; },
    d => { d.settings.layers.head = Array(9).fill(d.settings.layers.head[0]); },
    d => { d.settings.layers.head[0].size = 39; },
    d => { d.settings.layers.paw[0].path.start.x = 161; },
    d => { d.settings.layers.paw[0].scaleKeyframes[1].value = 2.01; },
    d => { d.settings.layers.paw[0].opacityKeyframes[1].time = 0; },
    d => { d.settings.layers.paw[0].frames[0].holdMilliseconds = 0.5; },
    d => { d.settings.layers.paw[0].frames[0].holdMilliseconds = 5001; },
    d => { d.settings.layers.paw[0].frames.length = 1; },
    d => { d.settings.layers.paw[0].frames[1].id = d.settings.layers.head[0].id.toLowerCase(); },
    d => { d.images.pop(); },
    d => { d.images[1].layerID = d.images[0].layerID.toLowerCase(); },
    d => { d.images[0].layerID = d.settings.layers.paw[0].id; },
    d => { d.images[0].name = "../外部.png"; },
    d => { d.images[0].data = "https://invalid.example"; },
    d => { d.images[0].data = raw("doublePaw").images[0].data; },
  ];
  for (const change of edits) {
    const doc = raw();
    change(doc);
    expect(() => parse(doc)).toThrow();
  }
  const single = raw("keyframed-star");
  single.version = 2;
  expect(() => parse(single)).toThrow();
});

test("拒绝 PNG 伪头、CRC 损坏、拼接、截断，JPEG 仅能用于静态层", async () => {
  const doc = raw();
  const png = Buffer.from(doc.images[0].data,"base64");
  const broken = Buffer.from(png);
  broken[broken.length-20] ^= 1;
  for (const bytes of [png.subarray(0,24),broken,Buffer.concat([png,png]),png.subarray(0,-1)]) {
    doc.images[0].data = bytes.toString("base64");
    expect(() => parse(doc)).toThrow();
  }
  const jpg = await sharp(png).jpeg({progressive:true}).toBuffer();
  doc.images[0].data = jpg.toString("base64");
  expect(() => parse(doc)).toThrow(/PNG/);
  const staticDoc = raw("keyframed-star");
  staticDoc.images[0].data = jpg.toString("base64");
  expect(parse(staticDoc).images.values().next().value?.mime).toBe("image/jpeg");
  staticDoc.images[0].data = jpg.subarray(0,-4).toString("base64");
  expect(() => parse(staticDoc)).toThrow();
});

test("即使分块校验和有效也拒绝 APNG、错误压缩数据和超大图片", async () => {
  const { crc32 } = await import("node:zlib");
  const doc = raw();
  const png = Buffer.from(doc.images[0].data,"base64");
  function chunk(type: string, data: Buffer) {
    const result = Buffer.alloc(data.length + 12);
    result.writeUInt32BE(data.length);
    result.write(type,4,"ascii");
    data.copy(result,8);
    result.writeUInt32BE(crc32(result.subarray(4,-4)),result.length-4);
    return result;
  }
  const header = Buffer.from(png.subarray(16,29));
  header.writeUInt32BE(8193);
  const anim = Buffer.alloc(8);
  anim.writeUInt32BE(1);
  for (const data of [
    Buffer.concat([png.subarray(0,33),chunk("acTL",anim),png.subarray(33)]),
    Buffer.concat([png.subarray(0,33),chunk("IDAT",Buffer.from("789c00000000","hex")),png.subarray(-12)]),
    Buffer.concat([png.subarray(0,8),chunk("IHDR",header),png.subarray(33)]),
  ]) {
    doc.images[0].data = data.toString("base64");
    expect(() => parse(doc)).toThrow(/图片/);
  }
});

test("序列累计像素限额按帧 ID 计算，重复内容不会绕过限制", async () => {
  const data = (await sharp({create:{width:1024,height:1024,channels:4,background:"#004488"}})
    .png({palette:true}).toBuffer()).toString("base64");
  const doc = raw();
  const frames = Array.from({length:32},()=>({id:crypto.randomUUID(),holdMilliseconds:1}));
  doc.settings.layers.paw[0].frames = frames;
  doc.images = frames.map(({id})=>({layerID:id,name:"test.png",data}));
  expect(parse(doc).images.size).toBe(32);
  const extra = frames.slice(0,2).map(()=>({id:crypto.randomUUID(),holdMilliseconds:1}));
  doc.settings.layers.head[0].frames = extra;
  doc.images.push(...extra.map(({id})=>({layerID:id,name:"test.png",data})));
  expect(() => parse(doc)).toThrow(/累计像素/);
});
