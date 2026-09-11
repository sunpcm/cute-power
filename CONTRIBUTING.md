# 贡献指南

感谢有兴趣参与改进！本文档说明本地开发、调试、测试与打包流程。

## 环境要求

- macOS 12 及以上
- Xcode 命令行工具（`xcode-select --install`），只需要 `swiftc`
- 生成菜单栏图标时需要 Python 3 + Pillow（可选，图标已入库）

不需要 Xcode 工程文件，`build.sh` 直接调 `swiftc` 编译。

## 目录结构

```
Sources/
  App/        应用层：入口、主控制器、菜单栏、偏好存储、日志、版本
  Core/       与平台无关的部分：风格预设、配色、粒子模型与迸发
  Caret/      插入点定位：纯 AX 通道
  UI/         渲染：叠加窗口、粒子绘制与符号字形缓存
Resources/    Info.plist、AppIcon.icns、菜单栏模板图标
Tests/        渲染预览台（合成用例已随像素取点链路移除）
Tools/        一次性工具（菜单栏图标生成器）
icon/         原始设计稿（icns / svg / 1024px / 尺寸测试图），不参与构建
```

## 构建与运行

```bash
./build.sh          # 构建到 build/PowerMode.app
./build.sh --run    # 构建后直接启动
./build.sh --dmg    # 额外打包成 dmg
```

版本号只有一个来源：`Resources/Info.plist` 的 `CFBundleShortVersionString`。
`build.sh` 会把它读出来写进输出，源码里不再抄一份。

## 测试

| 命令 | 内容 | 是否进日常回归 |
| --- | --- | --- |
| `Tests/render-preview.sh` | 把一簇粒子渲染成 PNG，肉眼核对爱心/圆点画法 | ✅ 改渲染后跑一次看图 |

`render-preview.sh` **独立编译运行，不动 `build/PowerMode.app`**，因此不会改变签名、也就不会
推翻已授予的权限——这是刻意设计的，因为重新编译一次就要用户重新授权一次。

> 说明：早期版本曾有一条「像素取点」链路（读屏幕、按插入符闪烁差分找光标），配套 13 条
> 合成用例、实机连拍验证、性能基准等测试资产。这些都已随该链路一起移除——本 App 现在只走
> 纯 AX 方案，不需要屏幕录制授权，也不再有那些测试脚本。

## 权限

只需要一项授权，记在系统设置 → 隐私与安全性里：

| 权限 | 用途 |
| --- | --- |
| 辅助功能 | 全局监听按键（`NSEvent` 全局监视器）；读取 AX 无障碍信息 |

App 用 ad-hoc 临时签名，**每次重新编译签名都会变**，授权需要重新勾选。需要反复验证改动时
可以直接跑二进制，让它继承终端已有的授权：

```bash
build/PowerMode.app/Contents/MacOS/PowerMode
```

### 授权会「看起来还在、其实已经失效」

ad-hoc 签名的身份就是二进制的 cdhash。重新编译之后 cdhash 变了，系统设置里那个条目还在、
开关也还亮着，但授权已经对不上号，`AXIsProcessTrusted()` 会返回 false。这种状态下 App 起来后是
**完全没有效果**的（监听根本没装上），很容易被误判成「特效坏了」。
这种情况会明确暴露出来：

- 菜单栏图标变成感叹号，悬停提示写明缺的是哪一项
- 日志出现 `权限不足：特效不会生效。辅助功能=未授权`
- 如果用户是启动之后才去系统设置里打开开关的，会补一行 `授权就绪：监听已装上`

失效之后要在列表里把 PowerMode **删掉再重新添加**；只把开关关掉再打开经常不生效，
因为条目里存的仍然是旧签名的要求。

**先确认「跑的是哪一版、权限齐不齐」再排查**：菜单最底部那行 `版本 x.y.z（构建 N）` 点开会弹出
二进制路径、构建时间、授权的实时状态、最近一次取点来源。能排掉一半的假故障。
注意**重编译不会影响已经在跑的进程**，它用的是旧二进制，要退出重开才会换到新版。

### 想让授权不再随重新编译失效

三种做法，按省事程度排：

1. **调试期直接跑二进制**（上面那条命令）。权限继承自终端，重编译多少次都不用管；
   代价是它不算一个独立 App，关掉终端就没了。
2. **换一个稳定的签名身份**：在「钥匙串访问 → 证书助理 → 创建证书」里建一个「代码签名」类型的
   自签名证书，把 `build.sh` 里的 `--sign -` 换成 `--sign <证书名>`。这样授权记录的是
   证书 + bundle id，不再跟 cdhash 走，重编译后依然有效。
   （若 `codesign` 报 `unable to build chain to self-signed root`，在钥匙串里把这张证书的
   信任设置改成「始终信任」即可。）
3. **固定版本长期使用**：打包一份放进 `/Applications`，在系统设置里授权一次，之后不再重编译。

## 调试通道

- `~/Library/Logs/PowerMode.log`：启动状态、授权情况、每次取点的来源。
  与取点相关的几类行：
  - `取点来源：文本插入点（…）`——实际走的是哪一档 AX 通道。
  - 取点失败时还会附一条节流过的 `取点失败（AX 层未命中）`，附上每层试过的轨迹。
- 菜单里的 `版本 x.y.z（构建 N）` 项弹窗里有最近一次取点的来源，与日志互相印证。

## 渲染与符号字形

`Sources/UI/ParticleRenderer.swift` 把粒子画到 `CGContext` 上，单独抽出来就是为了能脱离窗口验证。

改渲染后请跑：

```bash
Tests/render-preview.sh /tmp/preview.png && open /tmp/preview.png
```

它会用真实代码路径（`spawnBurst` + `ParticleRenderer`）渲染出 5 种形状（圆点 / 爱心 / 星形 / ¥ / $）的分档、
以及一簇粒子压在正文上的效果，并推进 10 帧物理。**重点确认爱心与货币符号是正立的**：
叠加窗口是 `isFlipped`，Core Graphics 的字形路径是 y 向上定义的，直接填路径会画出一个倒过来的字符，
`ParticleRenderer.draw` 的 `flipped` 参数就是干这个的。

几个数字都是实测的，改之前先想清楚依据：

- 符号形状可读下限 **6px**（`heartMinSize`）：再小一档，空心 `♡` 的笔画不到 1px，星形和货币符号也糊。
- 空心 `♡` 墨量 **9.8%**、实心 `♥` **32.2%** → 所以默认让空心占七成，这是「不遮字」的根据。
- 爱心倾角量化到 **6°**（`tiltStep`）：同一档倾角能复用同一份字形轮廓路径缓存。
  星形和货币符号不倾斜——符号倾斜了反而难认，所以 `makeParticle` 里只在爱心时取倾角。
- 配色走的是 **HSL** 而不是 `NSColor(hue:saturation:brightness:)` 的 HSB。原版写的是
  `hsla(h,100%,L%,1)`，把 50%~80% 当 HSB 亮度喂进去会整体偏亮偏淡。

## 菜单栏图标

`Resources/MenuBarIcon.png`(18px) 与 `@2x`(36px) 是**生成**出来的，不是手绘：

```bash
python3 Tools/make-menu-bar-icon.py
```

它按原始设计稿（`icon/icon.svg`）的构图重画一版简化图。为什么不直接缩 `icon.svg`：
原稿是 28 根笔画、粗细 24~36（1024 空间），缩到 18pt 后笔画不足 1px，会糊成一团灰。
所以保留「绕插入符放射」的构图，只留 8 根对角射线并加粗。射线整体偏转 22.5° 是刻意的
——这样插入符是画面里唯一的竖线，一眼能认出是文本插入符。

改参数后重新生成，并在 18px 与 36px 两个尺寸下都看一眼实际观感。

## 模块职责

| 文件 | 职责 |
| --- | --- |
| `Sources/App/main.swift` | 入口（Swift 规定顶层代码只能写在 main.swift 里） |
| `Sources/App/AppDelegate.swift` | 主控制器：全局按键监听、取点分层调度、迸发、帧循环、多屏叠加窗口 |
| `Sources/App/MenuBar.swift` | 菜单栏图标与菜单构建；只负责把点击转成一次调用，状态全在 AppDelegate |
| `Sources/App/Settings.swift` | 用户偏好持久化（UserDefaults）。枚举项存**字符串**不存下标 |
| `Sources/App/Log.swift` | 运行日志（自由函数） |
| `Sources/App/Version.swift` | 从 bundle 读版本号 |
| `Sources/Core/Style.swift` | 形状策略与配色模式两个枚举（菜单标题 / 存储键的唯一来源） |
| `Sources/Core/Presets.swift` | 3 种风格预设与数值、配色函数（HSL 转换、多彩色系）、形状解析 |
| `Sources/Core/Particle.swift` | 粒子模型与 `spawnBurst` |
| `Sources/Caret/AccessibilityCaret.swift` | AX 通道：多层降级找插入点，入口是 `resolveCaret()` |
| `Sources/UI/OverlayWindow.swift` | 叠加窗口与画布（`isFlipped`，鼠标穿透，置顶） |
| `Sources/UI/ParticleRenderer.swift` | 粒子绘制 + 符号（爱心 / ¥ / $）字形轮廓路径缓存 |

### 关于诊断 dump

之前有一个 `Sources/Caret/AccessibilityDump.swift`，会把前台 App 及其子进程的无障碍树整体倒到
`~/Library/Logs/PowerModeDump.log`。配套的诊断菜单项和取点调试窗口都已移除，该文件也一并删除——
这两件事在纯 AX 方案下意义有限（看到树也救不了微信这类自绘 UI），留着只是增加复杂度。
如果将来需要重新引入，应一并把 `dumpFrontmostAppAccessibility()` 接回菜单与取点逻辑。

## 约定

**取点优先级不能随意调**：AX 精确插入点 > AX 近似值。拿不到插入点的 App 不显示特效——
宁可什么都没有，也不把特效画到鼠标位置那种错位的地方。

**热路径**：`burst()` → `tick()` → 渲染，以及每次按键的 `resolveCaret()`。
这些路径上应避免每键或每帧分配对象；新增分配前先考虑能否复用或缓存（爱心的字形路径缓存就是
这么来的）。输入延迟是这个项目的核心指标，优先级高于代码简洁度。

**叠加层永远是 0×0 之外的旁观者**：粒子只画在独立的透明窗口里，绝不可写入目标 App 的任何状态，
也不可获取键盘焦点。

**注释**：代码注释使用中文，重点解释「为什么这么做」，而不是复述代码在做什么。
凡是依赖系统内部行为的地方都要写清原因，否则后来者很容易把它当成冗余代码删掉。

## 提交

- 提交信息用简洁的祈使句描述变更意图，例如 `修复行首定位偏移`、`缓存字形轮廓路径`。
- 一个提交只做一件事，避免把重构与功能改动混在一起。
- 提交前请确保 `./build.sh` 通过。
