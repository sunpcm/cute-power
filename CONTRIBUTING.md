# 贡献指南

cute-power 是一个从 [sqlsec/powermode-mac](https://github.com/sqlsec/powermode-mac) 公开派生的 macOS App，保留原项目的 MIT 许可。应用显示名为 cute-power，试打主题名为“小黑子”。

## 环境

- macOS 12 或更高版本
- Xcode Command Line Tools，提供 `swiftc` 与 `codesign`
- Bash 3.2 或更高版本

仓库不使用 Xcode 工程文件。`build.sh` 将 `Sources/` 编译为一个 App 二进制。

## 目录

```text
Sources/App/       应用入口、菜单栏、偏好与系统级输入控制
Sources/Core/      粒子、配色和预设
Sources/Caret/     系统级 AX 插入符定位
Sources/UI/        叠加层、授权面板与原生中文试打窗口
Resources/         Info.plist 和图标
Tests/             离屏渲染预览与本地 IME 合成行为验证
```

原生试打窗口定义在 `Sources/UI/HeiziTryWindow.swift`。源类名 `HeiziTryWindow` 是稳定的实现接口，产品名变更不要求重命名它。

## 构建

```bash
./build.sh
./build.sh --run
./build.sh --dmg
```

默认产物为 `build/CutePower.app`。脚本按本机架构和 `Info.plist` 的 `LSMinimumSystemVersion` 显式设置编译目标，并用 `xcrun vtool` 核对 Mach-O 的 `LC_BUILD_VERSION`。随后写入独立暂存 App、使用 ad-hoc 签名并执行 `codesign --verify --strict`。签名或部署版本校验失败必须让构建失败，不要捕获并忽略错误。同一工作树的 App 与 DMG 构建由持久锁文件上的系统 `lockf` 串行执行，失败时只清理本次暂存与备份。

发布元数据必须保持：

| 字段 | 值 |
| --- | --- |
| 产物 | `build/CutePower.app` |
| 可执行文件 | `CutePower` |
| Bundle ID | `io.github.sunpcm.cute-power` |
| 显示名 | `cute-power` |

## 验证

修改输入处理、计数边界或重置条件时运行：

```bash
Tests/heizi-runtime-tests.sh
Tests/heizi-ime-tests.sh
```

节奏测试覆盖 8 次连续事件与 2 秒停顿；IME 测试使用真实隐藏窗口层级、合成 marked text 和 `insertText`，验证提交边界、插入点与自动重复。它们不能证明具体第三方中文输入法的候选 UI、快捷键或系统版本行为。涉及真实输入法变化时，按 README 中的手工步骤复测，并在交付说明中明确哪些结果是合成测试、哪些是真实输入法测试。

修改粒子渲染时运行：

```bash
Tests/render-preview.sh /tmp/cute-power-render-preview.png
Tests/heizi-art-preview.sh /tmp/cute-power-heizi-demo.gif
```

## 输入约定

- 拼音与候选阶段属于 `setMarkedText`，不产生反馈。
- 最终提交走 `insertText`，一次多字提交只产生一次反馈。
- 退格只在文本长度真实减少时产生一次轻反馈；组合态内退格不计算。
- 粘贴、撤销和超长插入不制造连续反馈。
- 探头要求相邻事件间隔不超过 2 秒。内置试打按 8 次确认上屏计数，多字提交算一次；系统级按 8 次可观测合格物理击键计数，无法区分中文候选选词。
- 试打窗口只显示 `updateStreak(_:didPeek:)` 的结果，不自行累计，也不自行判断探头。
- 插入或输入法自身造成的 selection 变化不重置；窗口、焦点、快捷键和用户移动插入符时才重置。
- 回调坐标使用 Cocoa 全局屏幕坐标，原点在主屏左下角。
- 位置不可得时不要猜测或退回鼠标位置。

## 隐私约定

- 不把试打正文写入文件、偏好、日志、缓存或网络请求。
- 不保存历史试打样本。
- 不记录用户的其他应用内容。
- 内置试打窗口必须能独立于全局辅助功能授权工作。
- 提交前检查文档和测试，不包含本机私有路径、会话内容或内部执行流程。

## 提交

提交信息使用简洁的祈使句，例如 `修正中文上屏计数`。提交前至少运行受影响的测试与 `./build.sh`，确认产物名、Bundle ID、签名校验和实际改动范围一致。
