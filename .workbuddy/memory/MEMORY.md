# 项目长期笔记

## 项目构成

两套实现，同一套粒子手感（数值对齐 POWERMODE 原版）：

| 位置 | 形态 | 取点方式 |
| --- | --- | --- |
| `src/` + `out/` | VS Code 扩展（TypeScript） | 编辑器内直接用 `positionAt`，不需要 AX |
| `macos/` | 独立菜单栏 App（Swift，无 Xcode 工程） | 全局；AX 分层 + 像素差分兜底 |
| `preview/effect-preview.html` | 扩展的离线预览 + CSS 验收台 | 不依赖 VS Code，浏览器打开即用 |

**两条独立的版本号**：扩展走 `package.json`（现 0.1.1），macOS 全局版走 `macos/Info.plist`
（现 0.2.4）；`CHANGELOG.md` 是共用的一份，所以别把扩展的版本往 0.2.x 上撞。

## 扩展的粒子渲染（改渲染前先读这一节）

**VS Code 附件的真实可用字段**（从打包产物 `getCSSTextForModelDecorationContentClassName`
里读出来的，比 d.ts 全）：

- `collectBorderSettingsCSSText`：`border*` / `borderRadius`（写了会额外补 `box-sizing:border-box`）
- `contentIconPath` / `contentText`
- `verticalAlign` / `fontStyle` / `fontWeight` / `fontSize` / `fontFamily` / `textDecoration` /
  `color` / `opacity` / `backgroundColor` / `margin` / `padding`
- `width` + `height`（两者同时给定时**额外补一条 `display:inline-block`**）

所以 fontSize / color / verticalAlign / opacity 都是官方通道；position / left / top /
box-shadow / line-height / transform 这类才需要靠 `text-decoration` 的**原样字符串拼接**注入。
三条约束：除 `contentText` 外只写字符串值（数字被静默丢弃）；`contentText` 只取首行且转义
`\` 与 `'`；注入串会进 `styleSheet.insertRule`，**不能出现 `}`**。

**一条不能破的不变量**：粒子盒子永远是 `0×0`。一旦让它自撑尺寸，每敲一个字后面的文字就被
推一下，比特效本身难受得多。爱心靠**字形溢出**、圆点靠 `box-shadow` 扩散，两者都不占行内尺寸。

**爱心 = 字形**：`contentText` 放 ♡/♥，`font-size` 定大小，`vertical-align:middle` +
`line-height:0` 把字形中心钉在字身 x-height 中线，水平补偿 `left:calc(<偏移> - 0.3em)`。
这些数字都是实测的，别凭感觉改：♡/♥ 推进宽度 **0.602em**（所以取 0.3em）；墨量
**空心 9.8% vs 实心 32.2%**（所以空心占七成，是「不遮字」的根据）；字形后加 VS15
（`\uFE0E`）防别的平台按 emoji 呈现（那样 `color` 会失效）。

**验证方式**：`preview/effect-preview.html` 复刻真实生成的 CSS 并自动测三项排版不变量
（挂粒子前后逐字符 rect / 行高 / 行内宽度都要一致），改动渲染后必须全绿。
更硬的验证可以无头跑 Edge：`--headless=old --dump-dom / --screenshot`（**新版
`--headless=new` 在本机会挂死**），能在不装扩展、不弹窗的情况下拿到真实渲染像素。

## macOS 全局版的取点分层（改动时务必保持这个优先级）

1. AX 精确插入点（多层降级：系统级焦点 → App 级焦点 → 鼠标命中 → 爬树找 AXFocused 文本框）
2. **像素插入点**（`PixelCaret.swift`，AX 走不通的 App）
3. **点击锚点**（像素样本未就绪时的顶替值，用点击落点而非鼠标当前位置）
4. AX 近似值（只有文本框左端时）
5. 鼠标位置

「像素」排在「AX 近似」之前是刻意的：近似值只保证落在框里，像素结果是真跟住插入符。

## 缓存必须先于按键就绪（这是踩过 bug 的地方）

像素插入点**必须在第一个键之前就准备好**，否则首键只能退回鼠标位置，
表现为「刚点进输入框有偏移、打几个字才正常」。

`prime()` 只留基准帧、**不产出插入点**；插入点由 `probe()` 写，而它只在按键后才触发。
所以点击之后必须显式调 `seed()`：不等按键，靠插入符**闪烁**在点击处连拍差分把它找出来。

关键数字（改动前先想清楚这些常数的依据）：

- 连拍 11 帧 / 0.10~0.80s / 间隔 0.07s。插入符半个闪烁周期约 **0.53s**，
  所以 0.70s 的窗口必定跨过一次翻转；0.07s 间隔保证翻转被夹在相邻两帧之间。
- 两级取景同时开拍：**小区域优先**。区域越宽越容易把旁边的动画框进来
  （微信聊天区实测相邻帧变化 44980px），大区域只是兜底。
- 播种判据要比打字路径**更严**：宽度上限 8px（打字路径 12px）、
  变化量上限 1200px、变化量 ≤420px 视为纯净信号可立即收工。
  理由：认错一根竖线会把粒子甩到无关位置，而判「没找到」至少还有点击锚点兜着。

## 关键约定

- **哪些 App 必须走像素**：微信 4.x（自绘 UI，AX 树里没有文本通道，两个开树属性
  返回 -25208 / -25205）、Electron / Chromium 半残树（`AXManualAccessibility` 能设上但
  只有空壳节点）、浏览器地址栏。其余靠「AX 连续失败 2 次」自动纳入，不必穷举白名单。
- **`CGWindowListCreateImage` 必须用 `@_silgen_name` 直连**，它在 macOS 15 SDK 里已废弃、
  编译期会直接报错。截取时指定窗口号，这样粒子叠加层不会拍进画面。
- **判定逻辑要保持纯函数**（两帧灰度图进、坐标出），这样能用合成帧做确定性测试，
  不依赖授权与前台焦点。改动后跑 `macos/tests/run.sh`（13 条用例，进日常回归）。
- **插入符形状判据必须同时有「相对」和「绝对」两条**：相对的是「高度接近字体高度中值」，
  绝对的是「高度不超过 96px」。只有相对判据时，若画面里仅有一根滚动条，
  它会自己成为中值基准从而洗白成合法插入符——窄区域特别容易撞上。
- 取点失败的日志必须节流：全程走像素回落的 App 每次按键都会失败一次。

## 开销基线（有人问「费不费性能」时先查这里）

用 `macos/tests/bench-caret.sh` 实测（微信窗口 2504K 像素、Retina 2x）：

- 整窗截取 + 转灰度 ≈ **30~34 ms**；整窗差分 1.3~5.5 ms → **单键合计 35~40 ms 单核**。
- 打字峰值 **11 次/秒**（真实日志统计）→ 峰值约 35~40% 单核，8 核机器约 4~5% 总 CPU。
- **空闲为 0**：按键触发、非轮询，粒子散尽后帧循环自停。
- **只在走像素回落的 App 里截屏**；终端 / TextEdit / Safari 等走 AX，一次都不截。

两条反直觉但很关键的事实：

1. **截取开销几乎与面积无关，存在约 16 ms 固定开销**（窗口服务器往返）：
   200×60 要 16.4 ms、560×140 要 17.9 ms、整窗 30 ms。所以「只截一小块」省不下多少，
   反而引入换行/跨区点击漏检的风险 —— 不划算。
2. 若要压开销，唯一有效的一档是 `nominalResolution`（帧降 1x）：截取与差分都减半，
   但插入符 2~8px 宽→1~4px、字体高 34px→17px，逼近 `pmCaretMinRunPx = 12` 的下限，
   **小字号会漏检**，必须连带重调阈值 + 重跑用例。默认不做这个取舍。

隐私：帧只在内存里差分后丢弃，全工程无网络调用，日志只记坐标与形状、不含画面。

## 环境坑

- **ad-hoc 签名每次重编译 cdhash 都会变**，辅助功能与屏幕录制两项授权都得重新勾选。
  开发时直接跑 `macos/build/PowerMode.app/Contents/MacOS/PowerMode`，可继承终端已有授权。
- 诊断日志：`~/Library/Logs/PowerMode.log`（运行 + 取点来源）、
  `~/Library/Logs/PowerModeDump.log`（无障碍树，含同 bundle 的子进程）。
- 微信的 UI 在 `WeChatAppEx` 子进程里，只看主进程会误判为「没有 AX 树」。
- **核对「跑着的二进制是哪一版」不要用 `strings` / `grep` 搜中文短字面量**，有假阴性
  （`缩放`、`取点来源：` 在用却搜不到，`候选`、`菜单` 能搜到）。可靠办法：
  `Info.plist` 版本号 + 二进制 mtime 晚于所有源码 mtime + 长字面量在位，三处交叉判断。
- 沙箱里 `ps` 可能被拒（报 `operation not permitted`），别据此断定「进程没运行」，
  用 `pgrep` 复核。

## 代码风格

注释用中文，解释「为什么这么做」而不是复述代码。凡是依赖系统内部行为的地方
（例如为什么必须过滤「由亮变暗」的竖条、为什么中位数比平均值合适）都要写清原因，
否则后来者容易当成冗余代码删掉。
