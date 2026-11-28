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

动效参数与主题存储由以下接口统一提供，全局反馈、试打窗口和动效工作台必须共享 `MotionThemeStore.shared`：

```swift
enum MotionPart: String, CaseIterable { case paw, head }

struct MotionSettings: Codable, Equatable {
    var pawSize: Double = 19
    var headSize: Double = 96
    var pawDuration: Double = 0.62
    var headDuration: Double = 2.4
}
```

参数范围：

| 字段 | 范围 |
| --- | --- |
| `pawSize` | `8...64 pt` |
| `headSize` | `40...160 pt`，表示探头区域宽度 |
| `pawDuration` | `0.2...2 s` |
| `headDuration` | `0.6...5 s` |

`HeiziVisualState` 为旧调用保留默认参数。绘制时按部位读取 `MotionThemeStore` 图片，没有图片时分别回退内置矢量图。主题图片必须保持 alpha、原始方向和比例，猫头必须在插入点上方完成现有探出、停留和缩回，并受最大尺寸与屏幕边缘约束。

`.cutepower` 主题包可携带替换图片。导入采用先验证后提交，失败时必须保留旧状态。图片只接受静态 PNG/JPEG，推荐透明 PNG。

## 动效工作台

工作台入口使用以下稳定签名：

```swift
MotionStudioWindow(
    store: MotionThemeStore,
    onTryTyping: @escaping () -> Void
)
```

菜单与试打窗口打开同一个 `MotionStudioWindow` 实例。工作台预览必须构造真实 `HeiziVisualState`，并按同一时间线调用生产绘制路径。`--studio` 只打开工作台，普通启动仍打开试打窗口。

## 构建与验证

```bash
Tests/heizi-runtime-tests.sh
Tests/heizi-ime-tests.sh
Tests/render-preview.sh /tmp/cute-power-render-preview.png
Tests/heizi-art-preview.sh /tmp/cute-power-demo.gif
./build.sh
```

发布元数据必须保持：

| 字段 | 值 |
| --- | --- |
| 产物 | `build/CutePower.app` |
| 可执行文件 | `CutePower` |
| Bundle ID | `io.github.sunpcm.cute-power` |
| 显示名 | `cute power` |
| 版本 | `0.2.0 (2)` |

构建脚本会核对部署版本、App 元数据和严格签名。修改输入处理、计数边界或重置条件时还要手工复测真实中文输入法的 marked text、候选选择、多字提交、退格与超长插入。修改主题时还要复测两个部位的替换、回退、导入失败回滚、透明图片方向和跨机器导入。

## 隐私约定

- 不把试打正文写入文件、偏好、日志、缓存或网络请求。
- 不保存历史试打样本。
- 不记录用户在其他应用中的内容。
- 试打窗口和动效工作台必须独立于全局辅助功能授权工作。
- 不增加屏幕录制或不必要的输入监控权限。
