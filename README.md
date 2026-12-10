# NetPulseWidget — Real-Time macOS Network Speed & Memory Desktop Widget

[![macOS 14.0+](https://img.shields.io/badge/macOS-14.0%2B-007AFF?logo=apple&logoColor=white)](../../releases/latest)
[![Universal Binary](https://img.shields.io/badge/Arch-Apple%20Silicon%20%26%20Intel-30D65C)](../../releases/latest)
[![Swift](https://img.shields.io/badge/Built%20with-Swift%20%26%20C-F05138?logo=swift&logoColor=white)](Package.swift)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Latest Release](https://img.shields.io/github/v/release/eiro-kk/NetPulseWidget?label=Download%20DMG)](../../releases/latest)

**Website & Quick Download:** https://eiro-kk.github.io/NetPulseWidget/

A free, ultra-lightweight **macOS desktop widget and menu bar monitor** for **real-time network bandwidth (upload/download speed in MB/s), active sockets, memory usage, and memory pressure**. Built purely with **Swift, SwiftUI, AppKit, CoreGraphics, and C (`NET_RT_IFLIST2`, `Mach VM`, `libproc`)** — zero third-party dependencies, `~21–24 MB` physical memory footprint, and native **Universal (`arm64` + `x86_64`)** support for Apple Silicon (M1–M4) and Intel Macs.

> [!NOTE]
> **Not a Native WidgetKit Desktop Widget — Simulated Native Look & Behavior**
>
> Because macOS WidgetKit enforces strict OS power throttling (limiting refreshes to minute-level intervals and prohibiting continuous animations), true sub-second bandwidth readouts and smooth live scrolling waveforms are not possible inside a native WidgetKit widget.
>
> **NetPulseWidget's live desktop cards are standalone desktop-layer AppKit/SwiftUI windows engineered to simulate the exact look, dimensions (`164×164` / `344×164`), Liquid Glass finish, and `16pt` grid alignment of native macOS desktop widgets** — while delivering smooth real-time waveforms and instant updates. *(An optional companion WidgetKit `.appex` snapshot extension is also bundled if you wish to add static/periodic cards via macOS **Edit Widgets**.)*

---

## Screenshots

### Desktop Cards (Simulated Native Liquid Glass — Dual Independent Mode)
<p align="center">
  <img src="assets/desktop-widgets.png" alt="NetPulseWidget Desktop Cards — Memory & Network" width="500" />
</p>

### Top Menu Bar Readout & Native Preferences
<table>
  <tr>
    <td align="center" valign="middle" width="44%">
      <img src="assets/menubar-preview.png" alt="NetPulseWidget Top Menu Bar Dual-Line Readout" width="230" />
      <br />
      <sub><b>Top Menu Bar Dual-Line Values</b><br />Auto-follows active card mode (left/right-click menu, independent toggle)</sub>
    </td>
    <td align="center" valign="middle" width="56%">
      <img src="assets/preferences-appearance.png" alt="NetPulseWidget Preferences Window" width="330" />
      <br />
      <sub><b>Preferences — Appearance, Liquid Glass & Language</b><br />Single/Dual cards, system glass matching, stepless color wheels & magnetic snapping</sub>
    </td>
  </tr>
</table>

---

## Features

### Real-Time Network Bandwidth Card
- **Live Upload & Download Rates**: Displays real-time `▲ UP` (default warm orange) and `▼ DOWN` (default vibrant green) speeds in `MB/s` directly from 64-bit Darwin kernel interface counters (`NET_RT_IFLIST2`).
- **Silky Smooth Dual Waveforms**: Pure CoreGraphics rendering powered by a zero-phase 5-tap binomial filter and Fritsch–Carlson monotone cubic Hermite splines. Automatically pauses animation frames during flat idle periods to conserve CPU and battery.
- **Active Sockets & Heavy App Auto-Attribution**: Shows active network connection counts (`SESSIONS` / `TCP ACT` / `SOCKETS`) by default. When a single application sustains heavy upload or download bandwidth above your threshold (default `1.0 MB/s` for `5s`), the bottom slot seamlessly switches to that app's icon and authoritative speed — splitting top/bottom if both upload and download are heavy simultaneously, without ever altering card size.

### Real-Time Memory Monitor Card
- **Memory Pressure & Usage**: Tracks live `▲ PRESS` (memory pressure `%`) and `▼ MEM` (physical memory usage `%`, hover to inspect `used / total GB`) with dual smooth `0–100%` waveforms via Mach `host_statistics64`.
- **Top Memory Consumer & PID Fallback**: Aggregates physical footprint (`ri_phys_footprint`) across each app and all of its helper subprocesses. When the top consumer exceeds your threshold (default `1.0 GB`), the bottom slot displays its icon and memory usage — or automatically displays a clean **`PID` badge** for iconless background/XPC/CLI processes (hover for full process name), falling back to `FREE` RAM when below threshold.

### Simulated Native Aesthetics, Layouts & Customization
- **Single-Card or Dual Independent Cards**: Use a single switchable card (double-click to toggle Network ↔ Memory) or display both cards side-by-side independently.
- **1:1 Simulated macOS Widget Geometry & Glass**: Matches macOS Small (`164 × 164`) and Medium (`344 × 164`) desktop widget dimensions (`27.88pt` continuous corners, `16pt` standard gutter) with thick glass tint, inner bevel, and corner-faded top-edge specular highlight. Supports matching macOS system widget transparency or customizing background color and `0%–100%` opacity.
- **Magnetic Widget Snapping**: Drag widgets freely anywhere on the desktop; they snap magnetically to real macOS desktop widgets and to each other with haptic feedback (hold `⌥ Option` while dragging to bypass snapping).
- **Stepless Color Wheel**: Customize Upload, Download, Memory Pressure, Memory Usage, and Card Background colors using the native macOS stepless color panel.
- **Top Menu Bar Live Readout**: Compact two-line numeric display (no waveform, monospaced digits) that automatically follows your active card mode (or can be pinned to Network, Memory, Both, Icon Only, or toggled completely off). Supports both left-click and right-click menus.
- **Optional Companion WidgetKit Extension (`.appex`)**: Also bundles Small and Medium snapshot widgets for macOS **Edit Widgets** (`NetPulse Live Bandwidth` and `NetPulse Memory Monitor`).
- **Automatic Bilingual UI**: Automatically uses Simplified Chinese on Simplified Chinese macOS and English on English and all other system languages, with instant manual switching in Preferences or the context menu (no restart required).

---

## System Requirements

| Requirement | Specification |
| :--- | :--- |
| **Operating System** | macOS 14.0 (Sonoma) or later |
| **Architecture** | Universal Binary — Apple Silicon (`arm64`: M1 / M2 / M3 / M4) and Intel (`x86_64`) |
| **Permissions** | No administrator (`sudo`) or Screen Recording permissions required |
| **Building from Source** *(optional)* | Xcode or Xcode Command Line Tools (`xcode-select --install`) |

---

## Installation & Usage

### 1. Download & Install (DMG)
1. Download **`NetPulseWidget.dmg`** from the [**Latest Release**](../../releases/latest).
2. Double-click `NetPulseWidget.dmg` and drag **`NetPulseWidget.app`** into the **`Applications`** folder.
3. **First Launch (macOS Gatekeeper Notice)**:
   > Because this open-source app is distributed without paid Apple notarization, macOS may show an *"unverified developer"* or *"is damaged and can't be opened"* warning when downloaded via a browser. Run the following command in **Terminal** once to clear the browser quarantine flag:
   ```bash
   xattr -cr /Applications/NetPulseWidget.app
   ```
   Alternatively, after the initial warning, open **System Settings → Privacy & Security**, scroll down, and click **Open Anyway**.
4. Launch **NetPulseWidget** from `/Applications`.

### 2. Quick Controls

| Action | Behavior |
| :--- | :--- |
| **Left-Click & Drag Card** | Move widget freely; snaps magnetically within `14pt` of real macOS desktop widgets or sibling cards using the standard `16pt` gutter |
| **Hold `⌥ Option` + Drag** | Temporarily disable magnetic snapping for pixel-precise placement |
| **Double-Click Card** | Toggle between **Network** and **Memory** cards (in Single Card mode) |
| **Right-Click Card / Click Menu Bar** | Open the full control menu (Card Mode, Menu Bar toggle & style, Lock Position, Network Interface, Session Metric, Window Layer, Size, Language, and Preferences) |
| **Desktop Right-Click → Edit Widgets** | Search for **NetPulse** to optionally add the companion macOS WidgetKit snapshot widgets |

### 3. Build from Source & Self-Test

```bash
# Build Universal (arm64 + x86_64) Release .app, WidgetKit .appex, and stripped DMG installer
./scripts/build_app.sh

# Run the built-in 33-check self-test suite
./build/NetPulseWidget.app/Contents/MacOS/NetPulseWidget --self-test
```

Build outputs:
- App Bundle: `build/NetPulseWidget.app`
- Universal Installer: `build/NetPulseWidget.dmg`

To sign with your own Apple Developer ID certificate:
```bash
CODESIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" ./scripts/build_app.sh
```

---

## FAQ

- **Is this a native macOS WidgetKit desktop widget?**
  No — macOS WidgetKit limits updates to minute-level intervals and disallows continuous scrolling waveforms. NetPulseWidget's live cards are lightweight desktop-layer AppKit/SwiftUI windows that faithfully simulate native macOS Liquid Glass desktop widgets (`164×164` / `344×164`, `16pt` magnetic grid alignment). An optional WidgetKit `.appex` extension is also included for macOS Edit Widgets.
- **How much memory and CPU does NetPulseWidget use?**
  With pure CoreGraphics waveform rendering and automatic idle sleep, physical memory stays around **`21–24 MB`** with zero memory leaks.
- **Why does macOS say "unverified developer" or "is damaged" on first launch?**
  This open-source app is ad-hoc signed without a paid Apple Developer notarization certificate. Running `xattr -cr /Applications/NetPulseWidget.app` once removes the browser download quarantine flag.
- **Does it work on both Apple Silicon (M1/M2/M3/M4) and Intel Macs?**
  Yes — every release DMG is a Universal Binary (`arm64` + `x86_64`) requiring macOS 14.0 Sonoma or later.

---

## License

Released under the [MIT License](LICENSE).
