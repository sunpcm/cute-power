# .cutepower 文件与网页预览

`renderer/validate.ts` 的 `validateTheme(bytes)` 是 Node 与浏览器共用的同步入口。成功返回 `{ version, layers: { paw, head }, images }`，其中 `images` 是以大写 UUID 为键的 Map。失败抛中文 Error。解析只生成内存中的预览模型，存储和下载仍使用上传时的原字节。

## 文件格式

文件为 UTF-8 JSON，顶层包含 `format: "cute-power-motion-theme"`、整数 `version`、`settings`、`images`。客户端本地状态文件不能用于发布。

| 版本 | 设置和图片 | 实物 |
| --- | --- | --- |
| v1 | `pawSize`、`pawDuration`、`headSize`、`headDuration` 映射为各一个静止 classic 层。图片按 `part` 绑定 | 单测构造旧版输入 |
| v2 | `settings.layers.paw` 和 `head` 为按绘制顺序排列的图层数组。静态图片按 `layerID` 绑定 | [双爪同行](../official/double-paw.cutepower) 等四份 |
| v3 | 在 v2 上增加独立的透明度、缩放关键帧和位置缓动 | [星星的抛物线](../official/keyframed-star.cutepower) |
| v4 | 可混排静态层和 PNG 序列层。序列图片的 `layerID` 指向帧 UUID | [三帧练习曲](../official/png-sequence.cutepower) |

每组 1～8 层。图层和帧共用一个 UUID 命名空间。每个图层必须提供 `id`、`size`、`duration`、`delay`、`path` 和 `effect`。

- 普通组 paw 的尺寸为 8～64，时长 0.2～2 秒。连击组 head 的尺寸为 40～160，时长 0.6～5 秒。延迟范围为 0～2 秒。
- `path` 的 start、control、end 各含 x 和 y，范围 −160～160，右下为正。按二次贝塞尔求值。位置参数可用 linear、easeIn、easeOut、easeInOut，默认 linear。
- `effect` 为 classic、pop 或 fade。可省略的 `appearanceProbability`、`fadeInFraction`、`fadeOutFraction` 默认分别为 1、0.22、0.32，范围 0～1，淡入淡出占比之和不超过 1，允许一次浮点舍入。
- `opacityKeyframes` 和 `scaleKeyframes` 各含四个 `{time,value}`。时间从 0 严格递增至 1，值分别为 0～1 和 0～2。分段线性插值，各自覆盖同名效果通道，位置缓动不会改变轨道时间。
- `frames` 缺省或空数组表示静态层。序列层有 2～32 个 `{id,holdMilliseconds}`，单帧停留 1～5000 整数毫秒。仍需合法的 duration 字段，播放时使用停留时间之和。延迟只应用一次，整层共享路径、缩放、透明度。按数组顺序播放一次，帧区间左闭右开。

### 图片与限制

每张图片含显示名 `name`、标准 Base64 `data` 和对应版本的标识字段。只使用内嵌数据。静态层允许单张 PNG 或 JPEG，缺图时按分组绘制金爪或黑猫。序列帧全部必须有图，只接受同层同尺寸的单张 PNG，不接受 APNG。拒绝重复图片、悬空标识、路径式名称、伪造文件头、截断和拼接。PNG 校验分块、CRC、方向和尺寸。Node 24 还对 IDAT 做限长解压并检查扫描行长度和过滤器。JPEG 同步检查标记、尺寸、量化表、霍夫曼表和扫描段结构。浏览器在播放前逐张实际解码，失败展示错误。

| 限制 | 上限 |
| --- | --- |
| 整个主题 | 32 MiB |
| 单张图片、图片总量 | 8 MiB、20 MiB，按 Base64 解码后的文件字节计 |
| 源图边长、单图像素 | 8192、2400 万 |
| 主题内序列累计像素 | 32 × 1024²，按每次引用的源图计 |
| 网页所有图片累计像素 | 48 × 1024² |

### 与 macOS 的差异

依据仓库当前的 [MotionThemeStore.swift](../../Sources/Core/MotionThemeStore.swift)、[HeiziRhythm.swift](../../Sources/Core/HeiziRhythm.swift)、[HeiziVisualState.swift](../../Sources/Core/HeiziVisualState.swift) 和 [HeiziArtwork.swift](../../Sources/UI/HeiziArtwork.swift)。

- 网页按各版本正式导出结构校验，拒绝重复键、未知字段、显式 null、v1 混搭分层结构、v2 混搭自定义曲线等输入。Swift 解码部分手写变体时可能更宽松。
- 网页另设总像素限制，以源文件字节计算总量。桌面会用 ImageIO 归一化部分图片，并核对处理后的总量。同步检查不会完整解码 JPEG 熵编码，也不复刻 ImageIO 的颜色、方向和编码器行为。格式通过仍需用目标客户端回读。
- 网页以虚拟光标为原点、按可见内容缩放取景，保留光标下边界规则。屏幕边缘碰撞、真实应用光标定位、钢琴乐句手势和声音不在预览范围内。Canvas 与 Core Graphics 在抗锯齿、色彩和插值上可能不同。网页按单调时钟取样，短于刷新周期的帧可能跳过。
- macOS 版本兼容性取决于接收方构建。v3 需要构建 10 或更新版本，v4 需要含序列帧支持的构建 11 或更新版本。

## 播放器与试打

`@/renderer/ThemePlayer` 默认导出客户端组件，传同源 `src="/api/themes/…/file?version=…"` 或本地 `bytes`。同时提供时优先 bytes。可传 title 和 className。

- `card` 默认模式。进入视口才读取文件。封面与悬停演示固定展示概率大于零的候选层，优先选择有序列或自定义连击图案的分组。逐层检查延迟后的时间点、轨道关键点和每帧中点，选一个可见时刻。透明帧的识别采用 32 × 32 缩略采样。封面居中取景，悬停或聚焦时展示整条路径，系统要求减少动态效果时保留静态封面。离屏取消读取和动画，关闭位图并缩小画布。
- `cover` 只显示透明背景的静态封面。卡片和封面将图片长边缩至最多 320 像素。
- `interactive` 提供普通组、连击组单独演示、深浅背景和本地试打。每次实际触发按图层概率抽取一次，最多保留每组 32 个触发实例。图片长边最多 1024 像素。重新试打会清空文字、连击和在播实例，恢复封面并聚焦试打框。
- 试打仅监听本组件中无 name 的文本框，不挂全局键盘监听。输入间隔小于 35 毫秒合并，超过 2 秒重新计数，第 8 次同时触发两组，持续输入不会重复触发连击组。退格最短间隔 240 毫秒，只给轻反馈。组合输入只在 compositionend 有上屏内容时计一次，取消候选不计。粘贴不计。文字不进入播放器状态、表单、存储、URL、日志或请求。

## 固定时刻复核

以触发时刻为 0，单位毫秒。位置是图层中心相对虚拟光标的坐标。首个采样点即使透明，也已经选中正确帧。

| 文件和分组 | 时刻 | 采样结果 |
| --- | ---: | --- |
| png-sequence / paw | 79.99、80 | 尚未开始，随后为 frame-10.png |
| 同上 | 179.99、180 | frame-10.png 切到 frame-2.png |
| 同上 | 280 | 进度 0.5，位置 (45.75, −79.625)，透明度 0.825，缩放 1.095 |
| 同上 | 379.99、380 | frame-2.png 切到 frame-1.png |
| 同上 | 479.99、480 | 最后一帧结束，480 时无图层 |
| keyframed-star / paw | 125、300、370 | 起始缩放 0.55，300 时透明度 1，370 时缩放 1.26 |
| 同上 | 562.5、1000 | 进度 0.5 与序列中点一致，1000 时无图层 |
| comboFirework / head | 280、300、330、630 | 三枚星依次进入，630 时猫与三枚星均为全不透明 |

从 web 目录运行以下命令。浏览器脚本使用现有 tsx 依赖树里的 esbuild 在内存打包，Playwright 以离线模式运行，可选参数依次为 Chromium 可执行路径和已存在的截图目录。

```sh
npx --no-install vitest run tests/engine-format.test.ts tests/engine-motion.test.ts
node scripts/art-browser.mjs
```

[官方目录](../official/catalog.json) 收录 3 份客户端内置、3 份文档示例和 6 份原创。前六份与来源逐字节一致。原创由 [本地绘图脚本](../scripts/art-catalog.mjs) 使用固定 ID、矢量路径和 sharp 生成，主题文件只含嵌入式图片。维护者可在 web 目录执行 `node scripts/art-catalog.mjs` 重新生成六份原创和目录。已入库主题依赖文件摘要，修改画稿后应按新版本发布，避免直接覆盖已入库的同名素材。
