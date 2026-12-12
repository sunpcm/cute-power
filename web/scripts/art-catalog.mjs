// Run with node scripts/art-catalog.mjs from web/. All paths below are
// original vector drawings. Rasterize locally; no fonts, linked art or URLs.
import { readFile, writeFile } from "node:fs/promises";
import { createHash } from "node:crypto";
import sharp from "sharp";

const ink = "#492b37", cream = "#fff4d9", sun = "#ffca42";
const path = (d, color = "none", stroke = ink, width = 5) =>
  `<path d="${d}" fill="${color}" stroke="${stroke}" stroke-width="${width}"/>`;
const oval = (x,y,rx,ry,color,stroke = "none",weight = 4) =>
  `<ellipse cx="${x}" cy="${y}" rx="${rx}" ry="${ry}" fill="${color}" stroke="${stroke}" stroke-width="${weight}"/>`;
const group = (transform, svg) => `<g transform="${transform}">${svg}</g>`;
const mirror = svg => svg + group("translate(160 0) scale(-1 1)",svg);
const gleam = (x,y) => oval(x,y,4,4,"white");
const face = (y, closed = false, gap = 26) => group(`translate(0 ${y})`,
  mirror(oval(80-gap-9,10,10,5,"#fa8a84") + (closed ?
    path(`M${73-gap} 0q7 9 14 0`,"none",ink,4.5) :
    oval(80-gap,0,6.2,8,ink) + oval(78-gap,-3,2.4,2.4,"white"))) +
  path("M73 8q7 10 14 0","none",ink,4));

const heart = path("M80 139C56 121 12 96 12 56C12 17 60 8 80 43C100 8 148 17 148 56C148 96 104 121 80 139Z","#ff5973",ink,8)
  + path("M29 57Q29 39 48 36","none",cream,10);
const star = path("M73 13Q80 0 87 13L102 52L143 67Q157 74 143 82L103 101L88 144Q80 157 72 144L56 101L17 82Q3 74 17 67L58 52Z",sun,ink,7)
  + path("M80 36L76 68L43 74L69 59Z",cream,"none");
const leaf = path("M22 126Q-4 45 135 16Q155 139 38 135Z","#80c86a",ink,8)
  + path("M10 149L106 50M49 110L96 108M73 86L69 57","none","#335839",7)
  + path("M31 90Q37 64 70 52","none","#e7f9a0",8);
const drop = path("M78 12C76 31 28 72 28 99A52 47 0 0 0 132 99C132 72 86 32 82 12Z","#70daf5",ink,7)
  + path("M48 99Q47 86 58 75","none","white",10) + oval(58,119,6,6,cream);
const bubble = oval(80,80,64,64,"#bceeff","#265677",8)+oval(81,82,49,49,"#84d1fa")
  + path("M39 69Q43 44 68 40","none","white",13) + oval(107,112,13,8,"#ffebfc");
const blossom = Array.from({length:5},(_,i) => group(`rotate(${72*i} 80 80)`,path("M68 79C12 20 70 -8 80 22C90 -8 148 20 92 79Z","#ffacc4",ink,6))).join("")
  + oval(80,80,21,21,sun,ink,5);
const acorn = group("rotate(24 80 80)",path("M31 57Q18 122 74 141L80 150L87 141Q142 121 129 57Z","#ef8741",ink,8)
  +path("M41 89Q42 106 55 115","none",cream,9)+path("M80 47Q71 22 86 10","none",ink,12)
  +path("M15 63C16 17 144 17 145 63Q80 87 15 63Z","#a15b45",ink,7)
  +path("M47 57L59 44M78 57L90 44M108 57L115 51","none","#ffb678",7));

function fox(closed) {
  return mirror(path("M22 89Q12 44 23 16Q53 22 68 54Z","#f27a32") +
    path("M30 62L30 33L53 52Z","#723945","none")) +
    path("M10 89Q26 82 29 65C45 34 115 34 131 65Q134 82 150 89L141 94L148 103Q82 167 12 103L19 94Z","#ff9147") +
    mirror(path("M20 101Q45 86 80 107V132Q48 128 20 101Z",cream,"none")) +
    path("M60 50L69 63M76 47L82 59M94 50L91 58","none","#ffd883",5) +
    face(87,closed,30) + path("M73 92Q80 88 87 92L80 99Z",ink,ink,3) +
    path("M70 103Q80 119 90 103",cream,cream,6) +
    path("M80 98Q76 107 70 101M80 98Q84 107 90 101","none",ink,3);
}

function jelly(squash) {
  const tendrils = [36,64,93,121].map((x,i) => {
    const d = `M${x} 81q${squash*3+12} 10 1 29T${x+2} ${(i===1 || i===2 ? 145 : 133)-squash*5}`;
    return path(d,"none","#3f3565",14) + path(d,"none",i%2 ? "#8de9e1" : "#f6a2da",6);
  }).join("");
  return tendrils + group(`translate(0 ${squash * 5})`,
    path("M12 85C12 -11 148 -11 148 85Q144 108 121 96Q101 114 81 96Q59 116 40 96Q14 109 12 85Z","#aa9bf4","#3f3565",5) +
    path("M19 80Q37 90 51 82Q80 94 105 82Q134 91 141 80C143 99 127 92 120 89Q101 106 81 89Q59 108 40 89Q17 100 19 80Z","#edc9ff","none") +
    path("M34 49Q42 35 60 31","none","white",8) + gleam(73,29) +
    face(65,false,24) + oval(112,41,5,4,"#eedeff") + oval(122,50,3,3,"#eedeff"));
}

function bunny(closed) {
  return path("M34 77C-3 18 41 -24 66 59L89 58C104 -22 159 7 124 77C174 150 -9 158 34 77Z","#fff8ec") +
    mirror(path("M46 58Q30 21 46 40L56 59Z","#ff96ac","#ff96ac",4)) +
    face(91,closed,23) + group("translate(80 38) scale(.4)",blossom)
    + path("M51 121Q80 103 109 121Q110 139 80 151Q50 139 51 121Z","#ff5771")
    + path("M63 111L75 114L80 105L86 114L98 111L90 123L80 119L69 123Z","#83c670",ink,3)
    + mirror(oval(47,123,12,9,cream,ink,4)+oval(69,129,2,3,cream)) + oval(80,138,2,3,cream);
}

const moon = path("M105 12A68 68 0 1 0 148 102C83 128 47 55 105 12Z","#ffc148","#513661",6)
  + path("M27 61Q33 39 57 30","none","#fff9ba",7)
  + path("M31 83Q37 91 44 83M60 83Q66 91 73 83","none","#513661",4)
  + oval(52,94,4,5,"#804066") + oval(28,93,8,4,"#fd8269") + oval(78,93,8,4,"#fd8269")
  + group("translate(87 14) scale(.41)",star) + group("translate(111 60) scale(.21)",star);
const cloud = path("M42 121C-4 121 -3 61 41 64C46 11 121 22 117 70C166 61 158 121 127 121Z","#f5f1ff","#544273",7)
  + path("M26 101Q33 110 44 109H114","none","#c9c6fa",8)+face(81,false,21);
const frog = mirror(oval(40,56,29,30,"#8dc74f",ink,6)) +
  path("M17 70Q26 53 80 52Q134 53 143 70C181 155 -21 155 17 70Z","#a4d764") +
  path("M16 75Q24 40 80 46Q136 40 144 75Z","#a4d764","none") +
  mirror(oval(40,55,18,19,cream,ink,4)+oval(42,56,8,10,ink)+gleam(40,52)+oval(33,91,13,7,"#ff9976"))
  +path("M58 83Q80 87 102 83Q80 122 58 83Z","#f67468",ink,4)
  +path("M79 42L75 19","none",ink,5)+group("translate(68 0) scale(.29)",leaf);
const parcel = group("rotate(-12 80 80)",path("M18 41H142V127H18Z","#fff4cc",ink,7)
  +path("M21 123L80 73L139 123","#ffd190",ink,5)
  +path("M20 44L80 95L140 44","#fff9eb",ink,6)+group("translate(54 60) scale(.33)",heart));
const plane = path("M9 65L151 14L111 143L76 104L45 133L43 87Z","#8adaef","#34456b",7)
  +path("M11 65L150 14L47 88Z","#fff5d5","#34456b",6)
  +path("M45 131L60 92L144 22L74 104Z","#5186d8","#34456b",5)
  +path("M62 92L150 14L111 143Z","#fbfaf6","#34456b",6)
  +path("M95 95L113 110","none","#ff735c",7);

const originals = [
  {
    id: "maple-fox", title: "橡果藏哪了", description: "一颗橡果划过小弧线，偶尔捎上一片叶子。连击时小狐狸眨眨眼，左右张望。",
    tags: ["森林","狐狸","序列帧"], featured: true,
    stamp: acorn, accent: leaf, face: [[fox(false),580],[fox(true),120],[fox(false),870]],
    paw: [0,0,-56,-84,-73,-39], head: [12,0,54,-25,16,-14], ease:"easeInOut",
  },
  {
    id: "lagoon", title: "水母打拍子", description: "大小气泡分头升起。连击时，紫色小水母收起触须，再舒展开，慢慢游向水面。",
    tags: ["海洋","水母","序列帧"], featured: true,
    stamp: bubble, accent: bubble, face: [[jelly(0),340],[jelly(1),180],[jelly(2),160],[jelly(1),210],[jelly(0),800]],
    paw: [5,0,43,-25,2,-86], head: [18,0,88,-51,49,-69], ease:"easeOut",
  },
  {
    id: "berry-rabbit", title: "莓果茶歇", description: "粉色小花弹起，身旁偶尔跟着一颗心。连击请来抱着草莓的小兔子。",
    tags: ["花朵","兔子","序列帧"], featured: true,
    stamp: blossom, accent: heart, face: [[bunny(false),690],[bunny(true),270],[bunny(false),670]],
    paw: [0,0,42,-93,64,-48], head: [36,0,31,-32,43,-10], ease:"easeOut",
  },
  {
    id: "pillow-moon", title: "月亮晚安", description: "一朵睡前小云轻轻浮起，偶尔掉出星光。连击时，弯月在两朵云间打起瞌睡。",
    tags: ["夜空","月亮","关键帧"], featured: false,
    stamp: cloud, accent: star, face: moon, companion: cloud,
    paw: [0,0,-12,-45,-50,-51], head: [23,-15,40,-43,55,-21], ease:"easeInOut",
  },
  {
    id: "pond", title: "荷塘小调", description: "水滴跳出水面，绿叶向反方向飘去。第八次输入，小青蛙从叶子中间跳出来。",
    tags: ["青蛙","自然","关键帧"], featured: false,
    stamp: drop, accent: leaf, face: frog,
    paw: [0,0,32,-110,65,-4], head: [15,0,34,-58,59,-2], ease:"linear",
  },
  {
    id: "airmail", title: "寄一封晴天", description: "纸飞机带着小小的心向右飞去。连击后，一封贴好爱心封口的信滑到眼前。",
    tags: ["纸飞机","爱心","关键帧"], featured: false,
    stamp: plane, accent: heart, face: parcel, companion: plane,
    paw: [-12,0,58,-14,96,-87], head: [-3,0,19,-56,71,-27], ease:"easeOut",
  },
];

const pngs = new Map();
async function png(svg) {
  if (!pngs.has(svg)) {
    const source = `<svg xmlns="http://www.w3.org/2000/svg" width="320" height="320" viewBox="0 0 160 160"><g stroke-linecap="round" stroke-linejoin="round">${svg}</g></svg>`;
    pngs.set(svg, (await sharp(Buffer.from(source)).resize(192).png({compressionLevel:9}).toBuffer()).toString("base64"));
  }
  return pngs.get(svg);
}

function uuid(key) {
  const id = createHash("sha256").update("cute-power/official/" + key).digest("hex").toUpperCase();
  return [id.slice(0,8),id.slice(8,12),"4"+id.slice(13,16),"A"+id.slice(17,20),id.slice(20,32)].join("-");
}
function track(values) {
  return [0,0.17,0.7,1].map((time,i) => ({time,value:values[i]}));
}
async function theme(t) {
  const images = [];
  async function layer(name, art, size, duration, delay, [x,y,cx,cy,ex,ey], extra) {
    const id = uuid(t.id + "/" + name);
    const layer = {
      id, size, duration, delay, effect:"fade", appearanceProbability:1, fadeInFraction:0.14, fadeOutFraction:0.28,
      path:{start:{x,y},control:{x:cx,y:cy},end:{x:ex,y:ey}},
      ...extra,
    };
    if (Array.isArray(art)) {
      layer.frames = [];
      for (const [index,[frame,holdMilliseconds]] of art.entries()) {
        const frameID = uuid(id + "/" + index);
        layer.frames.push({id:frameID,holdMilliseconds});
        images.push({ layerID:frameID, name:`${name}-${index+1}.png`, data:await png(frame) });
      }
    } else images.push({layerID:id, name:name+".png", data:await png(art)});
    return layer;
  }
  const sign = t.paw[2] < 0 ? 1 : -1;
  const paw = [
    await layer("随按",t.stamp,32,0.82,0,t.paw,{
      positionEasing:t.ease,scaleKeyframes:track([0.45,1.14,0.94,0.63]),opacityKeyframes:track([0.25,1,0.85,0]),
    }),
    await layer("余韵",t.accent,18,0.74,0.115,[0,-2,36*sign,-28,40*sign,-74],{
      effect:"pop", appearanceProbability:0.38,positionEasing:"easeOut",
    }),
  ];
  const long = Array.isArray(t.face) ? t.face.reduce((a,b) => a + b[1],0)/1000 : 1.85;
  const head = [
    await layer("连击",t.face,142,long,0,t.head,{
      positionEasing:t.ease,scaleKeyframes:track([0.47,1.08,1,0.82]),opacityKeyframes:track([0,1,1,0]),
    }),
    await layer("左伴",t.companion ?? t.accent,54,1.04,0.18,[-38,-42,-87,-103,-91,-105],{effect:"pop"}),
    await layer("右伴",t.accent,46,1.18,0.24,[10,-50,64,-103,74,-73],{positionEasing:"easeOut"}),
  ];
  return { format:"cute-power-motion-theme",version:Array.isArray(t.face)?4:3,settings:{layers:{paw,head}},images };
}

const directory = new URL("../official/",import.meta.url);
const catalog = new URL("catalog.json",directory);
const entries = JSON.parse(await readFile(catalog,"utf8")).filter(e=> !originals.some(t=> e.file === t.id+".cutepower"));
for (const t of originals) {
  const {id,title,description,tags,featured} = t;
  const file = id+".cutepower";
  const data = JSON.stringify(await theme(t));
  await writeFile(new URL(file,directory),data);
  entries.push({file,title,description,tags,featured});
  console.log(file,Buffer.byteLength(data));
}
await writeFile(catalog,JSON.stringify(entries,null,2)+"\n");
