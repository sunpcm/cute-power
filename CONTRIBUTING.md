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
Resources/         Info.plist 和图标
Tests/             离屏渲染、运行时和本地 IME 合成验证
docs/              README 使用的离屏示意 GIF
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

`.cutepower` 写出 v2。v2 包含逐层配置和逐层图片，需要 `0.3.0` 或更高版本接收。`0.3.0` 读取端同时接受 v2 和 `0.2.0` 的 v1。v1 的每分组单图映射到该分组第一层，再次导出写 v2。导入必须先完整校验再提交，失败保留旧主题并清理临时图片。

`0.3.1 (4)` 是本地试用补丁版。App 版本提升不改变 `.cutepower` 兼容边界，v2 的接收版本仍为 `0.3.0` 或更高，v1 仍由 `0.3.0` 起读取。

图片只接受一张静态单帧 PNG/JPEG，推荐透明 PNG。图片随主题自包含，导入后不得依赖原路径。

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
| 版本 | `0.3.1 (4)`，本地试用版 |
| `.cutepower` 写出格式 | v2 |
| `.cutepower` 读取格式 | v2、v1 |

`0.3.1 (4)` 当前是未发布的本地试用版本，主题兼容边界仍从 `0.3.0` 起算。构建脚本会核对部署版本、App 元数据和严格签名。修改输入处理、计数边界或重置条件时还要手工复测真实中文输入法的 marked text、候选选择、多字提交、退格与超长插入。修改主题时还要复测 8 层上限、逐层效果、同延迟与错延迟播放、相对路径方向、导入失败回滚、透明图片方向、v1 读入与 v2 跨机器导入。

## 隐私约定

- 不把试打正文写入文件、偏好、日志、缓存或网络请求。
- 不保存历史试打样本。
- 不记录用户在其他应用中的内容。
- 试打窗口和动效工作台必须独立于全局辅助功能授权工作。
- 不增加屏幕录制或不必要的输入监控权限。
