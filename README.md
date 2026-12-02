# Magic-TorchBar

轻量级 macOS 菜单栏工具，为带有 Touch Bar 的 MacBook Pro（如 2020 款 M1 MacBook Pro）在系统右侧默认控制条旁扩展常驻自定义快捷按钮。

---

## 核心特性

- **紧邻系统控制条显示**
  通过 `DFRFoundation` 系统级模态 Touch Bar 接口，在不破坏系统右侧默认控制条（亮度、音量、静音、Siri）的前提下，将自定义功能按钮紧邻控制条左侧常驻展示。

- **Muse 快捷交互**
  - 自动检测 `Muse.app`（`com.meta.endo`）是否已在运行。
  - **未启动时**：先后台启动 `/Applications/Muse.app`，等待初始化完成后模拟**双击右 Option 键**（`0x3D`）。
  - **已启动时**：直接模拟**双击右 Option 键**。
  - Touch Bar 按钮直接读取本机 `Muse.app` 的应用图标显示。

- **一键全屏截图 + 快门动效**
  - 点击 Touch Bar 上的 **截图** 按钮后，立即对当前聚焦屏幕执行全屏截图（多显示器环境下自动定位鼠标所在屏幕）。
  - 自动保存至桌面（`~/Desktop/截屏_yyyy-MM-dd_HH-mm-ss.png`），并同步写入系统剪贴板方便直接粘贴。
  - 截图完成后在聚焦屏幕上呈现白色快门闪光动画、顶部轻提示胶囊（「已全屏截图并复制」），并播放系统快门音效。

- **控制面板与独立开关**
  - 纯菜单栏应用（`LSUIElement = true`，不占用 Dock 栏）。
  - 提供独立控制面板，可随时开启/关闭自定义 Touch Bar 总开关，或单独启用/隐藏 **Muse 快捷交互**、**全屏截图** 按钮，配置自动持久化保存。

---

## 环境要求

- **操作系统**：macOS 13.0 或更高版本（配备 Touch Bar 的 MacBook Pro）
- **开发工具**：Swift 5.9+ / Xcode Command Line Tools

---

## 项目结构

```text
TorchBar/
├── Package.swift                                  # Swift Package 配置
├── Resources/
│   └── Info.plist                                 # 应用元信息（LSUIElement=true）
├── scripts/
│   └── build-app.sh                               # Release 编译、打包与本地签名脚本
└── Sources/
    ├── CTouchBarBridge/                           # Objective-C 私有框架动态桥接层
    │   ├── include/TouchBarPrivate.h
    │   └── TouchBarPrivate.m                      # 动态加载 DFRFoundation / DisplayServices
    └── MagicTorchBar/                             # Swift 主程序
        ├── main.swift                             # 应用入口
        ├── AppDelegate.swift                      # 菜单栏图标、菜单与控制面板窗口管理
        ├── ControlPanelView.swift                 # SwiftUI 控制面板界面
        ├── TouchBarConfig.swift                   # 按钮开关状态持久化（UserDefaults）
        ├── TouchBarController.swift               # Touch Bar 布局与动态按钮刷新
        ├── SystemControlService.swift             # Muse 交互、全屏截图与系统硬件控制
        └── ScreenshotFeedback.swift               # 截图快门音效与闪屏 HUD 动效
```

---

## 编译与运行

1. **克隆仓库**

```bash
git clone https://github.com/Mr-Poole3/Magic-TorchBar.git
cd Magic-TorchBar
```

2. **编译并打包 `.app`**

```bash
./scripts/build-app.sh
```

脚本会以 Release 模式编译并在 `build/MagicTorchBar.app` 生成可运行的应用程序包。

3. **启动应用**

```bash
open build/MagicTorchBar.app
```

如需重启替换后的新版本：

```bash
killall MagicTorchBar 2>/dev/null; open build/MagicTorchBar.app
```

---

## 权限配置说明

首次使用以下功能时，需要在「系统设置 → 隐私与安全性」中授予对应权限：

1. **辅助功能**（用于 `Muse` 模拟双击右 Option 按键）
   - 前往 **系统设置 → 隐私与安全性 → 辅助功能**，开启 `MagicTorchBar`。
2. **录屏与系统录音**（用于 `截图` 按钮调用系统全屏截图）
   - 前往 **系统设置 → 隐私与安全性 → 录屏与系统录音**，开启 `MagicTorchBar`。

> **重新编译后的权限提示**
> `scripts/build-app.sh` 默认使用本地临时签名（`codesign --sign -`）。每次重新编译覆盖 `build/MagicTorchBar.app` 后，应用签名指纹会发生变化，可能导致系统旧授权失效。如果遇到开关已存在但功能未生效的情况，请在权限列表中选中 `MagicTorchBar` 点击左下角 **`-`** 移除旧记录，再重新添加 `build/MagicTorchBar.app` 并开启即可。

---

## 技术实现说明

- **Touch Bar 接管**：通过 `dlopen` 动态加载系统私有框架 `DFRFoundation.framework`，调用 `NSTouchBar` 的 `presentSystemModalTouchBar:systemTrayItemIdentifier:` 与 `dismissSystemModalTouchBar:` 接口，不使用 App Sandbox（不适用于 Mac App Store 上架）。
- **模拟按键**：使用 `CoreGraphics` 的 `CGEvent` 发送带有右 Option 设备掩码（`0x00000040`）的 `.flagsChanged` 事件实现精准的右 Option 双击触发。
- **截图反馈**：通过非激活、鼠标穿透的 `NSWindow`（`.screenSaver` 层级）在截图完成后叠加快门闪光与 HUD 提示，同时播放系统 `Screen Capture.aif` / `Shutter.aif` 音效。
