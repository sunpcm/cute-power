// Isolated local smoke test. Supply an optional Chromium executable and
// screenshot directory as arguments. No Next, DB, server or uploads needed.
import { chromium } from "@playwright/test";
import { build } from "esbuild";
import { readFile } from "node:fs/promises";
import assert from "node:assert/strict";

const [executablePath, output] = process.argv.slice(2);
const bundle = await build({
  stdin: {
    contents: `
      import {createRoot} from "react-dom/client";
      import ThemePlayer from "./renderer/ThemePlayer";
      const root=createRoot(document.querySelector("main"));
      window.show = (themes,mode) => root.render(themes.map(([title,data])=>
        <article key={title}><ThemePlayer mode={mode} bytes={Uint8Array.from(atob(data), c=>c.charCodeAt(0))} title={title}/>{title}</article>));
    `,
    resolveDir: process.cwd(), loader: "tsx",
  },
  define: { "process.env.NODE_ENV": '"production"' },
  bundle:true, write:false, outdir:"art-test", jsx:"automatic", loader:{".module.css":"local-css"},
});
const themes = await Promise.all(JSON.parse(await readFile("official/catalog.json","utf8")).map(async t=>
  [t.title,(await readFile("official/"+t.file)).toString("base64")]));
const browser = await chromium.launch({ executablePath: executablePath || undefined });
try {
  const page = await browser.newPage({viewport:{width:1140,height:1050},offline:true});
  const errors = [], requests = [];
  page.on("request",r=>requests.push(r.method()));
  page.on("pageerror",e=>{errors.push(e.message);console.error(e.message)});
  page.setDefaultTimeout(5000);
  await page.setContent(`<style>*{box-sizing:border-box} body{background:#fffbf3;font:600 18px system-ui}main{display:grid;grid-template-columns:repeat(3,1fr);gap:16px}article{min-width:0}article>div{margin-bottom:6px}</style><main></main><div style="height:1600px"></div>`);
  for (const f of bundle.outputFiles) {
    if (f.path.endsWith(".css")) await page.addStyleTag({content:f.text});
    else await page.addScriptTag({content:f.text});
  }
  await page.evaluate(t=>{
    const create = window.createImageBitmap, close = ImageBitmap.prototype.close;
    window.live = 0;
    window.createImageBitmap = async (...args)=>{const image = await create(...args); window.live++; return image};
    ImageBitmap.prototype.close = function(){ window.live--; close.call(this); };
    window.nonempty = c=>c.getContext("2d").getImageData(0,0,c.width,c.height).data.some((x,i)=>i%4===3 && x);
    window.show(t,"card");
  },themes);
  await page.waitForFunction(n=>document.querySelectorAll("canvas").length===n && [...document.querySelectorAll("canvas")].every(window.nonempty),themes.length);
  if (output) await page.screenshot({path:output+"/cards.png"});
  const live = await page.evaluate(()=>window.live);
  assert.ok(live>0);
  await page.locator("canvas").first().hover();
  await page.evaluate(()=>scrollTo(0,1400));
  await page.waitForFunction(()=>window.live===0 && [...document.querySelectorAll("canvas")].every(c=>c.width===1));
  await page.evaluate(()=>scrollTo(0,0));
  await page.waitForFunction(n=>window.live===n && [...document.querySelectorAll("canvas")].every(window.nonempty),live);
  console.log("cards",themes.length,"bitmaps",live,"-> 0 ->",live);
  await page.setViewportSize({width:375,height:760});
  await page.evaluate(t=>{
    document.querySelector("main").style.display="block";
    window.show([t],"interactive");
  },themes[6]);
  const box=page.getByLabel("本地试打");
  const count=page.getByLabel("连击进度");
  await box.focus();
  await page.waitForFunction(()=>!document.querySelector("textarea").disabled);
  assert.equal(await box.getAttribute("name"),null);
  const ime = await page.context().newCDPSession(page);
  await box.focus();
  const compose = text => ime.send("Input.imeSetComposition", { text, selectionStart: text.length, selectionEnd: text.length });
  await compose("n");
  await compose("ni");
  await ime.send("Input.insertText", {text:"你"});
  await page.waitForTimeout(80);
  assert.equal(await count.textContent(),"1 / 8");
  await compose("hao");
  await compose("");
  await page.waitForTimeout(80);
  assert.equal(await count.textContent(),"1 / 8");
  assert.equal(await box.inputValue(),"你");
  await page.getByText("重新试打").click();
  console.log("Chromium IME commit 1, cancel 0, reset OK");
  for (const [value,expected] of [["好",1],["",1],["云",2]]) {
    await box.evaluate((el,data)=>{
      el.dispatchEvent(new CompositionEvent("compositionstart",{bubbles:true}));
      el.dispatchEvent(new InputEvent("input",{bubbles:true,isComposing:true,inputType:"insertCompositionText"}));
      el.dispatchEvent(new CompositionEvent("compositionend",{bubbles:true,data}));
    },value);
    await page.waitForTimeout(65);
    for (const inputType of ["insertFromComposition","insertCompositionText"]) {
      await box.evaluate((el,inputType)=>el.dispatchEvent(new InputEvent("input",{bubbles:true,inputType})),inputType);
    }
    assert.equal(await count.textContent(),expected+" / 8");
  }
  await box.pressSequentially("abcdef",{delay:65});
  assert.equal(await count.textContent(),"8 / 8");
  await page.getByText("重新试打").click();
  assert.equal(await box.inputValue(),"");
  assert.ok(await box.evaluate(el=>document.activeElement===el));
  assert.equal(await count.textContent(),"0 / 8");
  await box.pressSequentially("abc",{delay:65});
  assert.equal(await count.textContent(),"3 / 8");
  for(const text of ["普通演示","连击演示"]) {
    await page.getByText(text).click();
    await page.waitForTimeout(310);
    assert.ok(await page.locator("canvas").evaluate(c=>window.nonempty(c)));
  }
  assert.ok(await page.evaluate(()=>document.documentElement.scrollWidth<=375));
  if (output) await page.screenshot({path:output+"/mobile.png"});
  assert.deepEqual(errors,[]);
  assert.deepEqual(requests,[]);
  console.log("composition, cancellation, reset, focus, 8 pulses, normal & combo, mobile OK. Network requests:",requests.length);
} finally { await browser.close(); }
