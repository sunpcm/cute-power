<div align="center">
  <img src="logo.png" width="128" alt="Power Mode">
  <h1>Power Mode 打字特效</h1>
  <p>打字时在光标处迸发粒子特效：默认多彩小爱心 / 粒子，也可跟随代码语法高亮取色。</p>
  <p>
    <a href="#中文">中文</a> ·
    <a href="#english">English</a>
  </p>
</div>

---

## 中文

### 这是什么

一个纯装饰性的 VS Code 扩展。每次输入（**包括退格删除**）时，在光标处迸发一小簇粒子。

默认配色是**多彩**：每次按键换一个色系，同一簇粒子共用一个基础色相、只在 ±10° 内微扰，
像一朵同色系的花火（这就是原版 POWERMODE 的 `colorful` 手感）。想要「代码是什么颜色、
特效就是什么颜色」，把 `powermode.colorMode` 改成 `code` 即可——那时粒子颜色实时取自
当前主题里该位置语法高亮的真实颜色，敲注释是注释色，敲字符串是字符串色，敲关键字是关键字色。

粒子形状默认跟随风格，其中 `hearts` 风格整簇都是**小爱心**（空心 ♡ 为主、实心 ♥ 少见），
也可以把 `powermode.shape` 设成 `heart` 让任意风格都改飘爱心。

### 特性

- **5 种特效风格**：经典粒子 / 烟花 / 火焰 / 魔法 / 爱心
- **4 种配色模式**：多彩（默认）/ 跟随代码颜色 / 随机彩虹 / 固定颜色
- **2 种粒子形状**：圆点 / 小爱心（也可混合，`powermode.shape`）
- **爱心不挡字**：爱心用空心字形为主，墨量只有实心的三分之一；粒子盒子是 0×0，不参与排版，
  正文的折行位置与行高完全不受影响
- **连击加成**：连续快速输入时粒子数量递增，越打越爽（倍率上限可配）
- **输入法友好**：拼音组字期间不出特效，落字后才爆，不会干扰候选框定位
- **状态栏指示**：只占一个图标（`⚡` 开启 / `⊘` 关闭），单击即可开关，悬停查看当前风格 / 配色 / 最近取色
- **性能优先**：面向低端笔记本设计，连续长按退格也不掉帧

### 先看看效果

不想先装扩展的话，直接用浏览器打开 [`preview/effect-preview.html`](preview/effect-preview.html)：
它是离线预览 + CSS 验收台，用真实实现的同款 CSS 把三种风格渲染出来，并自动测量
「挂粒子前后字符位置 / 行高 / 行内宽度是否一致」——这三项是「特效不干扰打字」的底线。

### 安装

1. 下载 `vscode-powermode-0.1.1.vsix`
2. VS Code 中打开命令面板（`Ctrl/Cmd + Shift + P`）
3. 执行 `Extensions: Install from VSIX...`，选择该文件

也可以直接用命令行：

```bash
code --install-extension vscode-powermode-0.1.1.vsix
```

安装后随窗口启动自动启用，无需手动开启。

### 使用

打开命令面板（`Ctrl/Cmd + Shift + P`），输入 `Power Mode`：

| 命令 | 说明 |
| --- | --- |
| `Power Mode: 开启 / 关闭` | 切换特效开关 |
| `Power Mode: 开启` | 开启特效 |
| `Power Mode: 关闭` | 关闭特效 |
| `Power Mode: 选择特效风格` | 弹出列表快速切换风格 |
| `Power Mode: 选择颜色` | 弹出色板挑固定颜色（也可自定义输入 `#RRGGBB`），选完自动切到 `fixed` 模式 |
| `Power Mode: 查看当前语法的取色结果` | 诊断用：显示光标处的语法类型、命中的主题 scope 和最终颜色 |

状态栏右侧只显示一个图标（`⚡` 开启 / `⊘` 关闭），**单击即可开关**，悬停可看到当前风格、配色、最近取色等实时信息。

### 配置

在「设置」中搜索 `powermode`，或直接编辑 `settings.json`。

| 配置项 | 类型 | 默认值 | 说明 |
| --- | --- | --- | --- |
| `powermode.enabled` | boolean | `true` | 是否开启打字特效 |
| `powermode.preset` | string | `particles` | 特效风格，见下方「风格预设」 |
| `powermode.colorMode` | string | `colorful` | 配色来源：`colorful` / `code` / `rainbow` / `fixed` |
| `powermode.shape` | string | `auto` | 粒子形状：`auto`（跟随风格）/ `dot` / `heart` / `mix` |
| `powermode.color` | string | `#ffcc00` | `colorMode = fixed` 时使用的颜色 |
| `powermode.fps` | number | `30` | 帧率，范围 10–120，越大越顺滑但越耗性能 |
| `powermode.combo.enabled` | boolean | `true` | 是否开启连击 |
| `powermode.combo.maxMultiplier` | number | `2.5` | 连击带来的粒子数量倍率上限 |
| `powermode.shake` | boolean | `false` | 打字时当前行文字轻微抖动（可能引起排版抖动，默认关闭） |
| `powermode.shakeIntensity` | number | `0.6` | 抖动强度(px) |
| `powermode.excludeLanguages` | array | `[]` | 不启用特效的 languageId 列表，例如 `["markdown", "plaintext"]` |
| `powermode.showStatusBar` | boolean | `true` | 是否在状态栏显示开关图标 |

示例：

```jsonc
{
  "powermode.preset": "hearts",
  "powermode.shape": "heart",
  "powermode.colorMode": "colorful",
  "powermode.combo.maxMultiplier": 3,
  "powermode.excludeLanguages": ["markdown", "plaintext", "log"]
}
```

### 风格预设

| 风格 | 特点 |
| --- | --- |
| `particles` | 经典：少量粒子向上飘散，数值对齐原版 POWERMODE |
| `fireworks` | 烟花：大量粒子向四周炸开 |
| `flames` | 火焰：向上喷射的火焰粒子 |
| `magic` | 魔法：细腻的星尘 |
| `hearts` | 爱心：轻盈的小爱心向上飘，几乎不挡字 |

**连击**：每累计 12 个字符，倍率 +0.25，最高 `combo.maxMultiplier`（默认 2.5x）；输入停顿即清零。

### 配色模式

- **`colorful`（多彩，默认）**
  每次按键随机一个基础色相，同一簇粒子共用一个色系、只在 ±10° 内微扰、亮度在 50%~80% 浮动。
  整体感强，不会像打翻调色盘——这是原版 POWERMODE 的 `colorful` 模式。

- **`code`（跟随代码颜色）**
  VS Code 没有开放查询 token 颜色的 API，因此扩展直接解析当前主题的 `tokenColors`（自动处理 `include` 继承链），把光标处的语法类型映射为实际颜色。识别的类型包括：注释、字符串、数字、关键字、类型、函数、属性、运算符、标点、常量。取不到时回退到主题的 `editor.foreground`。

- **`rainbow`（彩虹）**
  每个粒子完全随机取色，比 `colorful` 更花。

- **`fixed`（固定）**
  全部使用 `powermode.color`。

### 粒子形状

| 形状 | 说明 |
| --- | --- |
| `auto` | 跟随风格：`hearts` 出爱心，其余出圆点（默认） |
| `dot` | 全部圆点（`box-shadow` 画的柔化方块） |
| `heart` | 全部小爱心，尺寸不足 6px 会自动抬到 6px |
| `mix` | 圆点与爱心混着出 |

爱心分空心 `♡`（默认，占七成）与实心 `♥`（占三成）。空心字形内部是透的，实测墨量只有实心的
三分之一左右，所以粒子压过文字时仍读得清——这正是它取代原来「爆裂」风格的原因。

### 常见问题

**特效完全不出来？** 检查 `powermode.enabled` 是否为 `true`、当前语言是否在 `powermode.excludeLanguages` 里、状态栏图标是不是 `⊘`（关闭状态，单击可开）。

**颜色不对 / 一直是默认色？** 说明主题文件没被读到，扩展会回退到主题的 `editor.foreground`。远程开发、容器等场景下较为常见。

**会不会改我的文件 / 进撤销栈？** 不会。全部通过 `TextEditorDecorationType` 实现，只影响渲染，不修改文档内容，也不进撤销栈。

### macOS 全局版（任意 App 里打字都有特效）

`macos/` 下是一个独立的菜单栏小工具，把同样的效果搬到系统全局：在任何 App 的文本框里打字，
粒子都会出现在**文本插入点**上——包括终端、备忘录、浏览器，以及微信。

**两个权限**

| 权限 | 用途 | 缺少时 |
| --- | --- | --- |
| 辅助功能 | 全局监听按键 | 完全没效果 |
| 屏幕录制 | 像素取点（微信等 App 需要） | 微信里退回到鼠标位置 |

授权后若仍不生效，在菜单栏图标里点「重新检测权限」。

**重新编译之后必须重新授权。** App 用的是临时签名，编译一次签名就变了：系统设置里的条目还在、
开关也还亮着，但授权已经对不上号。这时菜单栏图标会变成**感叹号**（正常是 ✨），
日志里也会写 `权限不足：特效不会生效`。处置办法是在列表里把它**删掉再重新添加**——
只把开关关掉再打开往往不生效，因为条目里存的还是旧签名。调试期想省掉这一步，
可以直接跑 `macos/build/PowerMode.app/Contents/MacOS/PowerMode`，它会继承终端已有的授权。

**插入点是怎么找到的**

能问 AX 就问 AX，问不到才看屏幕。最终按五档优先级取值：

1. **AX 精确插入点**（多层降级）：系统级焦点元素 → App 级焦点元素 → 鼠标命中测试 →
   从焦点窗口爬树找 `AXFocused` 文本框。对 Chromium / Electron 会先设置
   `AXEnhancedUserInterface` / `AXManualAccessibility` 把无障碍树开出来。
2. **像素插入点**：AX 走不通时（微信就是这一类）直接截取目标窗口，按键前后各取一帧做差分。
   插入符是一根宽 1~3pt、高等于字体高度的竖线，形状特征极强，可以从变化块里稳定分离。
   收敛分五步：「逐列最长竖直连续段 → 只留由亮变暗的新竖条（区分新旧插入符）→
   用笔画高度中位数滤掉滚动条与碎片 → **收敛到上次落点所在的那一行** → 在那一行里取最靠近
   上次位置的」。最后一档纵向闸门是必需的：窗口里别处（消息区的图片、视频）在动的时候，
   只比横向会退化成「整屏取最右」，落点就从输入框漂到消息区去了。
   画面太脏时（竖条高度明显不像字体高度、或者候选成堆）结果只用于显示、**不写进缓存**，
   免得一次误判被后面每一帧一路跟着错下去。
3. **点击锚点**：像素样本还没就绪时（刚点进输入框、还没敲下第一个键），用点击落点顶着。
   它必然在输入框里、离插入符只差一个字，比鼠标当前位置靠谱。
4. **AX 近似值**：只能保证落在文本框里。
5. **鼠标位置**：最后兜底。

两条通道都会自动启用：AX 连续两次拿不到精确插入点，该 App 就自动纳入像素回落，
不需要手工配置。取点来源可以在菜单栏悬停或用「当前取点」菜单项查看。

**刚点进输入框就已经是准的**

像素插入点必须**在敲第一个键之前**就准备好，否则第一个键只能退回鼠标位置，看起来就是
「点进去先偏一下、打几个字才对」。所以点击之后不等按键，直接利用插入符的**闪烁**把它找出来：
在点击处周围连拍 11 帧（0.10~0.80s），相邻两帧相减，插入符正好翻转的那一对只会留下一根
细高竖条。时间窗口 0.70s 是有依据的——插入符半个闪烁周期约 0.53s，这个窗口必定跨过一次翻转。

**为什么微信需要「屏幕录制」**

微信 4.x（`xwechat` 架构）主窗口的内容由自绘框架渲染，无障碍通道里**没有任何一个带文本区间的
元素**，两个开树开关也都返回「未实现 / 不支持」。也就是说没有任何接口能问到插入点在哪，
只能直接看屏幕。Electron / Chromium 系（VS Code、Cursor、Trae…）以及浏览器地址栏是另一种
半残——树能开，但只有空壳节点、边界矩形全是哨兵值——同样由像素通道兜住。

### 开发

开发、调试与打包流程见 [CONTRIBUTING.md](CONTRIBUTING.md)。

### 许可

[MIT](LICENSE)

---

## English

### What is this

A purely decorative VS Code extension. Every keystroke — **including backspace** — bursts a small cluster of particles at the cursor.

The default coloring is **colorful**: each keystroke picks a base hue, and every particle in that burst jitters within ±10° of it, saturating like a single-color firework — the `colorful` feel of the original POWERMODE. Want **your code colors** instead? Set `powermode.colorMode` to `code` and particle colors are read live from your current theme's syntax highlighting at that exact position.

Shapes follow the preset by default; the `hearts` preset gives you a whole cluster of **little hearts** (mostly hollow `♡`, a few filled `♥`). Set `powermode.shape` to `heart` to make any preset rain hearts.

### Features

- **5 effect presets**: classic particles / fireworks / flames / magic / hearts
- **4 color modes**: colorful (default) / follow code colors / random rainbow / fixed color
- **2 particle shapes**: dot / heart (or `mix`)
- **Hearts never get in the way**: hollow hearts carry about a third of the ink of filled ones, and every particle box is 0×0, so line wrapping and line height are completely untouched
- **Combo multiplier**: the faster you type, the more particles you get (cap is configurable)
- **IME friendly**: no effects while an IME composition is in progress, so the candidate window is never disturbed
- **Status bar indicator**: a single icon (`⚡` on / `⊘` off) — click to toggle, hover for the current preset / color mode / last resolved color
- **Performance first**: designed against low-end laptops, stays smooth even when you hold backspace

### Installation

1. Download `vscode-powermode-0.1.1.vsix`
2. Open the Command Palette (`Ctrl/Cmd + Shift + P`)
3. Run `Extensions: Install from VSIX...` and pick the file

Or from a terminal:

```bash
code --install-extension vscode-powermode-0.1.1.vsix
```

The extension activates automatically on window startup.

### Usage

Open the Command Palette (`Ctrl/Cmd + Shift + P`) and type `Power Mode`:

| Command | Description |
| --- | --- |
| `Power Mode: 开启 / 关闭` | Toggle effects on or off |
| `Power Mode: 开启` | Enable effects |
| `Power Mode: 关闭` | Disable effects |
| `Power Mode: 选择特效风格` | Pick a preset from a list |
| `Power Mode: 选择颜色` | Pick a fixed color from a palette (or type a custom `#RRGGBB`); switches to `fixed` mode automatically |
| `Power Mode: 查看当前语法的取色结果` | Diagnostics: show the token type, matched theme scope and resolved color at the cursor |

The status bar shows a single icon on the right (`⚡` on / `⊘` off). **Click it to toggle**, hover it to see the current preset, color mode and last resolved color.

### Configuration

Search for `powermode` in Settings, or edit `settings.json` directly.

| Setting | Type | Default | Description |
| --- | --- | --- | --- |
| `powermode.enabled` | boolean | `true` | Enable typing effects |
| `powermode.preset` | string | `particles` | Effect preset, see "Presets" below |
| `powermode.colorMode` | string | `colorful` | Color source: `colorful` / `code` / `rainbow` / `fixed` |
| `powermode.shape` | string | `auto` | Particle shape: `auto` (follow preset) / `dot` / `heart` / `mix` |
| `powermode.color` | string | `#ffcc00` | Color used when `colorMode = fixed` |
| `powermode.fps` | number | `30` | Frame rate, 10–120. Higher is smoother but costs more |
| `powermode.combo.enabled` | boolean | `true` | Enable the combo multiplier |
| `powermode.combo.maxMultiplier` | number | `2.5` | Combo multiplier cap |
| `powermode.shake` | boolean | `false` | Shake the current line while typing (may cause layout jitter, off by default) |
| `powermode.shakeIntensity` | number | `0.6` | Shake amount in px |
| `powermode.excludeLanguages` | array | `[]` | languageIds to skip, e.g. `["markdown", "plaintext"]` |
| `powermode.showStatusBar` | boolean | `true` | Show the toggle icon in the status bar |

```jsonc
{
  "powermode.preset": "hearts",
  "powermode.shape": "heart",
  "powermode.colorMode": "colorful",
  "powermode.combo.maxMultiplier": 3,
  "powermode.excludeLanguages": ["markdown", "plaintext", "log"]
}
```

### Presets

| Preset | Notes |
| --- | --- |
| `particles` | Classic: a few particles drifting upward (numbers match the original POWERMODE) |
| `fireworks` | Fireworks: a large burst in all directions |
| `flames` | Flames: shooting upward |
| `magic` | Magic: fine stardust |
| `hearts` | Hearts: light little hearts floating up, barely covering your text |

**Combo**: every 12 characters adds +0.25 to the multiplier, capped at `combo.maxMultiplier` (default 2.5x). It resets as soon as typing pauses.

### Color modes

- **`colorful` (default)**
  Each keystroke picks a random base hue; every particle in that burst shares it and only jitters
  within ±10°, with lightness floating between 50% and 80%. Coherent rather than a spilled paint
  box — this is the original POWERMODE `colorful` mode.

- **`code` (follow code colors)**
  VS Code exposes no API for querying token colors, so the extension parses the active theme's `tokenColors` directly (resolving the `include` inheritance chain) and maps the token type at the cursor to the real color. Recognized types: comment, string, number, keyword, type, function, property, operator, punctuation, constant. Falls back to the theme's `editor.foreground`.

- **`rainbow`** — every particle gets a fully random color; louder than `colorful`.

- **`fixed`** — everything uses `powermode.color`.

### Particle shapes

| Shape | Notes |
| --- | --- |
| `auto` | Follow the preset: `hearts` gives hearts, everything else gives dots (default) |
| `dot` | All dots (a softened square, drawn with `box-shadow`) |
| `heart` | All hearts; sizes below 6px are lifted to 6px so they stay legible |
| `mix` | Dots and hearts together |

Hearts come in hollow `♡` (default, ~70%) and filled `♥` (~30%). A hollow glyph is see-through —
measured at about a third of the ink of a filled one — so text stays readable when particles drift
over it. That is exactly why it replaced the old "explosion" preset.

### FAQ

**No effects at all?** Check `powermode.enabled`, whether the current language is listed in `powermode.excludeLanguages`, and whether the status bar icon shows `⊘` (disabled — click to enable).

**Colors look wrong, or always fall back to a default?** The theme file could not be read, so the extension fell back to the theme's `editor.foreground`. Common in remote or container setups.

**Does it modify my files or pollute undo?** No. Everything is implemented with `TextEditorDecorationType`, which only affects rendering.

### macOS app (works in any app, system-wide)

`macos/` is a standalone menu-bar app that brings the same effect to the whole system: type in any
app's text field and the particles appear at the **text insertion point** — Terminal, Notes, browsers,
and WeChat.

**Two permissions**

| Permission | Used for | Without it |
| --- | --- | --- |
| Accessibility | Global key monitoring | No effects at all |
| Screen Recording | Pixel caret detection (needed by WeChat and friends) | In WeChat, falls back to the mouse position |

If it still does not work after granting, use “重新检测权限” in the menu-bar menu.

The **`版本 x.y.z（构建 N）`** row at the bottom of the menu shows which build is running.
Click it for the binary path, build time, and the **live** state of both permissions.

**You must re-grant the permissions after every rebuild.** The app is ad-hoc signed, so each
build changes its signature: the entry stays in System Settings and the switch still looks on,
but the grant no longer matches. When that happens the menu-bar icon turns into an
**exclamation mark** (normally ✨) and the log says `权限不足：特效不会生效`.
Fix it by **removing the entry and adding it back** — toggling the switch off and on usually
is not enough, because the stored requirement still refers to the old signature. To skip this
while developing, run `macos/build/PowerMode.app/Contents/MacOS/PowerMode` directly: it inherits
the terminal's existing grant.

**How the insertion point is found**

Ask AX first, only look at the screen when AX cannot answer. Five tiers, in priority order:

1. **Precise AX caret** (multi-layer): system-wide focused element → app-level focused element →
   element at the mouse position → crawl down from the focused window looking for an `AXFocused`
   text field. For Chromium / Electron it first sets `AXEnhancedUserInterface` /
   `AXManualAccessibility` to build a full accessibility tree.
2. **Pixel caret**: when AX is a dead end (which is exactly WeChat's case) it captures the target
   window before and after a keystroke and diffs the two frames. A caret is a 1–3pt wide vertical bar
   whose height equals the font height, so its shape is distinctive enough to be isolated. Candidates
   are narrowed in five steps: longest vertical run per column → keep only bars that went dark
   (to tell the new caret from the old one) → filter by “median stroke height ≈ font height”
   (drops scrollbars, bubble borders, glyph fragments) → **restrict to the line the previous
   caret was on** → pick the one closest to the previous position. That last vertical gate matters:
   when something else in the window is animating (an image or a video in the message list),
   comparing horizontally alone degrades into “take the rightmost bar on screen” and the caret
   drifts from the input box into the message list. When a frame is too dirty (the bar height does
   not look like the font height, or there are candidates everywhere) the result is still shown but
   **not written to the cache**, so a single bad pick cannot be followed forever.
3. **Click anchor**: while no pixel sample exists yet — you just clicked into a field but have not typed
   anything — the click point is used. It is inside the field and at most one character away from the
   caret, which is far better than wherever the pointer happens to be.
4. **Approximate AX value**: only guarantees landing somewhere inside the text field.
5. **Mouse position**: last resort.

Both channels are automatic: after two consecutive AX misses an app is switched to pixel fallback,
with no per-app configuration. The current source is shown in the menu-bar tooltip.

**Correct from the very first character**

A pixel sample has to exist *before* the first key is pressed, otherwise that first keystroke can only
fall back to the mouse position — which looks like “it starts offset and straightens out after a few
characters”. So instead of waiting for a keystroke, the click itself is used: right after the click the
tracker takes 11 frames around the click point (0.10–0.80s) and diffs adjacent pairs. The pair where
the caret blinks across its threshold leaves behind nothing but a single narrow, tall bar. The 0.70s
window is deliberate — half a caret blink cycle is about 0.53s, so the window is guaranteed to span
one blink.

**Why WeChat needs Screen Recording**

WeChat 4.x (the `xwechat` architecture) renders its window content with a custom-drawn framework whose
accessibility tree contains **no element carrying a text range**, and both tree-enablement switches
return “not implemented / unsupported”. There is simply no API to ask where the caret is, so the only
option is to look at the screen. Electron / Chromium apps (VS Code, Cursor, Trae…) and browser
address bars are a different kind of half-broken — the tree opens but only yields empty shell nodes
whose bounds are all sentinel values — and the pixel channel covers them too.

### Development

See [CONTRIBUTING.md](CONTRIBUTING.md) for the development, debugging and packaging workflow.

### License

MIT
