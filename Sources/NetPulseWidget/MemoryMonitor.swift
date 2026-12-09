import AppKit
import Foundation
import QuartzCore
import WidgetKit
import CNetMetrics

struct TopMemoryAppUsage {
    let id: String
    let pid: Int32
    let name: String
    let memoryGB: Double
    let icon: NSImage?
    let iconPNGData: Data?

    func toSnapshot() -> HeavyMemoryAppSnapshot {
        HeavyMemoryAppSnapshot(name: name, memoryGB: memoryGB, iconPNGData: iconPNGData, pid: pid)
    }
}

/// Bounded caches accessed exclusively on MemoryMonitor's serial `scanQueue`.
private final class MemoryScanCache: @unchecked Sendable {
    var bundleIconCache: [String: (NSImage?, Data?)] = [:]
    var pidOwnerCache: [Int32: (key: String, name: String, path: String?)] = [:]
}

@MainActor
final class MemoryMonitor: ObservableObject {
    static let visibleSegments = NetMonitor.visibleSegments
    static let leftPad = NetMonitor.leftPad
    static let rightPad = NetMonitor.rightPad
    static let historyCapacity = NetMonitor.historyCapacity
    static let sampleInterval: Double = 0.5

    nonisolated private static let bytesPerGB: Double = 1_073_741_824.0

    @Published private(set) var totalGB: Double = 0.0
    @Published private(set) var usedGB: Double = 0.0
    @Published private(set) var freeGB: Double = 0.0
    @Published private(set) var usedPercent: Double = 0.0
    @Published private(set) var pressurePercent: Double = 0.0
    @Published private(set) var usedHistory: [Double]
    @Published private(set) var pressureHistory: [Double]
    @Published private(set) var lastSampleMediaTime: CFTimeInterval = CACurrentMediaTime()
    @Published private(set) var lastSampleDuration: Double = sampleInterval
    @Published private(set) var topMemoryApp: TopMemoryAppUsage?
    @Published var isHovering: Bool = false

    private let settings: WidgetSettings
    private let scanQueue = DispatchQueue(label: "local.netpulse.memoryscan", qos: .utility)
    private var isScanningApps = false
    private var timer: DispatchSourceTimer?
    private var lastTimestamp: CFTimeInterval = 0
    private var tickCount: Int = 0
    private var initializedHistory = false

    // Bounded caches accessed exclusively on scanQueue
    private nonisolated let scanCache = MemoryScanCache()

    init(settings: WidgetSettings) {
        self.settings = settings
        self.usedHistory = Array(repeating: 0.0, count: Self.historyCapacity)
        self.pressureHistory = Array(repeating: 0.0, count: Self.historyCapacity)
        sampleNow(initial: true)
    }

    deinit {
        timer?.cancel()
    }

    func start() {
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(
            deadline: .now() + Self.sampleInterval,
            repeating: Self.sampleInterval,
            leeway: .milliseconds(15)
        )
        t.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                self?.sampleNow(initial: false)
            }
        }
        t.resume()
        timer = t
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    func pushSystemWidgetSnapshotNow() {
        writeSnapshotAsync()
        WidgetCenter.shared.reloadTimelines(ofKind: "NetPulseMemorySystemWidget")
    }

    func refreshTopAppNowIfVisible() {
        if isMemoryCardVisible && settings.enableTopMemoryAppDisplay {
            scanTopMemoryAppAsync()
        }
    }

    private var isMemoryCardVisible: Bool {
        guard settings.showDesktopWidget else { return false }
        return settings.displayMode == .dualIndependent || settings.activeSingleCard == .memory
    }

    private var isMemoryNeededInMenuBar: Bool {
        guard settings.showStatusBar, settings.statusBarMode != .iconOnly else { return false }
        switch settings.statusBarContentSource {
        case .memoryOnly, .both:
            return true
        case .networkOnly:
            return false
        case .followCard:
            return settings.displayMode == .dualIndependent || settings.activeSingleCard == .memory
        }
    }

    /// Re-evaluates visibility immediately when the user adjusts threshold or toggle in Preferences.
    var activeDisplayedTopApp: TopMemoryAppUsage? {
        guard settings.enableTopMemoryAppDisplay, let app = topMemoryApp else { return nil }
        return app.memoryGB >= settings.memoryAppThresholdGB ? app : nil
    }

    private func sampleNow(initial: Bool) {
        let cardVisible = isMemoryCardVisible
        let menuVisible = isMemoryNeededInMenuBar
        // Even if neither memory card nor memory menu bar is shown, sample slowly (every 4s) so history stays warm
        if !initial && !cardVisible && !menuVisible && (tickCount % 8 != 0) {
            tickCount += 1
            return
        }

        var stats = NetMemoryStats()
        let ok = net_read_memory_stats(&stats)
        let now = CACurrentMediaTime()

        if ok {
            let tGB = Double(stats.total_bytes) / Self.bytesPerGB
            let uGB = Double(stats.used_bytes) / Self.bytesPerGB
            let fGB = Double(stats.free_bytes) / Self.bytesPerGB
            let uPct = min(max(stats.used_percent, 0.0), 100.0)
            let pPct = min(max(stats.pressure_percent, 0.0), 100.0)

            totalGB = tGB
            usedGB = uGB
            freeGB = fGB
            usedPercent = uPct
            pressurePercent = pPct

            if !initializedHistory {
                usedHistory = Array(repeating: uPct, count: Self.historyCapacity)
                pressureHistory = Array(repeating: pPct, count: Self.historyCapacity)
                initializedHistory = true
            } else {
                usedHistory.removeFirst()
                usedHistory.append(uPct)
                pressureHistory.removeFirst()
                pressureHistory.append(pPct)
            }

            if !initial && lastTimestamp > 0 {
                lastSampleDuration = min(max(now - lastTimestamp, 0.35), 1.0)
            }
            lastSampleMediaTime = now
            lastTimestamp = now
        }

        // Only scan 600+ per-process footprints when the memory card is visible (or initial warm-up) and enabled
        if (initial || (cardVisible && tickCount % 4 == 0)) && settings.enableTopMemoryAppDisplay {
            scanTopMemoryAppAsync()
        }

        if tickCount % 12 == 0 {
            writeSnapshotAsync()
        }

        if tickCount == 4 || tickCount % 120 == 0 {
            WidgetCenter.shared.reloadTimelines(ofKind: "NetPulseMemorySystemWidget")
        }

        tickCount += 1
    }

    private func writeSnapshotAsync() {
        let visStart = Self.leftPad
        let visEnd = Self.historyCapacity - Self.rightPad + 1
        let snap = MemorySnapshot(
            totalGB: totalGB,
            usedGB: usedGB,
            freeGB: freeGB,
            usedPercent: usedPercent,
            pressurePercent: pressurePercent,
            usedHistory: Array(usedHistory[visStart..<visEnd]),
            pressureHistory: Array(pressureHistory[visStart..<visEnd]),
            topApp: activeDisplayedTopApp?.toSnapshot(),
            memoryUsedColor: settings.memoryUsedColor,
            memoryPressureColor: settings.memoryPressureColor,
            enableGlassEffect: settings.enableGlassEffect,
            followSystemTransparency: settings.followSystemTransparency,
            backgroundColor: settings.backgroundColor,
            backgroundOpacity: settings.backgroundOpacity,
            updatedAt: Date()
        )
        scanQueue.async {
            autoreleasepool {
                snap.saveToSharedLocation()
            }
        }
    }

    private func scanTopMemoryAppAsync() {
        guard !isScanningApps else { return }
        isScanningApps = true

        let cache = self.scanCache
        scanQueue.async { [weak self] in
            let topResult: TopMemoryAppUsage? = autoreleasepool {
                let maxCount = 2048
                var list = [NetProcessMemory](repeating: NetProcessMemory(), count: maxCount)
                let count = net_list_process_memory(&list, Int32(maxCount))

                if cache.pidOwnerCache.count > 768 {
                    cache.pidOwnerCache.removeAll(keepingCapacity: true)
                }

                var appBytes: [String: UInt64] = [:]
                var appNames: [String: String] = [:]
                var appPaths: [String: String] = [:]
                var appPrimaryPid: [String: (pid: Int32, bytes: UInt64)] = [:]

                let minIndividualBytes: UInt64 = 8 * 1_048_576 // skip tiny <8MB daemons for speed

                for i in 0..<Int(count) {
                    let entry = list[i]
                    guard entry.pid > 1, entry.footprint_bytes >= minIndividualBytes else { continue }
                    let resolved: (key: String, name: String, path: String?)
                    if let cached = cache.pidOwnerCache[entry.pid] {
                        resolved = cached
                    } else {
                        let computed = Self.resolveOwner(pid: entry.pid)
                        cache.pidOwnerCache[entry.pid] = computed
                        resolved = computed
                    }
                    appBytes[resolved.key, default: 0] &+= entry.footprint_bytes
                    appNames[resolved.key] = resolved.name
                    if let p = resolved.path {
                        appPaths[resolved.key] = p
                    }
                    if let existing = appPrimaryPid[resolved.key] {
                        if entry.footprint_bytes > existing.bytes {
                            appPrimaryPid[resolved.key] = (entry.pid, entry.footprint_bytes)
                        }
                    } else {
                        appPrimaryPid[resolved.key] = (entry.pid, entry.footprint_bytes)
                    }
                }

                guard let (topKey, topBytes) = appBytes.max(by: { $0.value < $1.value }) else {
                    return nil
                }
                let gb = Double(topBytes) / Self.bytesPerGB
                let name = appNames[topKey] ?? "App"
                let path = appPaths[topKey]
                let primaryPid = appPrimaryPid[topKey]?.pid ?? 0
                let (icon, png) = Self.cachedCompactIcon(in: cache, forKey: topKey, path: path)
                return TopMemoryAppUsage(
                    id: topKey,
                    pid: primaryPid,
                    name: name,
                    memoryGB: gb,
                    icon: icon,
                    iconPNGData: png
                )
            }

            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isScanningApps = false
                self.topMemoryApp = topResult
            }
        }
    }

    private nonisolated static func cachedCompactIcon(in cache: MemoryScanCache, forKey key: String, path: String?) -> (NSImage?, Data?) {
        if let existing = cache.bundleIconCache[key] {
            return existing
        }
        if cache.bundleIconCache.count >= 24 {
            cache.bundleIconCache.removeAll(keepingCapacity: true)
        }
        let pair = loadCompactIcon(forPath: path)
        cache.bundleIconCache[key] = pair
        return pair
    }

    private nonisolated static func resolveOwner(pid: Int32) -> (key: String, name: String, path: String?) {
        var currentPid = pid
        var firstExecPath: String?

        for _ in 0..<5 {
            guard currentPid > 1 else { break }

            // Fast pure-C proc_pidpath check first (avoids allocating ObjC NSRunningApplication objects)
            if let execPath = readExecPath(pid: currentPid) {
                if firstExecPath == nil { firstExecPath = execPath }
                if let outer = outermostAppBundlePath(from: execPath) {
                    let name = ((outer as NSString).lastPathComponent as NSString).deletingPathExtension
                    return (outer, name.isEmpty ? "App" : name, outer)
                }
            }

            if let running = NSRunningApplication(processIdentifier: currentPid),
               let bundleURL = running.bundleURL,
               bundleURL.pathExtension == "app" {
                let outer = outermostAppBundlePath(from: bundleURL.path) ?? bundleURL.path
                let name = ((outer as NSString).lastPathComponent as NSString).deletingPathExtension
                return (outer, name.isEmpty ? (running.localizedName ?? "App") : name, outer)
            }

            let parent = net_pid_parent(currentPid)
            if parent <= 1 || parent == currentPid { break }
            currentPid = parent
        }

        let name = firstExecPath.map { ($0 as NSString).lastPathComponent } ?? "pid-\(pid)"
        let key = firstExecPath ?? "proc:\(name)"
        return (key, name, firstExecPath)
    }

    private nonisolated static func readExecPath(pid: Int32) -> String? {
        var buf = [CChar](repeating: 0, count: 4096)
        guard net_pid_exec_path(pid, &buf, buf.count) else { return nil }
        return String(cString: buf)
    }

    private nonisolated static func outermostAppBundlePath(from path: String) -> String? {
        if let range = path.range(of: ".app/") {
            return String(path[..<range.upperBound].dropLast())
        }
        if path.hasSuffix(".app") {
            return path
        }
        return nil
    }

    /// Returns true only when `path` is a real macOS `.app` bundle declaring an actual app icon
    /// (excluding raw Unix binaries, `.xpc` services like WebKit.WebContent, and headless helper daemons
    /// for which `NSWorkspace.icon(forFile:)` would otherwise return a generic blank document icon).
    nonisolated static func hasRealAppIcon(atBundlePath path: String?) -> Bool {
        guard let path, path.hasSuffix(".app"), FileManager.default.fileExists(atPath: path) else {
            return false
        }
        if let bundle = Bundle(path: path), let info = bundle.infoDictionary {
            if let iconFile = info["CFBundleIconFile"] as? String, !iconFile.isEmpty {
                return true
            }
            if let iconName = info["CFBundleIconName"] as? String, !iconName.isEmpty {
                return true
            }
            if info["CFBundleIcons"] != nil {
                return true
            }
        }
        let resourcesDir = (path as NSString).appendingPathComponent("Contents/Resources")
        if let entries = try? FileManager.default.contentsOfDirectory(atPath: resourcesDir) {
            if entries.contains(where: { $0.hasSuffix(".icns") || $0 == "Assets.car" }) {
                return true
            }
        }
        return false
    }

    /// Downsamples a real `.app` icon immediately to a 64x64 (32pt @2x) single-rep NSImage + PNG Data inside an autoreleasepool,
    /// or returns `(nil, nil)` for non-app / iconless processes so the Memory card displays their PID instead of a blank page icon.
    private nonisolated static func loadCompactIcon(forPath path: String?) -> (NSImage?, Data?) {
        guard hasRealAppIcon(atBundlePath: path), let bundlePath = path else {
            return (nil, nil)
        }
        return autoreleasepool {
            let sourceIcon = NSWorkspace.shared.icon(forFile: bundlePath)
            let (compact, png) = rasterizeCompactIcon(source: sourceIcon, pixelSize: 64, pointSize: 32)
            return (compact, png)
        }
    }

    nonisolated static func rasterizeCompactIcon(source: NSImage, pixelSize: Int, pointSize: CGFloat) -> (NSImage, Data?) {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelSize,
            pixelsHigh: pixelSize,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return (source, nil)
        }
        rep.size = NSSize(width: pointSize, height: pointSize)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        source.draw(in: NSRect(x: 0, y: 0, width: pointSize, height: pointSize))
        NSGraphicsContext.restoreGraphicsState()

        let compact = NSImage(size: NSSize(width: pointSize, height: pointSize))
        compact.addRepresentation(rep)
        let png = rep.representation(using: .png, properties: [:])
        return (compact, png)
    }

    static func formatGB(_ gb: Double) -> String {
        if gb >= 100.0 {
            return String(format: "%.0f GB", gb)
        } else if gb >= 10.0 {
            return String(format: "%.1f GB", gb)
        } else if gb >= 1.0 {
            return String(format: "%.2f GB", gb)
        } else {
            return String(format: "%.0f MB", gb * 1024.0)
        }
    }

    static func formatValueAndUnit(_ gb: Double) -> (value: String, unit: String) {
        if gb >= 100.0 {
            return (String(format: "%.0f", gb), "GB")
        } else if gb >= 10.0 {
            return (String(format: "%.1f", gb), "GB")
        } else if gb >= 1.0 {
            return (String(format: "%.2f", gb), "GB")
        } else {
            return (String(format: "%.0f", gb * 1024.0), "MB")
        }
    }

    static func formatPercent(_ pct: Double) -> String {
        String(format: "%.0f%%", min(max(pct, 0.0), 100.0))
    }
}
