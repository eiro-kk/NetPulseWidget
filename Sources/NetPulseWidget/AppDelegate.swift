import AppKit
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var settings: WidgetSettings!
    private var monitor: NetMonitor!
    private var memoryMonitor: MemoryMonitor!
    private var primaryWindow: DesktopWidgetWindow!
    private var memoryWindow: DesktopWidgetWindow?
    private var preferencesController: PreferencesWindowController!
    private var statusItem: NSStatusItem!
    private var lastStatusBarKey: StatusBarRenderKey?
    private var sigtermSource: DispatchSourceSignal?
    private var cancellables = Set<AnyCancellable>()

    private struct StatusBarRenderKey: Equatable {
        let mode: StatusBarDisplayMode
        let content: ResolvedStatusBarContent
        let isDarkMenuBar: Bool
        let netTop: String
        let netBottom: String
        let memTop: String
        let memBottom: String
        let upColor: RGBColor
        let downColor: RGBColor
        let memUsedColor: RGBColor
        let memPressColor: RGBColor
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        settings = WidgetSettings()
        monitor = NetMonitor(settings: settings)
        memoryMonitor = MemoryMonitor(settings: settings)
        preferencesController = PreferencesWindowController(settings: settings)

        let primaryView = SwitchableWidgetRootView(
            netMonitor: monitor,
            memoryMonitor: memoryMonitor,
            settings: settings
        )

        primaryWindow = DesktopWidgetWindow(
            cardKind: .network,
            rootView: primaryView,
            settings: settings,
            onDoubleClick: { [weak self] in
                guard let self, self.settings.displayMode == .singleCard else { return }
                self.settings.activeSingleCard = (self.settings.activeSingleCard == .network) ? .memory : .network
            },
            contextMenuProvider: { [weak self] in
                let menu = NSMenu()
                self?.populateMenu(menu)
                return menu
            }
        )

        // Allow the two independent cards to snap magnetically to each other as well as system widgets
        primaryWindow.extraPeerRectsProvider = { [weak self] in
            guard let self, let memWin = self.memoryWindow, memWin.isVisible else { return [] }
            return [memWin.frame]
        }

        applyWindowVisibility()
        setupStatusBar()
        bindState()
        updateStatusBarDisplay()
        installTerminationHandler()
        monitor.start()
        memoryMonitor.start()
    }

    private func ensureMemoryWindow() -> DesktopWidgetWindow {
        if let existing = memoryWindow {
            return existing
        }
        let memoryView = MemoryWidgetView(
            memoryMonitor: memoryMonitor,
            settings: settings
        )
        let win = DesktopWidgetWindow(
            cardKind: .memory,
            rootView: memoryView,
            settings: settings,
            anchorReferenceFrame: primaryWindow.frame,
            onDoubleClick: nil,
            contextMenuProvider: { [weak self] in
                let menu = NSMenu()
                self?.populateMenu(menu)
                return menu
            }
        )
        win.extraPeerRectsProvider = { [weak self] in
            guard let self, self.primaryWindow.isVisible else { return [] }
            return [self.primaryWindow.frame]
        }
        memoryWindow = win
        return win
    }

    private func releaseMemoryWindow() {
        guard let win = memoryWindow else { return }
        win.orderOut(nil)
        win.contentView = nil
        memoryWindow = nil
    }

    private func installTerminationHandler() {
        signal(SIGTERM, SIG_IGN)
        let src = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        src.setEventHandler { [weak self] in
            self?.monitor?.stop()
            self?.memoryMonitor?.stop()
            NSApp.terminate(nil)
        }
        src.resume()
        sigtermSource = src
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitor?.stop()
        memoryMonitor?.stop()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        preferencesController?.show()
        return true
    }

    private func applyWindowVisibility() {
        if settings.showDesktopWidget {
            primaryWindow.orderFrontRegardless()
            if settings.displayMode == .dualIndependent {
                let memWin = ensureMemoryWindow()
                if settings.savedOrigin(for: .memory) == nil {
                    memWin.resetToDefaultPosition(anchorFrame: primaryWindow.frame, persist: true)
                }
                memWin.orderFrontRegardless()
            } else {
                releaseMemoryWindow()
            }
        } else {
            primaryWindow.orderOut(nil)
            releaseMemoryWindow()
        }
        monitor.syncProcessMonitorLifecycle()
        memoryMonitor.refreshTopAppNowIfVisible()
    }

    private func bindState() {
        settings.$windowLayer
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] layer in
                self?.primaryWindow.applyWindowLayer(layer)
                self?.memoryWindow?.applyWindowLayer(layer)
            }
            .store(in: &cancellables)

        settings.$isLocked
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] locked in
                self?.primaryWindow.applyLockState(locked)
                self?.memoryWindow?.applyLockState(locked)
            }
            .store(in: &cancellables)

        settings.$widgetSize
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] preset in
                self?.primaryWindow.applySize(preset)
                self?.memoryWindow?.applySize(preset)
            }
            .store(in: &cancellables)

        // `@Published` emits in `willSet` before storage updates; `.receive(on: DispatchQueue.main)`
        // runs in common runloop modes right after storage is written so the first click always sees the new state.
        settings.$showDesktopWidget
            .combineLatest(settings.$displayMode)
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _ in
                self?.applyWindowVisibility()
                self?.updateStatusBarDisplay()
            }
            .store(in: &cancellables)

        settings.$showStatusBar
            .combineLatest(settings.$statusBarMode, settings.$statusBarContentSource, settings.$activeSingleCard)
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _, _, _ in
                self?.monitor.syncProcessMonitorLifecycle()
                self?.memoryMonitor.refreshTopAppNowIfVisible()
                self?.updateStatusBarDisplay()
            }
            .store(in: &cancellables)

        settings.$enableHeavyAppDisplay
            .combineLatest(settings.$heavyThresholdMBps, settings.$heavyDurationSeconds)
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _, _ in
                self?.monitor.syncHeavyConfig()
            }
            .store(in: &cancellables)

        settings.$uploadColor
            .combineLatest(settings.$downloadColor, settings.$memoryUsedColor, settings.$memoryPressureColor)
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _, _, _ in
                self?.updateStatusBarDisplay()
            }
            .store(in: &cancellables)

        settings.$uploadColor
            .combineLatest(settings.$downloadColor, settings.$backgroundColor, settings.$backgroundOpacity)
            .dropFirst()
            .debounce(for: .milliseconds(400), scheduler: RunLoop.main)
            .sink { [weak self] _, _, _, _ in
                self?.monitor.pushSystemWidgetSnapshotNow()
                self?.memoryMonitor.pushSystemWidgetSnapshotNow()
            }
            .store(in: &cancellables)

        settings.$memoryUsedColor
            .combineLatest(settings.$memoryPressureColor, settings.$memoryAppThresholdGB, settings.$enableTopMemoryAppDisplay)
            .dropFirst()
            .debounce(for: .milliseconds(400), scheduler: RunLoop.main)
            .sink { [weak self] _, _, _, _ in
                self?.memoryMonitor.pushSystemWidgetSnapshotNow()
            }
            .store(in: &cancellables)

        settings.$enableGlassEffect
            .combineLatest(settings.$followSystemTransparency)
            .dropFirst()
            .debounce(for: .milliseconds(200), scheduler: RunLoop.main)
            .sink { [weak self] _, _ in
                self?.monitor.pushSystemWidgetSnapshotNow()
                self?.memoryMonitor.pushSystemWidgetSnapshotNow()
            }
            .store(in: &cancellables)

        settings.$appLanguage
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.updateStatusBarTooltip()
            }
            .store(in: &cancellables)

        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification)
            .sink { [weak self] _ in
                guard let self, self.settings.followSystemTransparency else { return }
                self.settings.objectWillChange.send()
                self.monitor.pushSystemWidgetSnapshotNow()
                self.memoryMonitor.pushSystemWidgetSnapshotNow()
            }
            .store(in: &cancellables)

        DistributedNotificationCenter.default()
            .publisher(for: Notification.Name("AppleInterfaceThemeChangedNotification"))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.settings.objectWillChange.send()
                self.lastStatusBarKey = nil
                self.updateStatusBarDisplay()
            }
            .store(in: &cancellables)

        monitor.$downloadMBps
            .combineLatest(monitor.$uploadMBps)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _ in
                self?.updateStatusBarDisplay()
            }
            .store(in: &cancellables)

        memoryMonitor.$usedPercent
            .combineLatest(memoryMonitor.$pressurePercent)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _ in
                self?.updateStatusBarDisplay()
            }
            .store(in: &cancellables)
    }

    private enum ResolvedStatusBarContent {
        case network
        case memory
        case both
    }

    private var resolvedStatusBarContent: ResolvedStatusBarContent {
        switch settings.statusBarContentSource {
        case .networkOnly:
            return .network
        case .memoryOnly:
            return .memory
        case .both:
            return .both
        case .followCard:
            switch settings.displayMode {
            case .singleCard:
                return settings.activeSingleCard == .memory ? .memory : .network
            case .dualIndependent:
                return .both
            }
        }
    }

    private func setupStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.imagePosition = .imageOnly
            button.target = self
            button.action = #selector(statusBarButtonClicked(_:))
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
        }
        updateStatusBarTooltip()
        // Keep `statusItem.menu` nil until clicked so BOTH left-click and right-click trigger the menu.
        statusItem.menu = nil
    }

    private func updateStatusBarTooltip() {
        let l10n = settings.l10n
        statusItem?.button?.toolTip = l10n.t(
            "NetPulseWidget 实时网络与内存监控（左键或右键点击打开菜单）",
            "NetPulseWidget Live Network & Memory Monitor (Left or Right Click for Menu)"
        )
    }

    @objc private func statusBarButtonClicked(_ sender: NSStatusBarButton) {
        guard statusItem.menu == nil else { return }
        let menu = NSMenu()
        menu.delegate = self
        populateMenu(menu)
        statusItem.menu = menu
        sender.performClick(nil)
    }

    func menuDidClose(_ menu: NSMenu) {
        if statusItem?.menu === menu {
            statusItem.menu = nil
        }
    }

    private func updateStatusBarDisplay() {
        guard let statusItem else { return }
        if statusItem.isVisible != settings.showStatusBar {
            statusItem.isVisible = settings.showStatusBar
        }
        guard settings.showStatusBar, let button = statusItem.button else {
            lastStatusBarKey = nil
            return
        }

        switch settings.statusBarMode {
        case .iconOnly:
            let iconKey = StatusBarRenderKey(
                mode: .iconOnly,
                content: .network,
                isDarkMenuBar: false,
                netTop: "",
                netBottom: "",
                memTop: "",
                memBottom: "",
                upColor: .defaultUpload,
                downColor: .defaultDownload,
                memUsedColor: .defaultDownload,
                memPressColor: .defaultUpload
            )
            guard lastStatusBarKey != iconKey else { return }
            lastStatusBarKey = iconKey

            statusItem.length = NSStatusItem.squareLength
            let image = NSImage(
                systemSymbolName: "waveform.path.ecg",
                accessibilityDescription: "NetPulseWidget"
            )
            image?.isTemplate = true
            button.title = ""
            button.image = image

        case .dualLineWithArrows, .dualLineNumbersOnly:
            let showLabels = (settings.statusBarMode == .dualLineWithArrows)
            let isDarkMenuBar = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let content = resolvedStatusBarContent
            let includesNet = (content == .network || content == .both)
            let includesMem = (content == .memory || content == .both)

            let netTopStr = includesNet ? NetMonitor.formatMBps(monitor.uploadMBps) : ""
            let netBottomStr = includesNet ? NetMonitor.formatMBps(monitor.downloadMBps) : ""
            let memTopStr = includesMem ? MemoryMonitor.formatPercent(memoryMonitor.pressurePercent) : ""
            let memBottomStr = includesMem ? MemoryMonitor.formatPercent(memoryMonitor.usedPercent) : ""

            let renderKey = StatusBarRenderKey(
                mode: settings.statusBarMode,
                content: content,
                isDarkMenuBar: isDarkMenuBar,
                netTop: netTopStr,
                netBottom: netBottomStr,
                memTop: memTopStr,
                memBottom: memBottomStr,
                upColor: includesNet ? settings.uploadColor : .defaultUpload,
                downColor: includesNet ? settings.downloadColor : .defaultDownload,
                memUsedColor: includesMem ? settings.memoryUsedColor : .defaultDownload,
                memPressColor: includesMem ? settings.memoryPressureColor : .defaultUpload
            )
            // Skip bitmap allocation & glyph rasterization completely when formatted text hasn't changed
            guard lastStatusBarKey != renderKey else { return }
            lastStatusBarKey = renderKey

            let netWidth: CGFloat = showLabels ? 66 : 58
            let memWidth: CGFloat = showLabels ? 56 : 34
            let gap: CGFloat = 6
            let height: CGFloat = 22

            let width: CGFloat
            switch content {
            case .network: width = netWidth
            case .memory: width = memWidth
            case .both: width = netWidth + gap + memWidth
            }
            if statusItem.length != width {
                statusItem.length = width
            }

            let image = renderStatusBarBitmapImage(
                content: content,
                showLabels: showLabels,
                isDarkMenuBar: isDarkMenuBar,
                netTopText: netTopStr,
                netBottomText: netBottomStr,
                memTopText: memTopStr,
                memBottomText: memBottomStr,
                netWidth: netWidth,
                memWidth: memWidth,
                gap: gap,
                size: NSSize(width: width, height: height)
            )
            button.title = ""
            button.image = image
        }
    }

    private func adaptiveMenuBarNSColor(_ rgb: RGBColor, isDarkMenuBar: Bool) -> NSColor {
        let base = NSColor(srgbRed: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1.0)
        if isDarkMenuBar {
            return base
        }
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        base.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        if b > 0.72 {
            return NSColor(hue: h, saturation: min(1.0, s * 1.15), brightness: b * 0.74, alpha: 1.0)
        }
        return base
    }

    private static let menuValueFont = NSFont.monospacedDigitSystemFont(ofSize: 9.0, weight: .semibold)
    private static let menuPrefixFont = NSFont.systemFont(ofSize: 7.5, weight: .bold)
    private static let menuRightParagraph: NSParagraphStyle = {
        let p = NSMutableParagraphStyle()
        p.alignment = .right
        p.lineBreakMode = .byClipping
        return p
    }()

    /// Renders a crisp @2x bitmap directly inside an `autoreleasepool` without retaining drawing closures.
    private func renderStatusBarBitmapImage(
        content: ResolvedStatusBarContent,
        showLabels: Bool,
        isDarkMenuBar: Bool,
        netTopText: String,
        netBottomText: String,
        memTopText: String,
        memBottomText: String,
        netWidth: CGFloat,
        memWidth: CGFloat,
        gap: CGFloat,
        size: NSSize
    ) -> NSImage {
        let valueFont = Self.menuValueFont
        let prefixFont = Self.menuPrefixFont
        let rightParagraph = Self.menuRightParagraph
        let downColor = adaptiveMenuBarNSColor(settings.downloadColor, isDarkMenuBar: isDarkMenuBar)
        let upColor = adaptiveMenuBarNSColor(settings.uploadColor, isDarkMenuBar: isDarkMenuBar)
        let memUsedColor = adaptiveMenuBarNSColor(settings.memoryUsedColor, isDarkMenuBar: isDarkMenuBar)
        let memPressColor = adaptiveMenuBarNSColor(settings.memoryPressureColor, isDarkMenuBar: isDarkMenuBar)

        return autoreleasepool {
            let scale: CGFloat = NSScreen.main?.backingScaleFactor ?? 2.0
            let pxW = max(1, Int((size.width * scale).rounded()))
            let pxH = max(1, Int((size.height * scale).rounded()))

            guard let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: pxW,
                pixelsHigh: pxH,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ) else {
                return NSImage(size: size)
            }
            rep.size = size

            func buildLine(prefix: String, text: String, color: NSColor) -> NSAttributedString {
                let result = NSMutableAttributedString()
                if showLabels {
                    result.append(NSAttributedString(
                        string: prefix + " ",
                        attributes: [
                            .font: prefixFont,
                            .foregroundColor: color.withAlphaComponent(0.90),
                            .paragraphStyle: rightParagraph
                        ]
                    ))
                }
                result.append(NSAttributedString(
                    string: text,
                    attributes: [
                        .font: valueFont,
                        .foregroundColor: color,
                        .paragraphStyle: rightParagraph
                    ]
                ))
                return result
            }

            NSGraphicsContext.saveGraphicsState()
            if let gctx = NSGraphicsContext(bitmapImageRep: rep) {
                NSGraphicsContext.current = gctx
                // Use native AppKit bottom-up coordinates (isFlipped == false) so glyphs draw upright:
                // upper row at y = 11.0 (top half), lower row at y = 0.5 (bottom half).
                let inset: CGFloat = 2
                switch content {
                case .network:
                    let w = netWidth - inset * 2
                    buildLine(prefix: "↑", text: netTopText, color: upColor)
                        .draw(in: NSRect(x: inset, y: 11.0, width: w, height: 10.5))
                    buildLine(prefix: "↓", text: netBottomText, color: downColor)
                        .draw(in: NSRect(x: inset, y: 0.5, width: w, height: 10.5))
                case .memory:
                    let w = memWidth - inset * 2
                    buildLine(prefix: "PRESS", text: memTopText, color: memPressColor)
                        .draw(in: NSRect(x: inset, y: 11.0, width: w, height: 10.5))
                    buildLine(prefix: "MEM", text: memBottomText, color: memUsedColor)
                        .draw(in: NSRect(x: inset, y: 0.5, width: w, height: 10.5))
                case .both:
                    let nw = netWidth - inset * 2
                    buildLine(prefix: "↑", text: netTopText, color: upColor)
                        .draw(in: NSRect(x: inset, y: 11.0, width: nw, height: 10.5))
                    buildLine(prefix: "↓", text: netBottomText, color: downColor)
                        .draw(in: NSRect(x: inset, y: 0.5, width: nw, height: 10.5))

                    let mx = netWidth + gap + inset
                    let mw = memWidth - inset * 2
                    buildLine(prefix: "PRESS", text: memTopText, color: memPressColor)
                        .draw(in: NSRect(x: mx, y: 11.0, width: mw, height: 10.5))
                    buildLine(prefix: "MEM", text: memBottomText, color: memUsedColor)
                        .draw(in: NSRect(x: mx, y: 0.5, width: mw, height: 10.5))
                }
            }
            NSGraphicsContext.restoreGraphicsState()

            let image = NSImage(size: size)
            image.addRepresentation(rep)
            image.isTemplate = false
            return image
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        populateMenu(menu)
    }

    private func populateMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        monitor.refreshInterfaces()
        let l10n = settings.l10n

        let netSummary = NSMenuItem(
            title: l10n.t(
                "网速: ↑ \(NetMonitor.formatMBps(monitor.uploadMBps))  ↓ \(NetMonitor.formatMBps(monitor.downloadMBps))  • \(monitor.displayedSessionCount) 会话",
                "Net: ↑ \(NetMonitor.formatMBps(monitor.uploadMBps))  ↓ \(NetMonitor.formatMBps(monitor.downloadMBps))  • \(monitor.displayedSessionCount) sockets"
            ),
            action: nil,
            keyEquivalent: ""
        )
        netSummary.isEnabled = false
        menu.addItem(netSummary)

        let memSummary = NSMenuItem(
            title: l10n.t(
                "内存: \(MemoryMonitor.formatPercent(memoryMonitor.usedPercent)) (\(MemoryMonitor.formatGB(memoryMonitor.usedGB)) / \(String(format: "%.0f GB", memoryMonitor.totalGB)))  • 压力 \(MemoryMonitor.formatPercent(memoryMonitor.pressurePercent))",
                "Mem: \(MemoryMonitor.formatPercent(memoryMonitor.usedPercent)) (\(MemoryMonitor.formatGB(memoryMonitor.usedGB)) / \(String(format: "%.0f GB", memoryMonitor.totalGB)))  • Press \(MemoryMonitor.formatPercent(memoryMonitor.pressurePercent))"
            ),
            action: nil,
            keyEquivalent: ""
        )
        memSummary.isEnabled = false
        menu.addItem(memSummary)

        menu.addItem(.separator())

        // Card mode & quick switch
        let modeItem = NSMenuItem(title: l10n.t("卡片模式（网速 / 内存）", "Card Mode (Network / Memory)"), action: nil, keyEquivalent: "")
        let modeMenu = NSMenu()
        for mode in WidgetDisplayMode.allCases {
            let item = NSMenuItem(
                title: mode.title(in: l10n),
                action: #selector(selectDisplayMode(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = mode.rawValue
            item.state = (settings.displayMode == mode) ? .on : .off
            modeMenu.addItem(item)
        }
        modeMenu.addItem(.separator())
        for kind in WidgetCardKind.allCases {
            let item = NSMenuItem(
                title: l10n.t("单卡片显示：\(kind.title(in: l10n))", "Single Card: \(kind.title(in: l10n))"),
                action: #selector(selectActiveSingleCard(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = kind.rawValue
            item.state = (settings.displayMode == .singleCard && settings.activeSingleCard == kind) ? .on : .off
            modeMenu.addItem(item)
        }
        modeItem.submenu = modeMenu
        menu.addItem(modeItem)

        if settings.displayMode == .singleCard {
            let quickSwitchTitle = settings.activeSingleCard == .network
                ? l10n.t("切换为「内存」卡片", "Switch to Memory Card")
                : l10n.t("切换为「网速」卡片", "Switch to Network Card")
            let quickSwitch = NSMenuItem(
                title: quickSwitchTitle,
                action: #selector(toggleSingleCardKind),
                keyEquivalent: ""
            )
            quickSwitch.target = self
            menu.addItem(quickSwitch)
        }

        menu.addItem(.separator())

        // Preferences
        let prefsItem = NSMenuItem(
            title: l10n.t("外观与规则设置（调色盘 / 玻璃 / 阈值）...", "Preferences (Colors / Glass / Thresholds)..."),
            action: #selector(openPreferences),
            keyEquivalent: ","
        )
        prefsItem.target = self
        menu.addItem(prefsItem)

        // Menu bar display toggle, content source & style submenu
        let statusBarItem = NSMenuItem(title: l10n.t("菜单栏显示", "Menu Bar Display"), action: nil, keyEquivalent: "")
        let statusBarMenu = NSMenu()
        let enableStatusBarItem = NSMenuItem(
            title: l10n.t("在右上角菜单栏显示", "Show in Top Menu Bar"),
            action: #selector(toggleStatusBarVisibility),
            keyEquivalent: ""
        )
        enableStatusBarItem.target = self
        enableStatusBarItem.state = settings.showStatusBar ? .on : .off
        statusBarMenu.addItem(enableStatusBarItem)
        statusBarMenu.addItem(.separator())

        for source in StatusBarContentSource.allCases {
            let item = NSMenuItem(
                title: source.title(in: l10n),
                action: #selector(selectStatusBarContentSource(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = source.rawValue
            item.state = (settings.showStatusBar && settings.statusBarContentSource == source) ? .on : .off
            statusBarMenu.addItem(item)
        }
        statusBarMenu.addItem(.separator())
        for mode in StatusBarDisplayMode.allCases {
            let item = NSMenuItem(
                title: mode.title(in: l10n),
                action: #selector(selectStatusBarMode(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = mode.rawValue
            item.state = (settings.showStatusBar && settings.statusBarMode == mode) ? .on : .off
            statusBarMenu.addItem(item)
        }
        statusBarItem.submenu = statusBarMenu
        menu.addItem(statusBarItem)

        let menuBarQuickToggleItem = NSMenuItem(
            title: settings.showStatusBar
                ? l10n.t("隐藏右上角菜单栏显示", "Hide Menu Bar Display")
                : l10n.t("开启右上角菜单栏显示", "Show Menu Bar Display"),
            action: #selector(toggleStatusBarVisibility),
            keyEquivalent: ""
        )
        menuBarQuickToggleItem.target = self
        menu.addItem(menuBarQuickToggleItem)

        let visibilityItem = NSMenuItem(
            title: settings.showDesktopWidget
                ? l10n.t("隐藏桌面小组件", "Hide Desktop Widget")
                : l10n.t("显示桌面小组件", "Show Desktop Widget"),
            action: #selector(toggleWidgetVisibility),
            keyEquivalent: ""
        )
        visibilityItem.target = self
        menu.addItem(visibilityItem)

        let lockItem = NSMenuItem(
            title: l10n.t("锁定桌面位置", "Lock Widget Position"),
            action: #selector(toggleLock),
            keyEquivalent: ""
        )
        lockItem.target = self
        lockItem.state = settings.isLocked ? .on : .off
        menu.addItem(lockItem)

        let resetItem = NSMenuItem(
            title: l10n.t("重置桌面位置到右上角", "Reset Position to Top-Right"),
            action: #selector(resetPosition),
            keyEquivalent: ""
        )
        resetItem.target = self
        menu.addItem(resetItem)

        menu.addItem(.separator())

        // Interface submenu
        let ifaceItem = NSMenuItem(title: l10n.t("监控网卡", "Network Interface"), action: nil, keyEquivalent: "")
        let ifaceMenu = NSMenu()
        let autoItem = NSMenuItem(
            title: l10n.t("自动 (所有物理网卡 en*)", "Auto (All Physical NICs en*)"),
            action: #selector(selectInterface(_:)),
            keyEquivalent: ""
        )
        autoItem.target = self
        autoItem.representedObject = ""
        autoItem.state = settings.selectedInterface.isEmpty ? .on : .off
        ifaceMenu.addItem(autoItem)
        ifaceMenu.addItem(.separator())

        for iface in monitor.availableInterfaces {
            let item = NSMenuItem(
                title: iface,
                action: #selector(selectInterface(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = iface
            item.state = (settings.selectedInterface == iface) ? .on : .off
            ifaceMenu.addItem(item)
        }
        ifaceItem.submenu = ifaceMenu
        menu.addItem(ifaceItem)

        // Session mode submenu
        let sessionItem = NSMenuItem(title: l10n.t("底部会话统计口径", "Session Count Metric"), action: nil, keyEquivalent: "")
        let sessionMenu = NSMenu()
        for mode in SessionCountMode.allCases {
            let item = NSMenuItem(
                title: mode.title(in: l10n),
                action: #selector(selectSessionMode(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = mode.rawValue
            item.state = (settings.sessionMode == mode) ? .on : .off
            sessionMenu.addItem(item)
        }
        sessionItem.submenu = sessionMenu
        menu.addItem(sessionItem)

        // Window layer submenu
        let layerItem = NSMenuItem(title: l10n.t("桌面窗口层级", "Window Layer"), action: nil, keyEquivalent: "")
        let layerMenu = NSMenu()
        for layer in WidgetWindowLayer.allCases {
            let item = NSMenuItem(
                title: layer.title(in: l10n),
                action: #selector(selectWindowLayer(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = layer.rawValue
            item.state = (settings.windowLayer == layer) ? .on : .off
            layerMenu.addItem(item)
        }
        layerItem.submenu = layerMenu
        menu.addItem(layerItem)

        // Size submenu
        let sizeItem = NSMenuItem(title: l10n.t("桌面组件尺寸", "Widget Size"), action: nil, keyEquivalent: "")
        let sizeMenu = NSMenu()
        for preset in WidgetSizePreset.allCases {
            let item = NSMenuItem(
                title: preset.title(in: l10n),
                action: #selector(selectWidgetSize(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = preset.rawValue
            item.state = (settings.widgetSize == preset) ? .on : .off
            sizeMenu.addItem(item)
        }
        sizeItem.submenu = sizeMenu
        menu.addItem(sizeItem)

        // Language submenu (always displays bilingual label so users can always find it)
        let langItem = NSMenuItem(title: l10n.t("语言 / Language", "Language / 语言"), action: nil, keyEquivalent: "")
        let langMenu = NSMenu()
        for lang in AppLanguage.allCases {
            let item = NSMenuItem(
                title: lang.menuTitle(in: l10n),
                action: #selector(selectAppLanguage(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = lang.rawValue
            item.state = (settings.appLanguage == lang) ? .on : .off
            langMenu.addItem(item)
        }
        langItem.submenu = langMenu
        menu.addItem(langItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: l10n.t("退出 NetPulseWidget", "Quit NetPulseWidget"),
            action: #selector(quitApp),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)
    }

    @objc private func openPreferences() {
        preferencesController.show()
    }

    @objc private func selectDisplayMode(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String,
           let mode = WidgetDisplayMode(rawValue: raw) {
            settings.displayMode = mode
        }
    }

    @objc private func selectActiveSingleCard(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String,
           let kind = WidgetCardKind(rawValue: raw) {
            settings.displayMode = .singleCard
            settings.activeSingleCard = kind
        }
    }

    @objc private func toggleSingleCardKind() {
        settings.activeSingleCard = (settings.activeSingleCard == .network) ? .memory : .network
    }

    @objc private func toggleStatusBarVisibility() {
        settings.setStatusBarVisible(!settings.showStatusBar)
    }

    @objc private func toggleWidgetVisibility() {
        settings.setDesktopWidgetVisible(!settings.showDesktopWidget)
    }

    @objc private func toggleLock() {
        settings.isLocked.toggle()
    }

    @objc private func resetPosition() {
        primaryWindow.resetToDefaultPosition()
        if let memWin = memoryWindow {
            memWin.resetToDefaultPosition(anchorFrame: primaryWindow.frame)
        } else {
            // Clear saved memory origin so next Dual Card switch re-anchors neatly next to primaryWindow
            UserDefaults.standard.removeObject(forKey: "netpulse.hasSavedMemOrigin")
        }
    }

    @objc private func selectStatusBarMode(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String,
           let mode = StatusBarDisplayMode(rawValue: raw) {
            if !settings.showStatusBar {
                settings.setStatusBarVisible(true)
            }
            settings.statusBarMode = mode
        }
    }

    @objc private func selectStatusBarContentSource(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String,
           let source = StatusBarContentSource(rawValue: raw) {
            if !settings.showStatusBar {
                settings.setStatusBarVisible(true)
            }
            settings.statusBarContentSource = source
        }
    }

    @objc private func selectInterface(_ sender: NSMenuItem) {
        if let iface = sender.representedObject as? String {
            settings.selectedInterface = iface
        }
    }

    @objc private func selectSessionMode(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String,
           let mode = SessionCountMode(rawValue: raw) {
            settings.sessionMode = mode
        }
    }

    @objc private func selectWindowLayer(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String,
           let layer = WidgetWindowLayer(rawValue: raw) {
            settings.windowLayer = layer
        }
    }

    @objc private func selectWidgetSize(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String,
           let preset = WidgetSizePreset(rawValue: raw) {
            settings.widgetSize = preset
        }
    }

    @objc private func selectAppLanguage(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String,
           let lang = AppLanguage(rawValue: raw) {
            settings.appLanguage = lang
        }
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
