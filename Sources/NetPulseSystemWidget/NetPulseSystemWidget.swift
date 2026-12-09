import WidgetKit
import SwiftUI
import Foundation
import AppKit
import CNetMetrics

struct NetPulseEntry: TimelineEntry {
    let date: Date
    let downloadMBps: Double
    let uploadMBps: Double
    let downloadHistory: [Double]
    let uploadHistory: [Double]
    let ceilingMBps: Double
    let sessionCount: Int
    let sessionLabel: String
    let interfaceName: String
    let heavyUpload: HeavyAppSnapshot?
    let heavyDownload: HeavyAppSnapshot?
    let uploadColor: RGBColor
    let downloadColor: RGBColor
    let enableGlassEffect: Bool
    let followSystemTransparency: Bool
    let backgroundColor: RGBColor
    let backgroundOpacity: Double

    static var placeholder: NetPulseEntry {
        let sampleDown: [Double] = [
            0.0, 0.0, 0.2, 1.4, 4.2, 7.6, 9.4, 9.8, 9.5, 9.9,
            10.2, 10.0, 9.4, 9.1, 9.3, 9.6, 9.8, 9.7, 9.8, 9.7
        ]
        let sampleUp: [Double] = [
            0.0, 0.0, 0.1, 0.4, 1.1, 1.5, 1.7, 1.6, 1.8, 1.7,
            1.6, 1.8, 1.7, 1.5, 1.6, 1.7, 1.6, 1.5, 1.6, 1.6
        ]
        return NetPulseEntry(
            date: Date(),
            downloadMBps: 9.72,
            uploadMBps: 1.64,
            downloadHistory: sampleDown,
            uploadHistory: sampleUp,
            ceilingMBps: 12.5,
            sessionCount: 42,
            sessionLabel: "SESSIONS",
            interfaceName: "",
            heavyUpload: nil,
            heavyDownload: nil,
            uploadColor: .defaultUpload,
            downloadColor: .defaultDownload,
            enableGlassEffect: true,
            followSystemTransparency: false,
            backgroundColor: .defaultBackground,
            backgroundOpacity: 0.36
        )
    }

    static func liveSample() -> NetPulseEntry {
        if let snap = BandwidthSnapshot.loadFromSharedLocation(maxAgeSeconds: 180) {
            return NetPulseEntry(
                date: Date(),
                downloadMBps: snap.downloadMBps,
                uploadMBps: snap.uploadMBps,
                downloadHistory: snap.downloadHistory,
                uploadHistory: snap.uploadHistory,
                ceilingMBps: max(snap.ceilingMBps, 0.20),
                sessionCount: snap.sessionCount,
                sessionLabel: snap.sessionLabel.isEmpty ? "SESSIONS" : snap.sessionLabel,
                interfaceName: snap.interfaceName,
                heavyUpload: snap.heavyUpload,
                heavyDownload: snap.heavyDownload,
                uploadColor: snap.uploadColor ?? .defaultUpload,
                downloadColor: snap.downloadColor ?? .defaultDownload,
                enableGlassEffect: snap.enableGlassEffect ?? true,
                followSystemTransparency: snap.followSystemTransparency ?? false,
                backgroundColor: snap.backgroundColor ?? .defaultBackground,
                backgroundOpacity: snap.backgroundOpacity ?? 0.36
            )
        }

        var c1 = NetByteCounters()
        var c2 = NetByteCounters()
        let ok1 = net_read_byte_counters(nil, &c1)
        Thread.sleep(forTimeInterval: 0.35)
        let ok2 = net_read_byte_counters(nil, &c2)

        var downMB = 0.0
        var upMB = 0.0
        if ok1 && ok2 {
            let dIn = c2.bytes_in >= c1.bytes_in ? (c2.bytes_in - c1.bytes_in) : 0
            let dOut = c2.bytes_out >= c1.bytes_out ? (c2.bytes_out - c1.bytes_out) : 0
            downMB = Double(dIn) / 1_048_576.0 / 0.35
            upMB = Double(dOut) / 1_048_576.0 / 0.35
        }

        var stats = NetSessionStats()
        var sessions = 0
        if net_read_session_stats(&stats) {
            sessions = Int(stats.tcp_established > 0 ? stats.tcp_established : stats.tcp_total)
        }

        let peak = max(max(downMB, upMB) * 1.28, 0.20)
        return NetPulseEntry(
            date: Date(),
            downloadMBps: downMB,
            uploadMBps: upMB,
            downloadHistory: Array(repeating: downMB, count: 20),
            uploadHistory: Array(repeating: upMB, count: 20),
            ceilingMBps: peak,
            sessionCount: sessions,
            sessionLabel: "SESSIONS",
            interfaceName: "",
            heavyUpload: nil,
            heavyDownload: nil,
            uploadColor: .defaultUpload,
            downloadColor: .defaultDownload,
            enableGlassEffect: true,
            followSystemTransparency: false,
            backgroundColor: .defaultBackground,
            backgroundOpacity: 0.36
        )
    }
}

struct NetPulseTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> NetPulseEntry {
        .placeholder
    }

    func getSnapshot(in context: Context, completion: @escaping (NetPulseEntry) -> Void) {
        if context.isPreview {
            completion(.placeholder)
        } else {
            completion(.liveSample())
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NetPulseEntry>) -> Void) {
        let entry = NetPulseEntry.liveSample()
        let nextUpdate = Calendar.current.date(byAdding: .minute, value: 1, to: Date()) ?? Date().addingTimeInterval(60)
        let timeline = Timeline(entries: [entry], policy: .after(nextUpdate))
        completion(timeline)
    }
}

struct NetPulseSystemWidgetView: View {
    let entry: NetPulseEntry
    @Environment(\.widgetFamily) private var family

    private var downloadColor: Color { entry.downloadColor.swiftUIColor }
    private var uploadColor: Color { entry.uploadColor.swiftUIColor }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Top Header: UP on top, DOWN below
            VStack(spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrowtriangle.up.fill")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(uploadColor)
                            .offset(y: -0.5)
                        Text("UP")
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(Color.white.opacity(0.92))
                    }
                    Spacer(minLength: 4)
                    Text(formatMBps(entry.uploadMBps))
                        .font(.system(size: 12.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(uploadColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.78)
                }

                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrowtriangle.down.fill")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(downloadColor)
                            .offset(y: -0.5)
                        Text("DOWN")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.56))
                    }
                    Spacer(minLength: 4)
                    Text(formatMBps(entry.downloadMBps))
                        .font(.system(size: 12.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(downloadColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.78)
                }
            }

            Spacer(minLength: 6)

            // Smooth S-curve dual waveform chart
            StaticSmoothWaveChart(
                downloadValues: entry.downloadHistory,
                uploadValues: entry.uploadHistory,
                ceiling: entry.ceilingMBps,
                downloadColor: downloadColor,
                uploadColor: uploadColor
            )
            .frame(height: family == .systemMedium ? 60 : 50)

            Spacer(minLength: 4)

            // Bottom metric slot (fixed 42pt height)
            bottomSlot
                .frame(height: 42)
        }
        .padding(.horizontal, 2)
        .containerBackground(for: .widget) {
            if entry.followSystemTransparency {
                Color.clear
            } else {
                ZStack {
                    if entry.enableGlassEffect {
                        Rectangle().fill(.ultraThinMaterial)
                    }
                    entry.backgroundColor.swiftUIColor.opacity(entry.backgroundOpacity)
                }
            }
        }
    }

    @ViewBuilder
    private var bottomSlot: some View {
        if let up = entry.heavyUpload, let down = entry.heavyDownload {
            VStack(spacing: 2) {
                splitHeavyRow(app: up, isUpload: true, accent: uploadColor)
                Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5)
                splitHeavyRow(app: down, isUpload: false, accent: downloadColor)
            }
        } else if let up = entry.heavyUpload {
            singleHeavyRow(app: up, isUpload: true, accent: uploadColor)
        } else if let down = entry.heavyDownload {
            singleHeavyRow(app: down, isUpload: false, accent: downloadColor)
        } else {
            HStack(alignment: .lastTextBaseline, spacing: 6) {
                Text(entry.sessionLabel)
                    .font(.system(size: 9.5, weight: .semibold))
                    .tracking(0.5)
                    .foregroundStyle(Color.white.opacity(0.38))
                    .padding(.bottom, 4)

                Spacer(minLength: 4)

                Text(formatSessions(entry.sessionCount))
                    .font(.system(size: 34, weight: .regular))
                    .monospacedDigit()
                    .foregroundStyle(Color.white.opacity(0.92))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
        }
    }

    @ViewBuilder
    private func appIconView(data: Data?, size: CGFloat, radius: CGFloat) -> some View {
        if let data, let nsImg = NSImage(data: data) {
            Image(nsImage: nsImg)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        } else {
            Image(systemName: "network")
                .font(.system(size: size * 0.58, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.75))
                .frame(width: size, height: size)
                .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
    }

    private func singleHeavyRow(app: HeavyAppSnapshot, isUpload: Bool, accent: Color) -> some View {
        HStack(alignment: .center, spacing: 6) {
            ZStack(alignment: .bottomTrailing) {
                appIconView(data: app.iconPNGData, size: 28, radius: 6)
                Image(systemName: isUpload ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill")
                    .font(.system(size: 7.0, weight: .bold))
                    .foregroundStyle(accent)
                    .padding(2)
                    .background(Color(red: 0.08, green: 0.085, blue: 0.095).opacity(0.92), in: Circle())
                    .offset(x: 2.5, y: 2.5)
            }
            Spacer(minLength: 4)
            HStack(alignment: .lastTextBaseline, spacing: 2.5) {
                Text(formatMBpsValueOnly(app.speedMBps))
                    .font(.system(size: 25, weight: .regular))
                    .monospacedDigit()
                    .foregroundStyle(accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.62)
                Text("MB/s")
                    .font(.system(size: 9.0, weight: .semibold))
                    .foregroundStyle(accent.opacity(0.76))
            }
        }
    }

    private func splitHeavyRow(app: HeavyAppSnapshot, isUpload: Bool, accent: Color) -> some View {
        HStack(alignment: .center, spacing: 5) {
            appIconView(data: app.iconPNGData, size: 16, radius: 3.5)
            Image(systemName: isUpload ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill")
                .font(.system(size: 6.5, weight: .bold))
                .foregroundStyle(accent.opacity(0.90))
            Spacer(minLength: 4)
            Text(formatMBps(app.speedMBps))
                .font(.system(size: 12.0, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(accent)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(height: 18)
    }

    private func formatMBps(_ value: Double) -> String {
        value >= 100.0 ? String(format: "%.1f MB/s", value) : String(format: "%.2f MB/s", value)
    }

    private func formatMBpsValueOnly(_ value: Double) -> String {
        value >= 100.0 ? String(format: "%.1f", value) : String(format: "%.2f", value)
    }

    private func formatSessions(_ count: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.groupingSeparator = ","
        return formatter.string(from: NSNumber(value: count)) ?? "\(count)"
    }
}

struct StaticSmoothWaveChart: View {
    let downloadValues: [Double]
    let uploadValues: [Double]
    let ceiling: Double
    let downloadColor: Color
    let uploadColor: Color

    var body: some View {
        Canvas { context, size in
            guard size.width > 4, size.height > 4 else { return }

            let topInset: CGFloat = 5
            let bottomInset: CGFloat = 1.5
            let baselineY = size.height - bottomInset
            let usableHeight = max(baselineY - topInset, 1)
            let safeCeiling = max(ceiling, 0.01)

            let refY = topInset + usableHeight * 0.16
            var dashed = Path()
            dashed.move(to: CGPoint(x: 0, y: refY))
            dashed.addLine(to: CGPoint(x: size.width, y: refY))
            context.stroke(
                dashed,
                with: .color(downloadColor.opacity(0.14)),
                style: StrokeStyle(lineWidth: 0.75, dash: [3.0, 2.8])
            )

            let upPts = makePoints(binomialSmooth(uploadValues), size: size, baselineY: baselineY, usableHeight: usableHeight, ceiling: safeCeiling)
            let downPts = makePoints(binomialSmooth(downloadValues), size: size, baselineY: baselineY, usableHeight: usableHeight, ceiling: safeCeiling)

            if upPts.count >= 2 {
                let curve = monotoneSpline(upPts)
                context.fill(
                    closedArea(curve, points: upPts, bottomY: baselineY),
                    with: .linearGradient(
                        Gradient(colors: [uploadColor.opacity(0.28), uploadColor.opacity(0.15), uploadColor.opacity(0.04)]),
                        startPoint: CGPoint(x: 0, y: topInset),
                        endPoint: CGPoint(x: 0, y: baselineY)
                    )
                )
            }

            if downPts.count >= 2 {
                let curve = monotoneSpline(downPts)
                context.fill(
                    closedArea(curve, points: downPts, bottomY: baselineY),
                    with: .linearGradient(
                        Gradient(colors: [downloadColor.opacity(0.34), downloadColor.opacity(0.18), downloadColor.opacity(0.05)]),
                        startPoint: CGPoint(x: 0, y: topInset),
                        endPoint: CGPoint(x: 0, y: baselineY)
                    )
                )
            }

            if upPts.count >= 2 {
                context.stroke(
                    monotoneSpline(upPts),
                    with: .color(uploadColor.opacity(0.50)),
                    style: StrokeStyle(lineWidth: 1.0, lineCap: .round, lineJoin: .round)
                )
            }

            if downPts.count >= 2 {
                context.stroke(
                    monotoneSpline(downPts),
                    with: .color(downloadColor.opacity(0.56)),
                    style: StrokeStyle(lineWidth: 1.05, lineCap: .round, lineJoin: .round)
                )
            }
        }
    }

    private func binomialSmooth(_ values: [Double]) -> [Double] {
        let n = values.count
        guard n >= 5 else { return values }
        var out = values
        for i in 2..<(n - 2) {
            out[i] = (values[i - 2] + 4 * values[i - 1] + 6 * values[i] + 4 * values[i + 1] + values[i + 2]) / 16.0
        }
        return out
    }

    private func makePoints(_ values: [Double], size: CGSize, baselineY: CGFloat, usableHeight: CGFloat, ceiling: Double) -> [CGPoint] {
        guard values.count >= 2 else { return [] }
        let stepX = size.width / CGFloat(values.count - 1)
        return values.enumerated().map { idx, v in
            let norm = min(max(v / ceiling, 0.0), 1.0)
            return CGPoint(x: CGFloat(idx) * stepX, y: baselineY - usableHeight * CGFloat(norm))
        }
    }

    private func monotoneSpline(_ pts: [CGPoint]) -> Path {
        var path = Path()
        let n = pts.count
        guard n >= 2 else { return path }
        if n == 2 {
            path.move(to: pts[0])
            path.addLine(to: pts[1])
            return path
        }
        var dx = [CGFloat](repeating: 0, count: n - 1)
        var delta = [CGFloat](repeating: 0, count: n - 1)
        for i in 0..<(n - 1) {
            dx[i] = max(pts[i + 1].x - pts[i].x, 0.0001)
            delta[i] = (pts[i + 1].y - pts[i].y) / dx[i]
        }
        var m = [CGFloat](repeating: 0, count: n)
        m[0] = delta[0]
        m[n - 1] = delta[n - 2]
        for i in 1..<(n - 1) {
            m[i] = (delta[i - 1] * delta[i] <= 0) ? 0 : (delta[i - 1] + delta[i]) * 0.5
        }
        for i in 0..<(n - 1) {
            if abs(delta[i]) < 1e-6 {
                m[i] = 0
                m[i + 1] = 0
            } else {
                let a = m[i] / delta[i]
                let b = m[i + 1] / delta[i]
                let h = hypot(a, b)
                if h > 3.0 {
                    let s = 3.0 / h
                    m[i] = s * a * delta[i]
                    m[i + 1] = s * b * delta[i]
                }
            }
        }
        path.move(to: pts[0])
        for i in 0..<(n - 1) {
            let h = dx[i]
            path.addCurve(
                to: pts[i + 1],
                control1: CGPoint(x: pts[i].x + h / 3, y: pts[i].y + m[i] * h / 3),
                control2: CGPoint(x: pts[i + 1].x - h / 3, y: pts[i + 1].y - m[i + 1] * h / 3)
            )
        }
        return path
    }

    private func closedArea(_ curve: Path, points: [CGPoint], bottomY: CGFloat) -> Path {
        var area = curve
        guard let first = points.first, let last = points.last else { return area }
        area.addLine(to: CGPoint(x: last.x, y: bottomY))
        area.addLine(to: CGPoint(x: first.x, y: bottomY))
        area.closeSubpath()
        return area
    }
}

private func isSimplifiedChineseLocale() -> Bool {
    guard let first = Locale.preferredLanguages.first?.lowercased() else { return false }
    return first.hasPrefix("zh-hans") || first == "zh" || first == "zh-cn" || first == "zh_cn"
}

struct NetPulseSystemWidget: Widget {
    let kind: String = "NetPulseSystemWidget"

    var body: some WidgetConfiguration {
        let zh = isSimplifiedChineseLocale()
        return StaticConfiguration(kind: kind, provider: NetPulseTimelineProvider()) { entry in
            NetPulseSystemWidgetView(entry: entry)
        }
        .configurationDisplayName(zh ? "NetPulse 实时带宽" : "NetPulse Live Bandwidth")
        .description(zh
            ? "展示上传/下载实时带宽（MB/s）、双色平滑波形、活跃会话或高占用程序速率。"
            : "Live upload/download bandwidth (MB/s), dual smooth waveforms, active sockets, and heavy app indicator.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - macOS System Memory Widget (NetPulse 内存监控)

struct NetPulseMemoryEntry: TimelineEntry {
    let date: Date
    let totalGB: Double
    let usedGB: Double
    let freeGB: Double
    let usedPercent: Double
    let pressurePercent: Double
    let usedHistory: [Double]
    let pressureHistory: [Double]
    let topApp: HeavyMemoryAppSnapshot?
    let usedColor: RGBColor
    let pressureColor: RGBColor
    let enableGlassEffect: Bool
    let followSystemTransparency: Bool
    let backgroundColor: RGBColor
    let backgroundOpacity: Double

    static var placeholder: NetPulseMemoryEntry {
        NetPulseMemoryEntry(
            date: Date(),
            totalGB: 24.0,
            usedGB: 14.2,
            freeGB: 9.8,
            usedPercent: 59.2,
            pressurePercent: 28.0,
            usedHistory: [52, 53, 54, 55, 56, 57, 58, 59, 59, 60, 59, 58, 59, 59, 60, 59, 59, 59, 59, 59],
            pressureHistory: [20, 21, 22, 24, 26, 28, 29, 28, 27, 28, 29, 28, 27, 28, 28, 28, 27, 28, 28, 28],
            topApp: nil,
            usedColor: .defaultDownload,
            pressureColor: .defaultUpload,
            enableGlassEffect: true,
            followSystemTransparency: false,
            backgroundColor: .defaultBackground,
            backgroundOpacity: 0.25
        )
    }

    static func liveSample() -> NetPulseMemoryEntry {
        if let snap = MemorySnapshot.loadFromSharedLocation(maxAgeSeconds: 180) {
            return NetPulseMemoryEntry(
                date: Date(),
                totalGB: snap.totalGB,
                usedGB: snap.usedGB,
                freeGB: snap.freeGB,
                usedPercent: snap.usedPercent,
                pressurePercent: snap.pressurePercent,
                usedHistory: snap.usedHistory,
                pressureHistory: snap.pressureHistory,
                topApp: snap.topApp,
                usedColor: snap.memoryUsedColor ?? .defaultDownload,
                pressureColor: snap.memoryPressureColor ?? .defaultUpload,
                enableGlassEffect: snap.enableGlassEffect ?? true,
                followSystemTransparency: snap.followSystemTransparency ?? false,
                backgroundColor: snap.backgroundColor ?? .defaultBackground,
                backgroundOpacity: snap.backgroundOpacity ?? 0.25
            )
        }

        var stats = NetMemoryStats()
        if net_read_memory_stats(&stats) {
            let gb = 1_073_741_824.0
            return NetPulseMemoryEntry(
                date: Date(),
                totalGB: Double(stats.total_bytes) / gb,
                usedGB: Double(stats.used_bytes) / gb,
                freeGB: Double(stats.free_bytes) / gb,
                usedPercent: stats.used_percent,
                pressurePercent: stats.pressure_percent,
                usedHistory: Array(repeating: stats.used_percent, count: 20),
                pressureHistory: Array(repeating: stats.pressure_percent, count: 20),
                topApp: nil,
                usedColor: .defaultDownload,
                pressureColor: .defaultUpload,
                enableGlassEffect: true,
                followSystemTransparency: false,
                backgroundColor: .defaultBackground,
                backgroundOpacity: 0.25
            )
        }
        return .placeholder
    }
}

struct NetPulseMemoryTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> NetPulseMemoryEntry { .placeholder }
    func getSnapshot(in context: Context, completion: @escaping (NetPulseMemoryEntry) -> Void) {
        completion(context.isPreview ? .placeholder : .liveSample())
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<NetPulseMemoryEntry>) -> Void) {
        let entry = NetPulseMemoryEntry.liveSample()
        let next = Calendar.current.date(byAdding: .minute, value: 1, to: Date()) ?? Date().addingTimeInterval(60)
        completion(Timeline(entries: [entry], policy: .after(next)))
    }
}

struct NetPulseMemorySystemWidgetView: View {
    let entry: NetPulseMemoryEntry
    @Environment(\.widgetFamily) private var family

    private var usedColor: Color { entry.usedColor.swiftUIColor }
    private var pressureColor: Color { entry.pressureColor.swiftUIColor }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrowtriangle.up.fill")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(pressureColor)
                            .offset(y: -0.5)
                        Text("PRESS")
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(Color.white.opacity(0.92))
                    }
                    Spacer(minLength: 4)
                    Text(String(format: "%.0f%%", entry.pressurePercent))
                        .font(.system(size: 12.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(pressureColor)
                }

                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrowtriangle.down.fill")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(usedColor)
                            .offset(y: -0.5)
                        Text("MEM")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.56))
                    }
                    Spacer(minLength: 4)
                    Text(String(format: "%.0f%%", entry.usedPercent))
                        .font(.system(size: 12.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(usedColor)
                }
            }

            Spacer(minLength: 6)

            StaticSmoothWaveChart(
                downloadValues: entry.usedHistory,
                uploadValues: entry.pressureHistory,
                ceiling: 100.0,
                downloadColor: usedColor,
                uploadColor: pressureColor
            )
            .frame(height: family == .systemMedium ? 60 : 50)

            Spacer(minLength: 4)

            Group {
                if let app = entry.topApp {
                    HStack(alignment: .center, spacing: 6) {
                        if let data = app.iconPNGData, let nsImg = NSImage(data: data) {
                            Image(nsImage: nsImg)
                                .resizable()
                                .interpolation(.high)
                                .frame(width: 28, height: 28)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        } else if let pid = app.pid, pid > 0 {
                            VStack(alignment: .leading, spacing: 0.5) {
                                Text("PID")
                                    .font(.system(size: 7.0, weight: .bold))
                                    .tracking(0.5)
                                    .foregroundStyle(Color.white.opacity(0.45))
                                Text(String(pid))
                                    .font(.system(size: 11.0, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(Color.white.opacity(0.92))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color.white.opacity(0.09))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.6)
                                    )
                            )
                        } else {
                            Image(systemName: "memorychip")
                                .font(.system(size: 15))
                                .foregroundStyle(usedColor)
                                .frame(width: 28, height: 28)
                        }
                        Spacer(minLength: 4)
                        HStack(alignment: .lastTextBaseline, spacing: 2.5) {
                            Text(String(format: app.memoryGB >= 10 ? "%.1f" : "%.2f", app.memoryGB))
                                .font(.system(size: 25, weight: .regular))
                                .monospacedDigit()
                                .foregroundStyle(usedColor)
                                .lineLimit(1)
                                .minimumScaleFactor(0.62)
                            Text("GB")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(usedColor.opacity(0.76))
                        }
                    }
                } else {
                    HStack(alignment: .lastTextBaseline, spacing: 6) {
                        Text("FREE")
                            .font(.system(size: 9.5, weight: .semibold))
                            .tracking(0.5)
                            .foregroundStyle(Color.white.opacity(0.38))
                            .padding(.bottom, 4)
                        Spacer(minLength: 4)
                        HStack(alignment: .lastTextBaseline, spacing: 2.5) {
                            Text(String(format: entry.freeGB >= 10 ? "%.1f" : "%.2f", entry.freeGB))
                                .font(.system(size: 32, weight: .regular))
                                .monospacedDigit()
                                .foregroundStyle(Color.white.opacity(0.92))
                            Text("GB")
                                .font(.system(size: 10.0, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.56))
                        }
                    }
                }
            }
            .frame(height: 42)
        }
        .padding(.horizontal, 2)
        .containerBackground(for: .widget) {
            if entry.followSystemTransparency {
                Color.clear
            } else {
                ZStack {
                    if entry.enableGlassEffect {
                        Rectangle().fill(.ultraThinMaterial)
                    }
                    entry.backgroundColor.swiftUIColor.opacity(entry.backgroundOpacity)
                }
            }
        }
    }

    private func formatGB(_ gb: Double) -> String {
        gb >= 10.0 ? String(format: "%.1f GB", gb) : String(format: "%.2f GB", gb)
    }
}

struct NetPulseMemorySystemWidget: Widget {
    let kind: String = "NetPulseMemorySystemWidget"

    var body: some WidgetConfiguration {
        let zh = isSimplifiedChineseLocale()
        return StaticConfiguration(kind: kind, provider: NetPulseMemoryTimelineProvider()) { entry in
            NetPulseMemorySystemWidgetView(entry: entry)
        }
        .configurationDisplayName(zh ? "NetPulse 内存监控" : "NetPulse Memory Monitor")
        .description(zh
            ? "展示系统内存占用、内存压力双色平滑波形与高占用程序。"
            : "Live memory usage %, pressure %, smooth dual waveforms, and top memory app or PID.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct NetPulseSystemWidgetBundle: WidgetBundle {
    var body: some Widget {
        NetPulseSystemWidget()
        NetPulseMemorySystemWidget()
    }
}
