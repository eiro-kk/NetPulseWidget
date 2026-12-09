import Foundation
import CoreGraphics
import AppKit

enum SessionCountMode: String, CaseIterable, Identifiable {
    case tcpEstablished = "tcp_established"
    case tcpActive = "tcp_active"
    case allActive = "all_active"

    var id: String { rawValue }

    func title(in l10n: L10n) -> String {
        switch self {
        case .tcpEstablished: return l10n.t("TCP 已建立连接 (ESTABLISHED)", "TCP Established Connections")
        case .tcpActive: return l10n.t("TCP 活跃连接 (含等待/握手)", "TCP Active Connections")
        case .allActive: return l10n.t("TCP + UDP 总会话", "All Active Sockets (TCP + UDP)")
        }
    }

    var shortLabel: String {
        switch self {
        case .tcpEstablished: return "SESSIONS"
        case .tcpActive: return "TCP ACT"
        case .allActive: return "SOCKETS"
        }
    }
}

enum WidgetWindowLayer: String, CaseIterable, Identifiable {
    case desktop = "desktop"
    case floating = "floating"

    var id: String { rawValue }

    func title(in l10n: L10n) -> String {
        switch self {
        case .desktop: return l10n.t("贴在桌面 (Desktop)", "Desktop Level")
        case .floating: return l10n.t("置顶悬浮 (Always on Top)", "Always on Top (Floating)")
        }
    }
}

enum WidgetSizePreset: String, CaseIterable, Identifiable {
    case small = "small"
    case medium = "medium"

    var id: String { rawValue }

    func title(in l10n: L10n) -> String {
        switch self {
        case .small: return l10n.t("标准方形 (164 × 164，对齐系统小号)", "Small Square (164 × 164, macOS Small)")
        case .medium: return l10n.t("标准宽版 (344 × 164，对齐系统中号)", "Medium Wide (344 × 164, macOS Medium)")
        }
    }

    var cgSize: CGSize {
        switch self {
        case .small: return CGSize(width: 164, height: 164)
        case .medium: return CGSize(width: 344, height: 164)
        }
    }
}

enum StatusBarDisplayMode: String, CaseIterable, Identifiable {
    case dualLineWithArrows = "dual_line_arrows"
    case dualLineNumbersOnly = "dual_line_plain"
    case iconOnly = "icon_only"

    var id: String { rawValue }

    func title(in l10n: L10n) -> String {
        switch self {
        case .dualLineWithArrows: return l10n.t("上下两行数值 (含标识)", "Two-Line Values (With Labels)")
        case .dualLineNumbersOnly: return l10n.t("上下两行纯数值 (无标识)", "Two-Line Compact (Numbers Only)")
        case .iconOnly: return l10n.t("仅显示图标", "Icon Only")
        }
    }
}

enum StatusBarContentSource: String, CaseIterable, Identifiable {
    case followCard = "follow_card"
    case networkOnly = "network_only"
    case memoryOnly = "memory_only"
    case both = "both"

    var id: String { rawValue }

    func title(in l10n: L10n) -> String {
        switch self {
        case .followCard: return l10n.t("跟随当前卡片模式 (默认)", "Follow Active Card (Default)")
        case .networkOnly: return l10n.t("固定显示网速", "Network Only")
        case .memoryOnly: return l10n.t("固定显示内存", "Memory Only")
        case .both: return l10n.t("同时并排显示网速与内存", "Both Network & Memory")
        }
    }
}

enum WidgetCardKind: String, CaseIterable, Identifiable {
    case network = "network"
    case memory = "memory"

    var id: String { rawValue }

    func title(in l10n: L10n) -> String {
        switch self {
        case .network: return l10n.t("网速监控卡片", "Network Card")
        case .memory: return l10n.t("内存占用卡片", "Memory Card")
        }
    }
}

enum WidgetDisplayMode: String, CaseIterable, Identifiable {
    case singleCard = "single_card"
    case dualIndependent = "dual_independent"

    var id: String { rawValue }

    func title(in l10n: L10n) -> String {
        switch self {
        case .singleCard: return l10n.t("单卡片切换（双击卡片切换网速/内存）", "Single Card (Double-Click to Switch)")
        case .dualIndependent: return l10n.t("双卡片独立显示（网速 + 内存同时展示）", "Dual Independent Cards (Network + Memory)")
        }
    }
}

@MainActor
final class WidgetSettings: ObservableObject {
    private enum Keys {
        static let selectedInterface = "netpulse.selectedInterface"
        static let sessionMode = "netpulse.sessionMode"
        static let windowLayer = "netpulse.windowLayer"
        static let isLocked = "netpulse.isLocked"
        static let widgetSize = "netpulse.widgetSize"
        static let statusBarMode = "netpulse.statusBarMode"
        static let statusBarContentSource = "netpulse.statusBarContentSource"
        static let showStatusBar = "netpulse.showStatusBar"
        static let hasSavedShowStatusBar = "netpulse.hasSavedShowStatusBar"
        static let showDesktopWidget = "netpulse.showDesktopWidget"
        static let hasSavedShowDesktop = "netpulse.hasSavedShowDesktop"
        static let enableHeavyAppDisplay = "netpulse.enableHeavyAppDisplay"
        static let hasSavedEnableHeavyApp = "netpulse.hasSavedEnableHeavyApp"
        static let heavyThresholdMBps = "netpulse.heavyThresholdMBps"
        static let heavyDurationSeconds = "netpulse.heavyDurationSeconds"
        static let uploadColor = "netpulse.uploadColor"
        static let downloadColor = "netpulse.downloadColor"
        static let enableGlassEffect = "netpulse.enableGlassEffect"
        static let hasSavedGlassEffect = "netpulse.hasSavedGlassEffect"
        static let followSystemTransparency = "netpulse.followSystemTransparency"
        static let backgroundColor = "netpulse.backgroundColor"
        static let backgroundOpacity = "netpulse.backgroundOpacity"
        static let hasSavedBackgroundOpacity = "netpulse.hasSavedBackgroundOpacity"
        static let enableSnapAlignment = "netpulse.enableSnapAlignment"
        static let hasSavedSnapAlignment = "netpulse.hasSavedSnapAlignment"
        static let displayMode = "netpulse.displayMode"
        static let activeSingleCard = "netpulse.activeSingleCard"
        static let memoryUsedColor = "netpulse.memoryUsedColor"
        static let memoryPressureColor = "netpulse.memoryPressureColor"
        static let enableTopMemoryAppDisplay = "netpulse.enableTopMemoryAppDisplay"
        static let hasSavedTopMemoryApp = "netpulse.hasSavedTopMemoryApp"
        static let memoryAppThresholdGB = "netpulse.memoryAppThresholdGB"
        static let windowOriginX = "netpulse.windowOriginX"
        static let windowOriginY = "netpulse.windowOriginY"
        static let hasSavedOrigin = "netpulse.hasSavedOrigin"
        static let memWindowOriginX = "netpulse.memWindowOriginX"
        static let memWindowOriginY = "netpulse.memWindowOriginY"
        static let hasSavedMemOrigin = "netpulse.hasSavedMemOrigin"
        static let appLanguage = "netpulse.appLanguage"
    }

    @Published var appLanguage: AppLanguage {
        didSet { UserDefaults.standard.set(appLanguage.rawValue, forKey: Keys.appLanguage) }
    }

    var resolvedLanguage: ResolvedLanguage {
        appLanguage.resolved()
    }

    var l10n: L10n {
        L10n(lang: resolvedLanguage)
    }

    @Published var selectedInterface: String {
        didSet { UserDefaults.standard.set(selectedInterface, forKey: Keys.selectedInterface) }
    }

    @Published var sessionMode: SessionCountMode {
        didSet { UserDefaults.standard.set(sessionMode.rawValue, forKey: Keys.sessionMode) }
    }

    @Published var windowLayer: WidgetWindowLayer {
        didSet { UserDefaults.standard.set(windowLayer.rawValue, forKey: Keys.windowLayer) }
    }

    @Published var isLocked: Bool {
        didSet { UserDefaults.standard.set(isLocked, forKey: Keys.isLocked) }
    }

    @Published var widgetSize: WidgetSizePreset {
        didSet { UserDefaults.standard.set(widgetSize.rawValue, forKey: Keys.widgetSize) }
    }

    @Published var statusBarMode: StatusBarDisplayMode {
        didSet { UserDefaults.standard.set(statusBarMode.rawValue, forKey: Keys.statusBarMode) }
    }

    @Published var statusBarContentSource: StatusBarContentSource {
        didSet { UserDefaults.standard.set(statusBarContentSource.rawValue, forKey: Keys.statusBarContentSource) }
    }

    @Published var showStatusBar: Bool {
        didSet {
            UserDefaults.standard.set(true, forKey: Keys.hasSavedShowStatusBar)
            UserDefaults.standard.set(showStatusBar, forKey: Keys.showStatusBar)
        }
    }

    @Published var showDesktopWidget: Bool {
        didSet {
            UserDefaults.standard.set(true, forKey: Keys.hasSavedShowDesktop)
            UserDefaults.standard.set(showDesktopWidget, forKey: Keys.showDesktopWidget)
        }
    }

    @Published var enableHeavyAppDisplay: Bool {
        didSet {
            UserDefaults.standard.set(true, forKey: Keys.hasSavedEnableHeavyApp)
            UserDefaults.standard.set(enableHeavyAppDisplay, forKey: Keys.enableHeavyAppDisplay)
        }
    }

    @Published var heavyThresholdMBps: Double {
        didSet {
            let clamped = max(0.05, heavyThresholdMBps)
            if clamped != heavyThresholdMBps {
                heavyThresholdMBps = clamped
                return
            }
            UserDefaults.standard.set(clamped, forKey: Keys.heavyThresholdMBps)
        }
    }

    @Published var heavyDurationSeconds: Double {
        didSet {
            let clamped = max(1.0, heavyDurationSeconds)
            if clamped != heavyDurationSeconds {
                heavyDurationSeconds = clamped
                return
            }
            UserDefaults.standard.set(clamped, forKey: Keys.heavyDurationSeconds)
        }
    }

    @Published var uploadColor: RGBColor {
        didSet {
            if let data = try? JSONEncoder().encode(uploadColor) {
                UserDefaults.standard.set(data, forKey: Keys.uploadColor)
            }
        }
    }

    @Published var downloadColor: RGBColor {
        didSet {
            if let data = try? JSONEncoder().encode(downloadColor) {
                UserDefaults.standard.set(data, forKey: Keys.downloadColor)
            }
        }
    }

    @Published var enableGlassEffect: Bool {
        didSet {
            UserDefaults.standard.set(true, forKey: Keys.hasSavedGlassEffect)
            UserDefaults.standard.set(enableGlassEffect, forKey: Keys.enableGlassEffect)
        }
    }

    @Published var followSystemTransparency: Bool {
        didSet {
            UserDefaults.standard.set(followSystemTransparency, forKey: Keys.followSystemTransparency)
        }
    }

    @Published var backgroundColor: RGBColor {
        didSet {
            if let data = try? JSONEncoder().encode(backgroundColor) {
                UserDefaults.standard.set(data, forKey: Keys.backgroundColor)
            }
        }
    }

    @Published var backgroundOpacity: Double {
        didSet {
            let clamped = min(max(backgroundOpacity, 0.0), 1.0)
            if clamped != backgroundOpacity {
                backgroundOpacity = clamped
                return
            }
            UserDefaults.standard.set(true, forKey: Keys.hasSavedBackgroundOpacity)
            UserDefaults.standard.set(clamped, forKey: Keys.backgroundOpacity)
        }
    }

    @Published var enableSnapAlignment: Bool {
        didSet {
            UserDefaults.standard.set(true, forKey: Keys.hasSavedSnapAlignment)
            UserDefaults.standard.set(enableSnapAlignment, forKey: Keys.enableSnapAlignment)
        }
    }

    @Published var displayMode: WidgetDisplayMode {
        didSet {
            UserDefaults.standard.set(displayMode.rawValue, forKey: Keys.displayMode)
        }
    }

    @Published var activeSingleCard: WidgetCardKind {
        didSet {
            UserDefaults.standard.set(activeSingleCard.rawValue, forKey: Keys.activeSingleCard)
        }
    }

    @Published var memoryUsedColor: RGBColor {
        didSet {
            if let data = try? JSONEncoder().encode(memoryUsedColor) {
                UserDefaults.standard.set(data, forKey: Keys.memoryUsedColor)
            }
        }
    }

    @Published var memoryPressureColor: RGBColor {
        didSet {
            if let data = try? JSONEncoder().encode(memoryPressureColor) {
                UserDefaults.standard.set(data, forKey: Keys.memoryPressureColor)
            }
        }
    }

    @Published var enableTopMemoryAppDisplay: Bool {
        didSet {
            UserDefaults.standard.set(true, forKey: Keys.hasSavedTopMemoryApp)
            UserDefaults.standard.set(enableTopMemoryAppDisplay, forKey: Keys.enableTopMemoryAppDisplay)
        }
    }

    @Published var memoryAppThresholdGB: Double {
        didSet {
            let clamped = max(0.1, memoryAppThresholdGB)
            if clamped != memoryAppThresholdGB {
                memoryAppThresholdGB = clamped
                return
            }
            UserDefaults.standard.set(clamped, forKey: Keys.memoryAppThresholdGB)
        }
    }

    func setStatusBarVisible(_ visible: Bool) {
        showStatusBar = visible
        if !visible && !showDesktopWidget {
            showDesktopWidget = true
        }
    }

    func setDesktopWidgetVisible(_ visible: Bool) {
        showDesktopWidget = visible
        if !visible && !showStatusBar {
            showStatusBar = true
        }
    }

    func resetMemoryColorsToDefault() {
        memoryUsedColor = .defaultDownload       // 绿色内存占用
        memoryPressureColor = .defaultUpload     // 橙色内存压力
    }

    /// Reads macOS's system glass tint & Reduce Transparency preference.
    static func systemWidgetTintOpacity() -> (reduceTransparency: Bool, glassTintAmount: Double) {
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        let tintObj = UserDefaults.standard.object(forKey: "NSGlassTintAmount")
        let tint: Double
        if let num = tintObj as? NSNumber {
            tint = min(max(num.doubleValue, 0.0), 1.0)
        } else if let str = tintObj as? String, let parsed = Double(str) {
            tint = min(max(parsed, 0.0), 1.0)
        } else {
            tint = 0.5
        }
        return (reduce, tint)
    }

    func resetColorsToDefault() {
        uploadColor = .defaultUpload
        downloadColor = .defaultDownload
    }

    func resetBackgroundToDefault() {
        enableGlassEffect = true
        followSystemTransparency = false
        backgroundColor = .defaultBackground
        backgroundOpacity = 0.25
    }

    func resetAllToDefaults() {
        selectedInterface = ""
        sessionMode = .tcpEstablished
        windowLayer = .desktop
        isLocked = false
        widgetSize = .small
        statusBarMode = .dualLineWithArrows
        statusBarContentSource = .followCard
        showStatusBar = true
        showDesktopWidget = true
        enableHeavyAppDisplay = true
        heavyThresholdMBps = 1.0
        heavyDurationSeconds = 5.0
        uploadColor = .defaultUpload
        downloadColor = .defaultDownload
        enableGlassEffect = true
        followSystemTransparency = false
        backgroundColor = .defaultBackground
        backgroundOpacity = 0.25
        enableSnapAlignment = true
        displayMode = .singleCard
        activeSingleCard = .network
        memoryUsedColor = .defaultDownload
        memoryPressureColor = .defaultUpload
        enableTopMemoryAppDisplay = true
        memoryAppThresholdGB = 1.0
        appLanguage = .system
    }

    init() {
        let defaults = UserDefaults.standard
        self.appLanguage = AppLanguage(rawValue: defaults.string(forKey: Keys.appLanguage) ?? "") ?? .system
        self.selectedInterface = defaults.string(forKey: Keys.selectedInterface) ?? ""
        self.sessionMode = SessionCountMode(rawValue: defaults.string(forKey: Keys.sessionMode) ?? "") ?? .tcpEstablished
        self.windowLayer = WidgetWindowLayer(rawValue: defaults.string(forKey: Keys.windowLayer) ?? "") ?? .desktop
        self.isLocked = defaults.bool(forKey: Keys.isLocked)
        self.widgetSize = WidgetSizePreset(rawValue: defaults.string(forKey: Keys.widgetSize) ?? "") ?? .small
        self.statusBarMode = StatusBarDisplayMode(rawValue: defaults.string(forKey: Keys.statusBarMode) ?? "") ?? .dualLineWithArrows
        self.statusBarContentSource = StatusBarContentSource(rawValue: defaults.string(forKey: Keys.statusBarContentSource) ?? "") ?? .followCard
        let loadedShowStatusBar: Bool
        if defaults.bool(forKey: Keys.hasSavedShowStatusBar) {
            loadedShowStatusBar = defaults.bool(forKey: Keys.showStatusBar)
        } else {
            loadedShowStatusBar = true
        }
        var loadedShowDesktop: Bool
        if defaults.bool(forKey: Keys.hasSavedShowDesktop) {
            loadedShowDesktop = defaults.bool(forKey: Keys.showDesktopWidget)
        } else {
            loadedShowDesktop = true
        }
        // Prevent accidentally hiding both desktop widget and menu bar item at the same time
        if !loadedShowStatusBar && !loadedShowDesktop {
            loadedShowDesktop = true
        }
        self.showStatusBar = loadedShowStatusBar
        self.showDesktopWidget = loadedShowDesktop
        if defaults.bool(forKey: Keys.hasSavedEnableHeavyApp) {
            self.enableHeavyAppDisplay = defaults.bool(forKey: Keys.enableHeavyAppDisplay)
        } else {
            self.enableHeavyAppDisplay = true
        }
        let savedThreshold = defaults.double(forKey: Keys.heavyThresholdMBps)
        self.heavyThresholdMBps = savedThreshold > 0 ? savedThreshold : 1.0
        let savedDuration = defaults.double(forKey: Keys.heavyDurationSeconds)
        self.heavyDurationSeconds = savedDuration > 0 ? savedDuration : 5.0
        if let data = defaults.data(forKey: Keys.uploadColor),
           let decoded = try? JSONDecoder().decode(RGBColor.self, from: data) {
            self.uploadColor = decoded
        } else {
            self.uploadColor = .defaultUpload
        }
        if let data = defaults.data(forKey: Keys.downloadColor),
           let decoded = try? JSONDecoder().decode(RGBColor.self, from: data) {
            self.downloadColor = decoded
        } else {
            self.downloadColor = .defaultDownload
        }
        if defaults.bool(forKey: Keys.hasSavedGlassEffect) {
            self.enableGlassEffect = defaults.bool(forKey: Keys.enableGlassEffect)
        } else {
            self.enableGlassEffect = true
        }
        self.followSystemTransparency = defaults.bool(forKey: Keys.followSystemTransparency)
        if let data = defaults.data(forKey: Keys.backgroundColor),
           let decoded = try? JSONDecoder().decode(RGBColor.self, from: data) {
            self.backgroundColor = decoded
        } else {
            self.backgroundColor = .defaultBackground
        }
        if defaults.bool(forKey: Keys.hasSavedBackgroundOpacity) {
            self.backgroundOpacity = min(max(defaults.double(forKey: Keys.backgroundOpacity), 0.0), 1.0)
        } else {
            self.backgroundOpacity = 0.25
        }
        if defaults.bool(forKey: Keys.hasSavedSnapAlignment) {
            self.enableSnapAlignment = defaults.bool(forKey: Keys.enableSnapAlignment)
        } else {
            self.enableSnapAlignment = true
        }
        self.displayMode = WidgetDisplayMode(rawValue: defaults.string(forKey: Keys.displayMode) ?? "") ?? .singleCard
        self.activeSingleCard = WidgetCardKind(rawValue: defaults.string(forKey: Keys.activeSingleCard) ?? "") ?? .network
        if let data = defaults.data(forKey: Keys.memoryUsedColor),
           let decoded = try? JSONDecoder().decode(RGBColor.self, from: data) {
            self.memoryUsedColor = decoded
        } else {
            self.memoryUsedColor = .defaultDownload
        }
        if let data = defaults.data(forKey: Keys.memoryPressureColor),
           let decoded = try? JSONDecoder().decode(RGBColor.self, from: data) {
            self.memoryPressureColor = decoded
        } else {
            self.memoryPressureColor = .defaultUpload
        }
        if defaults.bool(forKey: Keys.hasSavedTopMemoryApp) {
            self.enableTopMemoryAppDisplay = defaults.bool(forKey: Keys.enableTopMemoryAppDisplay)
        } else {
            self.enableTopMemoryAppDisplay = true
        }
        let savedMemThresh = defaults.double(forKey: Keys.memoryAppThresholdGB)
        self.memoryAppThresholdGB = savedMemThresh > 0 ? savedMemThresh : 1.0
    }

    var savedOrigin: CGPoint? {
        savedOrigin(for: .network)
    }

    func saveOrigin(_ point: CGPoint) {
        saveOrigin(point, for: .network)
    }

    func savedOrigin(for kind: WidgetCardKind) -> CGPoint? {
        let defaults = UserDefaults.standard
        switch kind {
        case .network:
            guard defaults.bool(forKey: Keys.hasSavedOrigin) else { return nil }
            return CGPoint(
                x: defaults.double(forKey: Keys.windowOriginX),
                y: defaults.double(forKey: Keys.windowOriginY)
            )
        case .memory:
            guard defaults.bool(forKey: Keys.hasSavedMemOrigin) else { return nil }
            return CGPoint(
                x: defaults.double(forKey: Keys.memWindowOriginX),
                y: defaults.double(forKey: Keys.memWindowOriginY)
            )
        }
    }

    func saveOrigin(_ point: CGPoint, for kind: WidgetCardKind) {
        let defaults = UserDefaults.standard
        switch kind {
        case .network:
            defaults.set(true, forKey: Keys.hasSavedOrigin)
            defaults.set(Double(point.x), forKey: Keys.windowOriginX)
            defaults.set(Double(point.y), forKey: Keys.windowOriginY)
        case .memory:
            defaults.set(true, forKey: Keys.hasSavedMemOrigin)
            defaults.set(Double(point.x), forKey: Keys.memWindowOriginX)
            defaults.set(Double(point.y), forKey: Keys.memWindowOriginY)
        }
    }
}
