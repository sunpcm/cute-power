# cute power

[cute power](https://github.com/sunpcm/cute-power) 是一个 macOS 中文输入节奏小工具。应用显示名与所有用户可见品牌均为 **cute power**，项目公开派生自 [sqlsec/powermode-mac](https://github.com/sqlsec/powermode-mac)，保留 MIT 许可。

![cute power 试打与探头示意](docs/typing-demo.gif)

*离屏示意，取词、连击与探头节奏以实际 App 为准。*

## 试试手感

启动后直接在“cute power”窗口切到中文输入法。输入 `nihao`，按空格选出“你好”，光标上方会留下一枚爪印。连续确认 8 个词，每两次间隔不超过 2 秒，猫头会从插入点上方探出。试打窗口无需辅助功能授权。

菜单里的“动效工作台”和试打窗口底部的“动效工作台”会打开同一个工作台窗口。工作台可调整爪印尺寸、猫头区域宽度和两段动画时长，也可分别替换爪印与猫头图片。预览和实际打字使用同一套动效。

## 两种节奏

| 模式 | 连续 8 次的计数单位 | 边界 |
| --- | --- | --- |
| 内置试打 | 已确认上屏。一次提交多个字只计一次 | 候选阶段不计，退格只在字符确实被删除时轻反馈 |
| 系统级输入 | 可观测的物理击键 | 只能跟随按键，无法识别其他 App 里的中文选词和最终上屏 |

内置试打保留系统输入法的拼音、候选和选词流程，只有按空格或选词上屏后才增加次数。授权辅助功能后，系统级模式跟随物理按键；相邻两次超过 2 秒或插入点不可得时会中断。它不能判断其他 App 输入法最终提交了哪些文字。

## 设计师交付

![动效工作台中放大两倍的猫头、播放进度与素材面板](docs/motion-studio.png)

1. 从菜单栏的爪印或试打窗口打开“动效工作台”，选择“爪印”或“猫头”。
2. 调整界面中的“尺寸”和“时长”，在预览区点“播放”，或拖动时间轴逐帧检查。
3. 点“替换”选择图片，或把图片直接拖入对应素材卡片。推荐透明 PNG，也支持静态、已正确编码方向的 PNG/JPEG。
4. 用“导出…”生成一个 `.cutepower` 文件交给接收方。接收方用“导入…”载入；导入失败不会破坏当前主题，图片会随主题包一起移动。
5. 点“进入试打”检查实际输入节奏。预览和实际打字使用同一套动效。

图片保持透明、方向和比例。爪印尺寸范围是 `8...64 pt`，猫头区域宽度范围是 `40...160 pt`，爪印动画范围是 `0.2...2 s`，猫头动画范围是 `0.6...5 s`。猫头会在插入点上方完成探出、停留和缩回，不覆盖输入法候选。任一部位没有替换图片时单独回退到内置矢量图。

## 权限与隐私

| 能力 | 需要辅助功能 |
| --- | --- |
| 试打窗口与动效工作台 | 否 |
| 系统级爪印与探头 | 是 |

没有辅助功能授权时不会注册全局按键监听。授权后，系统级模式只在本 App 能取得当前文本插入点时显示反馈。试打窗口不记录正文，项目不使用屏幕录制、输入监控或网络权限。工作台和预览也不需要额外系统权限。

## 构建

需要 macOS 12 或更高版本和 Xcode Command Line Tools。构建目标会从 `Resources/Info.plist` 读取 `LSMinimumSystemVersion` 并核对 Mach-O。

```bash
xcode-select --install
git clone https://github.com/sunpcm/cute-power.git
cd cute-power
./build.sh
```

产物为 `build/CutePower.app`，可执行文件仍为 `CutePower`，Bundle ID 仍为 `io.github.sunpcm.cute-power`，显示名严格为 `cute power`。当前版本为 `0.2.0 (2)`。构建使用 ad-hoc 签名，不需要开发者证书。

```bash
./build.sh --run
./build.sh --dmg
./build.sh --universal --dmg
open build/CutePower.app --args --studio
```

`--universal` 同时构建 Apple Silicon 与 Intel slice，逐个核对 macOS 12.0 后合并并签名。`--studio` 只打开动效工作台，便于 QA 与设计交付。

## 复测

```bash
Tests/heizi-runtime-tests.sh
Tests/heizi-ime-tests.sh
Tests/motion-theme-tests.sh
Tests/render-preview.sh /tmp/cute-power-render-preview.png
Tests/heizi-art-preview.sh /tmp/cute-power-demo.gif
./build.sh
```

合成测试覆盖节奏、命中尺寸、屏幕边界、图片回退接口和试打提交边界。真实第三方中文输入法、辅助功能授权、多显示器与图片导入导出仍需按发布清单手工验收。

开发约定见 [CONTRIBUTING.md](CONTRIBUTING.md)，版本变化见 [CHANGELOG.md](CHANGELOG.md)。
