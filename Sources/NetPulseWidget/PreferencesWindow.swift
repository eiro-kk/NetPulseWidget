import AppKit
import Combine
import SwiftUI

/// Native macOS NSColorWell wrapped for SwiftUI — opens the system stepless NSColorPanel.
struct SteplessColorWell: NSViewRepresentable {
    var color: RGBColor
    var onChange: (RGBColor) -> Void

    final class Coordinator: NSObject {
        var onChange: (RGBColor) -> Void
        init(onChange: @escaping (RGBColor) -> Void) {
            self.onChange = onChange
        }

        @objc func colorChanged(_ sender: NSColorWell) {
            guard let rgb = sender.color.usingColorSpace(.sRGB) else { return }
            onChange(RGBColor(
                red: Double(rgb.redComponent),
                green: Double(rgb.greenComponent),
                blue: Double(rgb.blueComponent)
            ))
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onChange: onChange)
    }

    func makeNSView(context: Context) -> NSColorWell {
        let well = NSColorWell(style: .minimal)
        well.supportsAlpha = false
        well.target = context.coordinator
        well.action = #selector(Coordinator.colorChanged(_:))
        well.color = NSColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1.0)
        return well
    }

    func updateNSView(_ nsView: NSColorWell, context: Context) {
        context.coordinator.onChange = onChange
        let target = NSColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1.0)
        if let cur = nsView.color.usingColorSpace(.sRGB) {
            let diff = abs(cur.redComponent - target.redComponent)
                + abs(cur.greenComponent - target.greenComponent)
                + abs(cur.blueComponent - target.blueComponent)
            if diff > 0.002 {
                nsView.color = target
            }
        } else {
            nsView.color = target
        }
    }
}

/// Numeric text field allowing arbitrary custom threshold / duration values without SwiftUI @State macros.
struct NumericInputField: NSViewRepresentable {
    var value: Double
    var format: String
    var onCommit: (Double) -> Void

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var onCommit: (Double) -> Void
        var format: String
        init(format: String, onCommit: @escaping (Double) -> Void) {
            self.format = format
            self.onCommit = onCommit
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            let trimmed = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if let parsed = Double(trimmed), parsed > 0 {
                onCommit(parsed)
                field.stringValue = String(format: format, parsed)
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(format: format, onCommit: onCommit)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.alignment = .right
        field.isBezeled = true
        field.bezelStyle = .roundedBezel
        field.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        field.delegate = context.coordinator
        field.stringValue = String(format: format, value)
        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        context.coordinator.onCommit = onCommit
        if nsView.currentEditor() == nil {
            let formatted = String(format: format, value)
            if nsView.stringValue != formatted {
                nsView.stringValue = formatted
            }
        }
    }
}

enum PreferencesTab: Int, CaseIterable, Identifiable {
    case appearance = 0
    case network = 1
    case memory = 2

    var id: Int { rawValue }

    func title(in l10n: L10n) -> String {
        switch self {
        case .appearance: return l10n.t("外观与布局", "Appearance & Layout")
        case .network: return l10n.t("网速监控", "Network")
        case .memory: return l10n.t("内存监控", "Memory")
        }
    }
}

@MainActor
final class PreferencesViewModel: ObservableObject {
    @Published var selectedTab: PreferencesTab = .appearance
}

struct PreferencesView: View {
    @ObservedObject var settings: WidgetSettings
    @ObservedObject var viewModel: PreferencesViewModel

    private var l10n: L10n { settings.l10n }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("", selection: Binding(
                get: { viewModel.selectedTab },
                set: { viewModel.selectedTab = $0 }
            )) {
                ForEach(PreferencesTab.allCases) { tab in
                    Text(tab.title(in: l10n)).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Group {
                switch viewModel.selectedTab {
                case .appearance:
                    appearanceTab
                case .network:
                    networkTab
                case .memory:
                    memoryTab
                }
            }

            Spacer(minLength: 4)

            Divider()

            HStack {
                Text(l10n.t("所有修改即时生效并自动保存", "All changes apply and save automatically"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(l10n.t("恢复全部默认设置", "Reset All to Defaults")) {
                    settings.resetAllToDefaults()
                }
                .controlSize(.regular)
            }
        }
        .padding(18)
        .frame(width: 432, height: 546)
    }

    // MARK: - Tab 1: Appearance, Glass & Card Layout

    private var appearanceTab: some View {
        VStack(alignment: .leading, spacing: 13) {
            // Card layout mode, Menu Bar switch & Language selector
            VStack(alignment: .leading, spacing: 8) {
                Text(l10n.t("卡片、菜单栏与语言", "Cards, Menu Bar & Language"))
                    .font(.system(size: 13, weight: .semibold))

                VStack(alignment: .leading, spacing: 9) {
                    Picker("", selection: Binding(
                        get: { settings.displayMode },
                        set: { settings.displayMode = $0 }
                    )) {
                        Text(l10n.t("单卡片切换", "Single Card")).tag(WidgetDisplayMode.singleCard)
                        Text(l10n.t("双卡片独立显示", "Dual Independent Cards")).tag(WidgetDisplayMode.dualIndependent)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    if settings.displayMode == .singleCard {
                        HStack {
                            Text(l10n.t("当前展示内容", "Active Card"))
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Picker("", selection: Binding(
                                get: { settings.activeSingleCard },
                                set: { settings.activeSingleCard = $0 }
                            )) {
                                Text(l10n.t("网速", "Network")).tag(WidgetCardKind.network)
                                Text(l10n.t("内存", "Memory")).tag(WidgetCardKind.memory)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 152)
                        }
                        Text(l10n.t(
                            "提示：单卡片模式下，双击桌面卡片即可在「网速」与「内存」之间快速切换。",
                            "Tip: Double-click the desktop widget in Single Card mode to switch between Network and Memory."
                        ))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text(l10n.t(
                            "提示：桌面将同时展示独立的网速卡片与内存卡片，两者均可独立拖动并互相磁吸对齐。",
                            "Tip: Independent Network and Memory cards are shown side-by-side and snap magnetically to each other."
                        ))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }

                    Divider()

                    HStack {
                        Text(l10n.t("在右上角菜单栏显示", "Show in Top Menu Bar"))
                            .font(.system(size: 12.5))
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { settings.showStatusBar },
                            set: { settings.setStatusBarVisible($0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                    }

                    HStack {
                        Text(l10n.t("界面语言 / Language", "Language / 语言"))
                            .font(.system(size: 12.5))
                        Spacer()
                        Picker("", selection: Binding(
                            get: { settings.appLanguage },
                            set: { settings.appLanguage = $0 }
                        )) {
                            ForEach(AppLanguage.allCases) { lang in
                                Text(lang.segmentTitle(in: l10n)).tag(lang)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 214)
                    }
                }
                .padding(11)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            // Glass & background settings
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(l10n.t("背景材质与系统玻璃效果", "Background & Liquid Glass"))
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Button(l10n.t("恢复默认", "Reset")) {
                        settings.resetBackgroundToDefault()
                    }
                    .controlSize(.small)
                }

                VStack(spacing: 10) {
                    HStack {
                        Toggle(isOn: Binding(
                            get: { settings.followSystemTransparency },
                            set: { settings.followSystemTransparency = $0 }
                        )) {
                            Text(l10n.t("跟随系统组件透明度与玻璃质感", "Match System Widget Glass & Transparency"))
                                .font(.system(size: 12.5))
                        }
                        .toggleStyle(.checkbox)
                        Spacer()
                    }

                    HStack {
                        Text(l10n.t("启用系统玻璃效果", "Enable System Glass Effect"))
                            .font(.system(size: 12.5))
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { settings.enableGlassEffect },
                            set: { settings.enableGlassEffect = $0 }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .disabled(settings.followSystemTransparency)
                    }
                    .opacity(settings.followSystemTransparency ? 0.5 : 1.0)

                    HStack(spacing: 10) {
                        Text(l10n.t("背景颜色 (无极调色盘)", "Background Color"))
                            .font(.system(size: 12.5))
                        Spacer()
                        Text(settings.backgroundColor.hexString)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                        SteplessColorWell(color: settings.backgroundColor) { newColor in
                            settings.backgroundColor = newColor
                        }
                        .frame(width: 44, height: 24)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(l10n.t("背景不透明度", "Background Opacity"))
                                .font(.system(size: 12.5))
                            Spacer()
                            Text(settings.followSystemTransparency ? l10n.t("跟随系统", "System") : "\(Int(round(settings.backgroundOpacity * 100)))%")
                                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        Slider(
                            value: Binding(
                                get: { settings.backgroundOpacity },
                                set: { settings.backgroundOpacity = $0 }
                            ),
                            in: 0.0...1.0
                        )
                        .disabled(settings.followSystemTransparency)
                    }
                    .opacity(settings.followSystemTransparency ? 0.5 : 1.0)

                    Divider()

                    HStack {
                        Toggle(isOn: Binding(
                            get: { settings.enableSnapAlignment },
                            set: { settings.enableSnapAlignment = $0 }
                        )) {
                            Text(l10n.t("拖动时自动吸附对齐系统组件（按住 ⌥ Option 临时取消）", "Snap to System Widgets While Dragging (Hold ⌥ Option to Bypass)"))
                                .font(.system(size: 11.5))
                        }
                        .toggleStyle(.checkbox)
                        Spacer()
                    }
                }
                .padding(11)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    // MARK: - Tab 2: Network Colors & Heavy Bandwidth Rules

    private var networkTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(l10n.t("上传 / 下载配色（无极调色盘）", "Upload / Download Colors"))
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Button(l10n.t("恢复默认", "Reset")) {
                        settings.resetColorsToDefault()
                    }
                    .controlSize(.small)
                }

                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        Image(systemName: "arrowtriangle.up.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(settings.uploadColor.swiftUIColor)
                        Text(l10n.t("上传颜色 (UP)", "Upload Color (UP)"))
                            .font(.system(size: 12.5))
                        Spacer()
                        Text(settings.uploadColor.hexString)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                        SteplessColorWell(color: settings.uploadColor) { newColor in
                            settings.uploadColor = newColor
                        }
                        .frame(width: 44, height: 24)
                    }

                    HStack(spacing: 10) {
                        Image(systemName: "arrowtriangle.down.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(settings.downloadColor.swiftUIColor)
                        Text(l10n.t("下载颜色 (DOWN)", "Download Color (DOWN)"))
                            .font(.system(size: 12.5))
                        Spacer()
                        Text(settings.downloadColor.hexString)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                        SteplessColorWell(color: settings.downloadColor) { newColor in
                            settings.downloadColor = newColor
                        }
                        .frame(width: 44, height: 24)
                    }
                }
                .padding(12)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(l10n.t("高带宽进程图标替换", "Heavy Bandwidth App Indicator"))
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { settings.enableHeavyAppDisplay },
                        set: { settings.enableHeavyAppDisplay = $0 }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }

                VStack(spacing: 11) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(l10n.t("触发带宽阈值", "Bandwidth Threshold"))
                                .font(.system(size: 12.5))
                            Spacer()
                            NumericInputField(value: settings.heavyThresholdMBps, format: "%.2f") { val in
                                settings.heavyThresholdMBps = max(0.05, val)
                            }
                            .frame(width: 66, height: 22)
                            Text("MB/s")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        Slider(
                            value: Binding(
                                get: { min(max(settings.heavyThresholdMBps, 0.1), 20.0) },
                                set: { settings.heavyThresholdMBps = round($0 * 10) / 10 }
                            ),
                            in: 0.1...20.0
                        )
                        .disabled(!settings.enableHeavyAppDisplay)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(l10n.t("持续时间阈值", "Sustained Duration"))
                                .font(.system(size: 12.5))
                            Spacer()
                            NumericInputField(value: settings.heavyDurationSeconds, format: "%.0f") { val in
                                settings.heavyDurationSeconds = max(1.0, round(val))
                            }
                            .frame(width: 66, height: 22)
                            Text(l10n.t("秒", "sec"))
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        Slider(
                            value: Binding(
                                get: { min(max(settings.heavyDurationSeconds, 1.0), 30.0) },
                                set: { settings.heavyDurationSeconds = round($0) }
                            ),
                            in: 1.0...30.0
                        )
                        .disabled(!settings.enableHeavyAppDisplay)
                    }

                    Text(l10n.t(
                        "当单程序上传或下载持续超出阈值时，底部会话区域切换为该程序图标与权威占用速率；上传下载同时占用时上下分栏显示。",
                        "When an app sustains upload or download above the threshold, the bottom slot shows its icon and live rate, splitting top/bottom if both occur."
                    ))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .opacity(settings.enableHeavyAppDisplay ? 1.0 : 0.55)
            }
        }
    }

    // MARK: - Tab 3: Memory Colors & Top Memory App Rules

    private var memoryTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(l10n.t("内存压力 / 内存占用配色（无极调色盘）", "Memory Pressure / Usage Colors"))
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Button(l10n.t("恢复默认", "Reset")) {
                        settings.resetMemoryColorsToDefault()
                    }
                    .controlSize(.small)
                }

                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        Image(systemName: "arrowtriangle.up.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(settings.memoryPressureColor.swiftUIColor)
                        Text(l10n.t("内存压力颜色 (PRESS)", "Pressure Color (PRESS)"))
                            .font(.system(size: 12.5))
                        Spacer()
                        Text(settings.memoryPressureColor.hexString)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                        SteplessColorWell(color: settings.memoryPressureColor) { newColor in
                            settings.memoryPressureColor = newColor
                        }
                        .frame(width: 44, height: 24)
                    }

                    HStack(spacing: 10) {
                        Image(systemName: "arrowtriangle.down.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(settings.memoryUsedColor.swiftUIColor)
                        Text(l10n.t("内存占用颜色 (MEM)", "Memory Used Color (MEM)"))
                            .font(.system(size: 12.5))
                        Spacer()
                        Text(settings.memoryUsedColor.hexString)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                        SteplessColorWell(color: settings.memoryUsedColor) { newColor in
                            settings.memoryUsedColor = newColor
                        }
                        .frame(width: 44, height: 24)
                    }
                }
                .padding(12)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(l10n.t("高内存占用程序显示", "Top Memory App Indicator"))
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { settings.enableTopMemoryAppDisplay },
                        set: { settings.enableTopMemoryAppDisplay = $0 }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }

                VStack(spacing: 11) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(l10n.t("触发显示阈值", "Memory Threshold"))
                                .font(.system(size: 12.5))
                            Spacer()
                            NumericInputField(value: settings.memoryAppThresholdGB, format: "%.2f") { val in
                                settings.memoryAppThresholdGB = max(0.1, val)
                            }
                            .frame(width: 66, height: 22)
                            Text("GB")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        Slider(
                            value: Binding(
                                get: { min(max(settings.memoryAppThresholdGB, 0.2), 16.0) },
                                set: { settings.memoryAppThresholdGB = round($0 * 10) / 10 }
                            ),
                            in: 0.2...16.0
                        )
                        .disabled(!settings.enableTopMemoryAppDisplay)
                    }

                    Text(l10n.t(
                        "当占用内存最多的应用（自动合并其所有 Helper 子进程物理内存）超过阈值（默认 1.0 GB）时，内存卡片底部显示该应用图标（无图标进程显示 PID）与实际占用内存；否则显示系统剩余可用内存。",
                        "When the top memory app (aggregating helper processes) exceeds the threshold (default 1.0 GB), the bottom slot displays its icon (or PID if no app icon exists) and footprint; otherwise shows FREE RAM."
                    ))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .opacity(settings.enableTopMemoryAppDisplay ? 1.0 : 0.55)
            }
        }
    }
}

@MainActor
final class PreferencesWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let settings: WidgetSettings
    private let viewModel = PreferencesViewModel()
    private var langCancellable: AnyCancellable?

    init(settings: WidgetSettings) {
        self.settings = settings
        super.init()
        self.langCancellable = settings.$appLanguage
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, let win = self.window else { return }
                win.title = self.settings.l10n.t("NetPulseWidget 外观与规则设置", "NetPulseWidget Preferences")
            }
    }

    func show(tab: PreferencesTab? = nil) {
        if let tab {
            viewModel.selectedTab = tab
        }
        if let existing = window {
            existing.title = settings.l10n.t("NetPulseWidget 外观与规则设置", "NetPulseWidget Preferences")
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let hosting = NSHostingView(rootView: PreferencesView(settings: settings, viewModel: viewModel))
        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: NSSize(width: 432, height: 546)),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        win.delegate = self
        win.title = settings.l10n.t("NetPulseWidget 外观与规则设置", "NetPulseWidget Preferences")
        win.isReleasedWhenClosed = false
        win.contentView = hosting
        win.center()
        win.level = .floating
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = win
    }

    func windowWillClose(_ notification: Notification) {
        window?.contentView = nil
        window = nil
    }
}
