# NetPulseWidget

一款原生 macOS 液态玻璃质感（仿 macOS「股票」桌面小组件视觉风格）的 **实时网络带宽 & 内存监控桌面小组件**，基于纯原生 **Swift + SwiftUI + AppKit + CoreGraphics + C (`NET_RT_IFLIST2` / `Mach VM` / `libproc`)** 开发，零第三方依赖，双卡全开实测物理内存仅 **`~24 MB`**。

支持 **Apple Silicon (`arm64`) 与 Intel (`x86_64`) 双架构 Universal 通用运行**（macOS 14.0 Sonoma 及以上）。

<p align="center">
  <img src="assets/desktop-widgets.png" alt="NetPulseWidget 桌面双卡片预览" width="460" />
</p>
<p align="center">
  <img src="assets/menubar-preview.png" alt="NetPulseWidget 菜单栏实时数值预览" width="210" />
</p>

---

## 核心特性

- **纯 Quartz 丝滑双波形实时渲染**
  - 采用 5-tap 二项式零相移滤波 + Fritsch–Carlson 单调三次 Hermite 样条曲线（S 型平滑推进，无折线锯齿与跳变）；静默平坦期自动休眠动画帧，兼顾流畅度与低能耗。
- **实时网速卡片 & 内存占用卡片（单卡切换 / 双卡独立并排）**
  - **网速监控卡片**：上方实时显示 `▲ UP`（默认淡橙色）与 `▼ DOWN`（默认绿色）`MB/s` 速率；下方显示活跃网络连接会话数（`SOCKETS` / `SESSIONS`）。
  - **高带宽占用应用自动识别**：当某个程序上传或下载持续超过阈值（默认 `1.0 MB/s` 持续 `5 秒`，可自定义）时，卡片底部无感切换为该程序的**图标 + 权威占用速率**；上传与下载同时高占用时自动上下分栏展示，不破坏卡片尺寸。
  - **内存监控卡片**：上方实时显示 `▲ PRESS`（内存压力 `%`）与 `▼ MEM`（物理内存占用 `%`，悬停显示 `xx.x / xx GB`）；当单个应用（自动聚合所有 Helper 子进程 `ri_phys_footprint`）占用超过阈值（默认 `1.0 GB`，可自定义）时，底部自动显示**应用图标 + 实际占用内存**；对于 `.xpc` / 命令行等无真实图标的进程，自动优雅回退显示纯数字 **`PID` 标签**（悬停查看完整进程名），低于阈值时显示系统 `FREE` 可用内存。
  - **灵活卡片布局**：支持「单卡片模式」（**双击桌面卡片**即可在网速 / 内存间即时切换）或「双卡片独立显示模式」（两张卡片独立拖拽、互相磁吸）。
- **原生系统小组件级视觉与交互**
  - **液态厚玻璃质感**：支持跟随系统组件透明度与玻璃质感（含顶部居中淡出高光与内缘倒角），也支持自定义无极调色盘背景颜色与 `0%~100%` 不透明度。
  - **全指标无极调色盘**：上传、下载、内存压力、内存占用、卡片背景均支持 macOS 原生无极色轮实时调色。
  - **1:1 系统桌面组件尺寸与磁吸对齐**：严格对齐 macOS 原生小号（`164 × 164`）/ 中号（`344 × 164`）桌面小组件尺寸与 `16pt` 标准间距，拖动靠近系统桌面组件或兄弟卡片时自动磁吸对齐并触发触觉反馈（按住 `⌥ Option` 键可临时取消磁吸）。
- **右上角菜单栏双行实时数值（支持左/右键与独立开关）**
  - 在菜单栏以紧凑上下两行显示实时数值（无波形、等宽数字零抖动），自动跟随当前网速 / 内存 / 双卡模式联动切换；左键或右键点击均可弹出菜单，也可在设置或菜单中一键关闭菜单栏显示。
- **内嵌 macOS WidgetKit 系统小组件扩展（`.appex`）**
  - 支持在桌面右键 **「编辑小组件」** 中搜索 `NetPulse` 添加系统级网速 / 内存小号与中号组件。
- **中英文双语切换（自动跟随系统语言）**
  - 默认自动识别 macOS 系统语言：简体中文系统自动显示简体中文，English 及其他系统语言自动显示 English；同时支持在偏好设置或右键菜单随时手动一键切换，无需重启应用。
- **极致轻量**
  - 纯原生 CoreGraphics 直绘与延迟按需加载，双卡片全开物理内存稳定在 **`~24 MB`**，子进程 `nettop` 稳态 `~0.0% CPU`，`leaks` 零泄漏。

---

## 下载安装（DMG）

1. 前往 [**Releases**](../../releases) 下载最新的 **`NetPulseWidget.dmg`**（Universal 通用安装包，同时支持 M 系列芯片与 Intel Mac）。
2. 双击打开 `NetPulseWidget.dmg`，将 **`NetPulseWidget.app`** 拖入右侧 **`Applications`（应用程序）** 文件夹。
3. **首次打开说明（重要）**：
   > 由于本项目为免费开源软件、未购买 Apple 付费公证，从浏览器下载后首次启动若提示「无法验证开发者」或「已损坏，无法打开」，在**终端 (Terminal)** 执行以下一行命令解除 macOS 下载隔离标记即可正常打开：
   ```bash
   xattr -cr /Applications/NetPulseWidget.app
   ```
   *(或者在首次被拦截后，打开 `系统设置 → 隐私与安全性`，拉到底部点击 **「仍要打开」**。)*

---

## 快捷操作指南

| 操作 | 说明 |
| :--- | :--- |
| **左键拖拽卡片** | 自由移动位置，靠近系统桌面小组件或另一张卡片 `14pt` 内自动按 `16pt` 标准间距磁吸对齐 |
| **按住 `⌥ Option` 拖拽** | 临时关闭磁吸对齐，像素级自由放置 |
| **双击桌面卡片** | 在「单卡片切换」模式下，快速切换 **实时网速** ⇄ **内存占用** |
| **右键卡片 / 左或右键菜单栏** | 呼出完整控制菜单（单/双卡片切换、开启/隐藏菜单栏、锁定位置、网卡选择、尺寸与层级、偏好设置等） |

---

## 从源码编译与自检

环境要求：**macOS 14.0+**，安装 Xcode 或 Xcode Command Line Tools（`xcode-select --install`）。

```bash
# 1. 一键编译 Universal (arm64 + x86_64) Release 应用、WidgetKit 扩展并打包 DMG
./scripts/build_app.sh

# 2. 运行内置 33 项自动化自检套件（64 位网卡计数器、Mach 内存与进程物理内存、PID 回退、双语识别、磁吸引擎、权威速率投影等）
./build/NetPulseWidget.app/Contents/MacOS/NetPulseWidget --self-test
```

打包完成后产物位于：
- 应用包：`build/NetPulseWidget.app`
- 安装镜像：`build/NetPulseWidget.dmg`

> 如需使用自己的 Apple `Developer ID` 证书签名，可执行：
> ```bash
> CODESIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" ./scripts/build_app.sh
> ```

---

## License

本项目基于 [MIT License](LICENSE) 开源。
