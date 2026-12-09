import Foundation
import QuartzCore
import WidgetKit
import CNetMetrics

/// Thread-safe snapshot of heavy-traffic rules and live authoritative totals read by the background nettop parser.
final class HeavyConfigBox: @unchecked Sendable {
    private let lock = NSLock()
    private var enabled: Bool
    private var thresholdMBps: Double
    private var durationSeconds: Double
    private var totalUpMBps: Double = 0.0
    private var totalDownMBps: Double = 0.0

    init(enabled: Bool, thresholdMBps: Double, durationSeconds: Double) {
        self.enabled = enabled
        self.thresholdMBps = thresholdMBps
        self.durationSeconds = durationSeconds
    }

    func update(enabled: Bool, thresholdMBps: Double, durationSeconds: Double) {
        lock.lock()
        self.enabled = enabled
        self.thresholdMBps = thresholdMBps
        self.durationSeconds = durationSeconds
        lock.unlock()
    }

    func updateTotals(upMBps: Double, downMBps: Double) {
        lock.lock()
        self.totalUpMBps = upMBps
        self.totalDownMBps = downMBps
        lock.unlock()
    }

    func read() -> (enabled: Bool, thresholdMBps: Double, durationSeconds: Double, totalUpMBps: Double, totalDownMBps: Double) {
        lock.lock()
        defer { lock.unlock() }
        return (enabled, thresholdMBps, durationSeconds, totalUpMBps, totalDownMBps)
    }
}

@MainActor
final class NetMonitor: ObservableObject {
    /// Visible wave segments across the chart width.
    static let visibleSegments = 40
    /// 3 extra off-left + 4 extra off-right points so a 5-tap binomial smooth
    /// has mathematically identical values before & after each shift (zero frame jump).
    static let leftPad = 3
    static let rightPad = 4
    static let historyCapacity = visibleSegments + leftPad + rightPad
    static let sampleInterval: Double = 0.35

    private static let bytesPerMB: Double = 1_048_576.0
    private static let minScaleMBps: Double = 0.20

    @Published private(set) var downloadMBps: Double = 0.0
    @Published private(set) var uploadMBps: Double = 0.0
    @Published private(set) var downloadHistory: [Double]
    @Published private(set) var uploadHistory: [Double]
    @Published private(set) var prevChartCeilingMBps: Double = minScaleMBps
    @Published private(set) var chartCeilingMBps: Double = minScaleMBps
    @Published private(set) var lastSampleMediaTime: CFTimeInterval = CACurrentMediaTime()
    @Published private(set) var lastSampleDuration: Double = sampleInterval
    @Published private(set) var sessionStats = NetSessionStats()
    @Published private(set) var availableInterfaces: [String] = []
    @Published private(set) var activeHeavyUpload: HeavyAppUsage?
    @Published private(set) var activeHeavyDownload: HeavyAppUsage?
    @Published var isHovering: Bool = false

    private let settings: WidgetSettings
    private let heavyConfig: HeavyConfigBox
    private var processMonitor: ProcessTrafficMonitor?
    private let sessionQueue = DispatchQueue(label: "local.netpulse.sessions", qos: .utility)
    private var isReadingSessions = false
    private var timer: DispatchSourceTimer?
    private var lastCounters: NetByteCounters?
    private var lastTimestamp: CFTimeInterval = 0
    private var lastInterfaceKey: String = ""
    private var tickCount: Int = 0

    // Smoothed EMA state for silky plateau curves
    private var emaDown: Double = 0.0
    private var emaUp: Double = 0.0
    // Moving average window (~1s) for crisp readable header MB/s numbers
    private var recentDownSamples: [Double] = []
    private var recentUpSamples: [Double] = []

    init(settings: WidgetSettings) {
        self.settings = settings
        self.heavyConfig = HeavyConfigBox(
            enabled: settings.enableHeavyAppDisplay,
            thresholdMBps: settings.heavyThresholdMBps,
            durationSeconds: settings.heavyDurationSeconds
        )
        self.downloadHistory = Array(repeating: 0.0, count: Self.historyCapacity)
        self.uploadHistory = Array(repeating: 0.0, count: Self.historyCapacity)

        self.processMonitor = ProcessTrafficMonitor(
            configProvider: { [heavyConfig] in
                heavyConfig.read()
            },
            onUpdate: { [weak self] upApp, downApp in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.activeHeavyUpload = upApp?.withAuthoritativeSpeed(self.uploadMBps)
                    self.activeHeavyDownload = downApp?.withAuthoritativeSpeed(self.downloadMBps)
                }
            }
        )

        refreshInterfaces()
        sampleNow(resetBaseline: true)
    }

    deinit {
        timer?.cancel()
        processMonitor?.stop()
    }

    func syncHeavyConfig() {
        heavyConfig.update(
            enabled: settings.enableHeavyAppDisplay,
            thresholdMBps: settings.heavyThresholdMBps,
            durationSeconds: settings.heavyDurationSeconds
        )
        syncProcessMonitorLifecycle()
        if !settings.enableHeavyAppDisplay {
            activeHeavyUpload = nil
            activeHeavyDownload = nil
        }
    }

    func syncProcessMonitorLifecycle() {
        let cardVisible = isNetworkCardVisible
        if cardVisible {
            refreshSessionsAsync()
        }
        let shouldRunNettop = settings.enableHeavyAppDisplay && cardVisible
        if shouldRunNettop {
            processMonitor?.start()
        } else {
            processMonitor?.stop()
            if activeHeavyUpload != nil { activeHeavyUpload = nil }
            if activeHeavyDownload != nil { activeHeavyDownload = nil }
        }
    }

    private var isNetworkCardVisible: Bool {
        guard settings.showDesktopWidget else { return false }
        return settings.displayMode == .dualIndependent || settings.activeSingleCard == .network
    }

    func pushSystemWidgetSnapshotNow() {
        writeSnapshotAsync()
        WidgetCenter.shared.reloadTimelines(ofKind: "NetPulseSystemWidget")
    }

    func start() {
        syncProcessMonitorLifecycle()
        guard timer == nil else { return }
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(
            deadline: .now() + Self.sampleInterval,
            repeating: Self.sampleInterval,
            leeway: .milliseconds(8)
        )
        t.setEventHandler { [weak self] in
            Task { @MainActor [weak self] in
                self?.sampleNow(resetBaseline: false)
            }
        }
        t.resume()
        timer = t
    }

    func stop() {
        timer?.cancel()
        timer = nil
        processMonitor?.stopSync()
    }

    func refreshInterfaces() {
        var buffer = [CChar](repeating: 0, count: 512)
        let count = net_list_up_interfaces(&buffer, buffer.count)
        if count > 0 {
            let raw = String(cString: buffer)
            availableInterfaces = raw.split(separator: ",").map(String.init)
        } else {
            availableInterfaces = []
        }
    }

    var displayedSessionCount: Int {
        switch settings.sessionMode {
        case .tcpEstablished:
            return Int(sessionStats.tcp_established)
        case .tcpActive:
            return Int(sessionStats.tcp_active)
        case .allActive:
            return Int(sessionStats.tcp_active + sessionStats.udp_total)
        }
    }

    private func sampleNow(resetBaseline: Bool) {
        let iface = settings.selectedInterface
        let switchedInterface = (iface != lastInterfaceKey)
        lastInterfaceKey = iface

        var counters = NetByteCounters()
        let readOK = iface.withCString { cStr in
            net_read_byte_counters(iface.isEmpty ? nil : cStr, &counters)
        }

        if resetBaseline || (isNetworkCardVisible && tickCount % 6 == 0) {
            refreshSessionsAsync()
        }
        tickCount += 1

        let now = CACurrentMediaTime()
        defer {
            if readOK {
                lastCounters = counters
                lastTimestamp = now
            }
        }

        if resetBaseline || switchedInterface || !readOK || lastCounters == nil {
            if switchedInterface {
                downloadHistory = Array(repeating: 0.0, count: Self.historyCapacity)
                uploadHistory = Array(repeating: 0.0, count: Self.historyCapacity)
                prevChartCeilingMBps = Self.minScaleMBps
                chartCeilingMBps = Self.minScaleMBps
                emaDown = 0
                emaUp = 0
                recentDownSamples.removeAll()
                recentUpSamples.removeAll()
                downloadMBps = 0
                uploadMBps = 0
                lastSampleMediaTime = now
                lastSampleDuration = Self.sampleInterval
            }
            return
        }

        let dt = max(now - lastTimestamp, 0.08)
        let prev = lastCounters!
        let deltaIn = counters.bytes_in >= prev.bytes_in ? (counters.bytes_in - prev.bytes_in) : 0
        let deltaOut = counters.bytes_out >= prev.bytes_out ? (counters.bytes_out - prev.bytes_out) : 0

        let instantDown = Double(deltaIn) / Self.bytesPerMB / dt
        let instantUp = Double(deltaOut) / Self.bytesPerMB / dt

        recentDownSamples.append(instantDown)
        recentUpSamples.append(instantUp)
        if recentDownSamples.count > 3 { recentDownSamples.removeFirst() }
        if recentUpSamples.count > 3 { recentUpSamples.removeFirst() }
        downloadMBps = recentDownSamples.reduce(0, +) / Double(recentDownSamples.count)
        uploadMBps = recentUpSamples.reduce(0, +) / Double(recentUpSamples.count)

        // Keep authoritative totals synced into heavy-app attribution and re-project displayed speeds on the exact same tick
        heavyConfig.updateTotals(upMBps: uploadMBps, downMBps: downloadMBps)
        if let up = activeHeavyUpload {
            activeHeavyUpload = up.withAuthoritativeSpeed(uploadMBps)
        }
        if let down = activeHeavyDownload {
            activeHeavyDownload = down.withAuthoritativeSpeed(downloadMBps)
        }

        let downAlpha = instantDown >= emaDown ? 0.42 : 0.30
        let upAlpha = instantUp >= emaUp ? 0.42 : 0.30
        emaDown = emaDown * (1.0 - downAlpha) + instantDown * downAlpha
        emaUp = emaUp * (1.0 - upAlpha) + instantUp * upAlpha
        if emaDown < 0.0005 { emaDown = 0.0 }
        if emaUp < 0.0005 { emaUp = 0.0 }

        downloadHistory.removeFirst()
        downloadHistory.append(emaDown)
        uploadHistory.removeFirst()
        uploadHistory.append(emaUp)

        let visStart = Self.leftPad
        let visEnd = Self.historyCapacity - Self.rightPad + 1
        let visPeakDown = downloadHistory[visStart..<visEnd].max() ?? 0.0
        let visPeakUp = uploadHistory[visStart..<visEnd].max() ?? 0.0
        let windowPeak = max(visPeakDown, visPeakUp)
        let targetCeiling = max(windowPeak * 1.28, Self.minScaleMBps)

        prevChartCeilingMBps = chartCeilingMBps
        if targetCeiling > chartCeilingMBps {
            chartCeilingMBps = chartCeilingMBps * 0.35 + targetCeiling * 0.65
        } else {
            chartCeilingMBps = max(
                Self.minScaleMBps,
                chartCeilingMBps * 0.92 + targetCeiling * 0.08
            )
        }

        lastSampleMediaTime = now
        lastSampleDuration = min(max(dt, 0.25), 0.7)

        if tickCount % 12 == 0 {
            writeSnapshotAsync()
        }

        if tickCount == 4 || tickCount % 170 == 0 {
            WidgetCenter.shared.reloadTimelines(ofKind: "NetPulseSystemWidget")
        }
    }

    private func writeSnapshotAsync() {
        let visibleSliceStart = Self.leftPad
        let visibleSliceEnd = Self.historyCapacity - Self.rightPad + 1
        let snap = BandwidthSnapshot(
            downloadMBps: downloadMBps,
            uploadMBps: uploadMBps,
            downloadHistory: Array(downloadHistory[visibleSliceStart..<visibleSliceEnd]),
            uploadHistory: Array(uploadHistory[visibleSliceStart..<visibleSliceEnd]),
            ceilingMBps: chartCeilingMBps,
            sessionCount: displayedSessionCount,
            sessionLabel: settings.sessionMode.shortLabel,
            interfaceName: settings.selectedInterface,
            updatedAt: Date(),
            heavyUpload: activeHeavyUpload?.toSnapshot(),
            heavyDownload: activeHeavyDownload?.toSnapshot(),
            uploadColor: settings.uploadColor,
            downloadColor: settings.downloadColor,
            enableGlassEffect: settings.enableGlassEffect,
            followSystemTransparency: settings.followSystemTransparency,
            backgroundColor: settings.backgroundColor,
            backgroundOpacity: settings.backgroundOpacity
        )
        sessionQueue.async {
            autoreleasepool {
                snap.saveToSharedLocation()
            }
        }
    }

    private func refreshSessionsAsync() {
        guard !isReadingSessions else { return }
        isReadingSessions = true

        sessionQueue.async { [weak self] in
            var stats = NetSessionStats()
            let ok = autoreleasepool {
                net_read_session_stats(&stats)
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isReadingSessions = false
                if ok {
                    self.sessionStats = stats
                }
            }
        }
    }

    static func formatMBps(_ value: Double) -> String {
        if value >= 100.0 {
            return String(format: "%.1f MB/s", value)
        } else {
            return String(format: "%.2f MB/s", value)
        }
    }

    static func formatMBpsValueOnly(_ value: Double) -> String {
        if value >= 100.0 {
            return String(format: "%.1f", value)
        } else {
            return String(format: "%.2f", value)
        }
    }

    static func formatSessionCount(_ count: Int) -> String {
        sessionNumberFormatter.string(from: NSNumber(value: count)) ?? "\(count)"
    }

    private static let sessionNumberFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.groupingSeparator = ","
        return formatter
    }()
}
