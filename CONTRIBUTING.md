# 贡献指南

cute power 是从 [sqlsec/powermode-mac](https://github.com/sqlsec/powermode-mac) 公开派生的 macOS App，保留 MIT 许可。应用显示名和所有用户可见品牌均为 `cute power`。

## 环境

- macOS 12 或更高版本
- Xcode Command Line Tools，提供 `swiftc`、`codesign` 与 `vtool`
- Bash 3.2 或更高版本

仓库不使用 Xcode 工程文件。`build.sh` 把 `Sources/` 编译为一个 App 二进制，并按 `Info.plist` 固定 macOS 12 部署目标。

## 目录

```text
Sources/App/       应用入口、菜单栏、偏好与系统级输入控制
Sources/Core/      节奏、视觉状态、主题存储与基础数据
Sources/Caret/     系统级 AX 插入符定位
Sources/UI/        叠加层、原生中文试打窗口、动效工作台与绘制
Resources/         Info.plist、图标、内置主题与图层素材
Tests/             离屏渲染、运行时和本地 IME 合成验证
docs/              工作台截图、离屏演示、示例主题与制作配方
```

`HeiziTryWindow`、`HeiziVisualState`、`heizi-runtime-tests` 等文件名和类型名是兼容接口。品牌变化不要求改动它们。

## 共同接口

全局反馈、试打窗口和动效工作台共享 `MotionThemeStore.shared`。`store` 是持久化和导入导出的单一写入端，`render` 只读取已验证快照，UI 不另存动画状态。

主题分为爪印和猫头两个“动效分组”。每组保留 `1...8` 个图层，每层独立保存图片、尺寸、时长、延迟、效果和二次曲线路径。图片以图层 ID 关联，没有自定义图片的层回退对应类别的内置美术。

效果配置在图层上，用户可见名称为“经典”“快进快出”“淡入淡出”。不要用分组级效果覆盖逐层设置。

| 路径点 | 含义 |
| --- | --- |
| 起点 | 相对该层光标附近默认位置的入场位移 |
| 控制点 | 二次曲线的牵引点，曲线通常不经过该点 |
| 终点 | 相对该层默认位置的退场位移 |

路径坐标为层相对位移，`x` 向右为正，`y` 向下为正，每轴限制在 `-160...160 pt`。同组各层按 `delay` 独立开始，相同延迟同时播放，不同延迟错时播放。不得按图层数组顺序自动串播，整组时长取 `max(delay + duration)`。

| UI 字段 | 范围 |
| --- | --- |
| 爪印尺寸 | `8...64 pt` |
| 探头宽度 | `40...160 pt` |
| 爪印单层时长 | `0.2...2 s` |
| 猫头单层时长 | `0.6...5 s` |
| 延迟出现 | `0...2 s` |
| 出现概率 | 面板输入 `0...100%`，主题中以 `0...1` 保存 |
| 时长和延迟的输入单位 | s 或 ms，文件中按秒保存。切换显示单位时保留原值 |
| 淡入时长、淡出时长 | 两段之和最多等于单层时长。主题以单层时长的比例保存 |
| 透明度 / 缩放关键帧 | 各四个点，时间从 0 到 1 严格递增，首尾固定。透明度值 0–1，缩放值 0–2，面板显示为百分数 |

构建 10 检查当前导出作品。存在自定义关键帧或非线性位置缓动时写 v3，其余写 v2。v1 的每分组单图映射到该分组第一层。加载本地状态时也要保留恢复快照里的曲线。导入须完整校验后再提交，失败保留原作与快照。

渲染时先扣除该层延迟，以该层进度独立采样透明度和缩放。开启的轨道在线性插值后取代原动效的对应属性。位置缓动只映射二次路径的时间参数。临近边界时，实际显示的缩放仍受画布空间和光标位置限制。

图片只接受一张静态单帧 PNG/JPEG，推荐透明 PNG。图片随主题自包含，导入后不得依赖原路径。

### 添加可由工作台复刻的内置主题

1. 在工作台以默认图层起步，用现有控件做出两组动作。将导出的 `.cutepower` 放到 `Resources/BuiltInThemes/`。使用新图片时，将对应的单帧 PNG 放进 `Resources/BuiltInAssets/`，让设计师能从“选择素材”拿到同一张图。
2. 在 `Sources/Core/BuiltInMotionLibrary.swift` 登记主题、默认预览分组和所需的新素材，并将新增资源加入 `build.sh` 的拷贝清单。浏览主题使用独立预览状态，点击“应用主题”才写入当前作品和恢复快照。
3. 在制作配方里记录每层的素材、效果、尺寸、概率、时长、延迟及三个路径点。淡入、淡出按面板显示的秒数记录。已有三套主题提供了可对照的例子。[制作配方](docs/preset-recipes.txt)
4. 在 `Tests/built-in-motion-tests.swift` 的主题列表及对应配方中加入新主题，运行 `Tests/built-in-motion-tests.sh`。脚本通过工作台模型逐项搭建，删除制作端的主题库后再导入导出的文件，核对图层顺序、参数、图片像素及固定概率样本下的渲染。界面验收还需在打包后的 App 中实际选素材、输入数值，并用“导出…”和“导入…”走一遍文件对话框。

## 动效工作台

工作台入口使用以下稳定签名：

```swift
MotionStudioWindow(
    store: MotionThemeStore,
    onTryTyping: @escaping () -> Void
)
```

菜单与试打窗口打开同一个 `MotionStudioWindow` 实例。工作台预览必须构造真实 `HeiziVisualState`，并按同一时间线调用生产绘制路径。`--studio` 只打开工作台，普通启动仍打开试打窗口。

设计师可拖动工作台标题栏移动窗口。运动路径编辑需支持在画布直接拖动起点、控制点和终点，并保留三个点的坐标输入框用于精确调整。应用窗口可按 `Cmd+Q` 退出，菜单栏爪印菜单的“退出”项也必须保留。

图层面板以“图层 · 爪印”或“图层 · 猫头”为标题。`+` 新建一层，达到 8 层后禁用。选中层后通过“替换当前层”选择一个文件，或拖入一个文件替换当前层，不存在批量添加。编辑器使用“动效”“爪印尺寸”“探头宽度”“单层时长”“延迟出现”和“运动路径”等现有标签。

新建、删除、替换、恢复和 v1 迁移都必须走同一 store 校验与生产绘制接口。预览用真实 `HeiziVisualState` 播放整组时间线，不能由 UI 自行模拟延迟或串播。

## 构建与验证

```bash
Tests/heizi-runtime-tests.sh
Tests/heizi-ime-tests.sh
Tests/motion-theme-tests.sh
Tests/built-in-motion-tests.sh
Tests/piano-melody-tests.sh
Tests/render-preview.sh /tmp/cute-power-render-preview.png
Tests/heizi-art-preview.sh /tmp/cute-power-demo.gif
./build.sh
```

当前构建元数据必须保持：

| 字段 | 值 |
| --- | --- |
| 产物 | `build/CutePower.app` |
| 可执行文件 | `CutePower` |
| Bundle ID | `io.github.sunpcm.cute-power` |
| 显示名 | `cute power` |
| 版本 | `0.4.0 (10)` |
| 发布状态 | [GitHub 正式版 v0.4.0](https://github.com/sunpcm/cute-power/releases/tag/v0.4.0) |
| `.cutepower` 写出格式 | v2、v3，依据作品使用的功能选择 |
| `.cutepower` 读取格式 | v1、v2、v3 |

构建脚本会核对部署版本、App 元数据和严格签名。修改输入处理、计数边界或重置条件时还要手工复测真实中文输入法的 marked text、候选选择、多字提交、退格与超长插入。

修改主题时，复测 8 层上限、逐层效果、同延迟与错延迟播放、相对路径方向和透明图片方向。兼容性验收覆盖 v1 读入，以及 v2、v3 在另一台 Mac 上导入。用下面的 v3 示例核对两条曲线、位置缓动与毫秒数，再关闭两条自定义轨道并把位置缓动改回线性，重新导出应得到 v2。另用损坏的主题验证导入失败后当前作品和恢复快照均可用。[v3 验收示例](docs/keyframed-star.cutepower)

## 隐私约定

- 不把试打正文写入文件、偏好、日志、缓存或网络请求。
- 不保存历史试打样本。
- 不记录用户在其他应用中的内容。
- 试打窗口和动效工作台必须独立于全局辅助功能授权工作。
- 不增加屏幕录制或不必要的输入监控权限。
