import SwiftUI
import AppKit
import QuartzCore

/// Crystal-clear active behind-window blur backdrop matching macOS desktop glass widgets.
/// Uses `NSVisualEffectView` with `state = .active` (never degrades to an opaque grey slab
/// on unfocused desktop panels) and tuned `alphaValue` so wallpaper colors stay vibrant.
struct SystemGlassBackdropView: NSViewRepresentable {
    var blurIntensity: CGFloat
    var useLightAppearance: Bool

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .underWindowBackground
        view.blendingMode = .behindWindow
        view.state = .active
        view.appearance = NSAppearance(named: useLightAppearance ? .aqua : .darkAqua)
        view.alphaValue = blurIntensity
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.state = .active
        nsView.alphaValue = blurIntensity
        let targetName: NSAppearance.Name = useLightAppearance ? .aqua : .darkAqua
        if nsView.appearance?.name != targetName {
            nsView.appearance = NSAppearance(named: targetName)
        }
    }
}

/// Draws only the upper edge + upper rounded corners of the card so the center-weighted
/// top specular highlight fades smoothly into the corners without needing an offscreen `.mask(...)` Metal pass.
private struct TopEdgeSpecularShape: Shape {
    let cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        let inset: CGFloat = 0.5
        let r = min(cornerRadius - inset, min(rect.width, rect.height) * 0.5)
        let left = rect.minX + inset
        let right = rect.maxX - inset
        let top = rect.minY + inset

        var p = Path()
        // Start ~38° down the top-left corner arc (swiftUI angles: 180° is left, 270° is top, 0° is right)
        p.addArc(
            center: CGPoint(x: left + r, y: top + r),
            radius: r,
            startAngle: .degrees(215),
            endAngle: .degrees(270),
            clockwise: false
        )
        p.addLine(to: CGPoint(x: right - r, y: top))
        p.addArc(
            center: CGPoint(x: right - r, y: top + r),
            radius: r,
            startAngle: .degrees(270),
            endAngle: .degrees(325),
            clockwise: false
        )
        return p
    }
}

struct WidgetCardPalette {
    let primaryInk: Color
    let secondaryInk: Color
    let mutedInk: Color
    let isLightSurface: Bool
}

/// Shared thick-glass / flat-card shell used identically by both Network and Memory widgets.
struct WidgetGlassCardShell<Content: View>: View {
    @ObservedObject var settings: WidgetSettings
    let cornerRadius: CGFloat
    let content: (WidgetCardPalette) -> Content

    private struct ResolvedSurface {
        let useGlass: Bool
        let blurIntensity: CGFloat
        let overlayColor: Color
        let overlayOpacity: Double
        let isLightSurface: Bool
    }

    private var effectiveAppearance: ResolvedSurface {
        let bg = settings.backgroundColor
        let bgColor = bg.swiftUIColor

        if settings.followSystemTransparency {
            let sys = WidgetSettings.systemWidgetTintOpacity()
            let isDarkMode = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            if sys.reduceTransparency {
                let fallback = isDarkMode
                    ? Color(red: 0.10, green: 0.105, blue: 0.115)
                    : Color(red: 0.94, green: 0.945, blue: 0.96)
                return ResolvedSurface(useGlass: false, blurIntensity: 0, overlayColor: fallback, overlayOpacity: 0.94, isLightSurface: !isDarkMode)
            }
            let baseTint = isDarkMode ? Color(red: 0.02, green: 0.03, blue: 0.07) : Color.white
            let tintAlpha = isDarkMode
                ? (0.24 + sys.glassTintAmount * 0.24)
                : (0.20 + sys.glassTintAmount * 0.20)
            return ResolvedSurface(
                useGlass: true,
                blurIntensity: 0.48,
                overlayColor: baseTint,
                overlayOpacity: tintAlpha,
                isLightSurface: !isDarkMode && tintAlpha > 0.45
            )
        }

        let alpha = settings.backgroundOpacity
        let light = bg.luminance > 0.62 && alpha > 0.45

        if settings.enableGlassEffect {
            let blurAlpha = CGFloat(max(0.0, (1.0 - alpha * 0.85) * 0.54))
            return ResolvedSurface(
                useGlass: true,
                blurIntensity: blurAlpha,
                overlayColor: bgColor,
                overlayOpacity: alpha,
                isLightSurface: light
            )
        } else {
            return ResolvedSurface(
                useGlass: false,
                blurIntensity: 0,
                overlayColor: bgColor,
                overlayOpacity: alpha,
                isLightSurface: light
            )
        }
    }

    var body: some View {
        let cardShape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let style = effectiveAppearance
        let palette = WidgetCardPalette(
            primaryInk: style.isLightSurface ? Color.black.opacity(0.86) : Color.white.opacity(0.92),
            secondaryInk: style.isLightSurface ? Color.black.opacity(0.52) : Color.white.opacity(0.56),
            mutedInk: style.isLightSurface ? Color.black.opacity(0.40) : Color.white.opacity(0.38),
            isLightSurface: style.isLightSurface
        )

        ZStack {
            if style.useGlass && style.blurIntensity > 0.01 {
                SystemGlassBackdropView(
                    blurIntensity: style.blurIntensity,
                    useLightAppearance: style.isLightSurface
                )
                .clipShape(cardShape)
            }

            if style.overlayOpacity > 0.005 {
                cardShape
                    .fill(
                        LinearGradient(
                            colors: [
                                style.overlayColor.opacity(min(1.0, style.overlayOpacity * 1.05)),
                                style.overlayColor.opacity(style.overlayOpacity * 0.88)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            }

            if style.useGlass {
                cardShape
                    .fill(
                        LinearGradient(
                            stops: [
                                .init(color: Color.white.opacity(0.06 * (1.0 - style.overlayOpacity * 0.5)), location: 0.0),
                                .init(color: Color.clear, location: 0.35),
                                .init(color: Color.black.opacity(0.10 * (1.0 - style.overlayOpacity * 0.5)), location: 1.0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .allowsHitTesting(false)

                cardShape
                    .inset(by: 1.2)
                    .strokeBorder(Color.black.opacity(style.isLightSurface ? 0.06 : 0.22), lineWidth: 1.2)
                    .allowsHitTesting(false)
            }

            content(palette)

            if style.useGlass {
                cardShape
                    .strokeBorder(
                        LinearGradient(
                            stops: [
                                .init(color: Color.white.opacity(0.20), location: 0.0),
                                .init(color: Color.white.opacity(0.11), location: 0.22),
                                .init(color: Color.white.opacity(0.07), location: 0.60),
                                .init(color: Color.white.opacity(0.13), location: 1.0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.85
                    )

                TopEdgeSpecularShape(cornerRadius: cornerRadius)
                    .stroke(
                        LinearGradient(
                            stops: [
                                .init(color: Color.clear, location: 0.0),
                                .init(color: Color.white.opacity(0.08), location: 0.14),
                                .init(color: Color.white.opacity(0.30), location: 0.34),
                                .init(color: Color.white.opacity(0.34), location: 0.50),
                                .init(color: Color.white.opacity(0.30), location: 0.66),
                                .init(color: Color.white.opacity(0.08), location: 0.86),
                                .init(color: Color.clear, location: 1.0)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        ),
                        style: StrokeStyle(lineWidth: 1.0, lineCap: .round)
                    )
                    .allowsHitTesting(false)
            } else {
                cardShape
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(style.isLightSurface ? 0.24 : 0.14),
                                Color.white.opacity(0.04),
                                Color.white.opacity(0.08)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.75
                    )
            }
        }
        .frame(width: settings.widgetSize.cgSize.width, height: settings.widgetSize.cgSize.height)
    }
}

struct BandwidthWidgetView: View {
    @ObservedObject var monitor: NetMonitor
    @ObservedObject var settings: WidgetSettings

    private let cornerRadius: CGFloat = 27.88

    private var downloadColor: Color { settings.downloadColor.swiftUIColor }
    private var uploadColor: Color { settings.uploadColor.swiftUIColor }

    var body: some View {
        WidgetGlassCardShell(settings: settings, cornerRadius: cornerRadius) { palette in
            VStack(alignment: .leading, spacing: 0) {
                headerSection(palette: palette)
                    .padding(.top, 13)
                    .padding(.horizontal, 14)

                Spacer(minLength: 6)

                SmoothScrollingBandwidthChart(
                    downloadValues: monitor.downloadHistory,
                    uploadValues: monitor.uploadHistory,
                    prevCeiling: monitor.prevChartCeilingMBps,
                    targetCeiling: monitor.chartCeilingMBps,
                    lastSampleMediaTime: monitor.lastSampleMediaTime,
                    sampleDuration: monitor.lastSampleDuration,
                    visibleSegments: NetMonitor.visibleSegments,
                    rightPad: NetMonitor.rightPad,
                    downloadRGB: settings.downloadColor,
                    uploadRGB: settings.uploadColor,
                    hintColor: palette.mutedInk,
                    showScaleHint: monitor.isHovering
                )
                .frame(height: 50)
                .padding(.horizontal, 14)

                Spacer(minLength: 4)

                bottomMetricSection(palette: palette)
                    .frame(height: 42)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
            }
        }
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.18)) {
                monitor.isHovering = hovering
            }
        }
    }

    // MARK: - Top Header (UP / DOWN + MB/s)

    private func headerSection(palette: WidgetCardPalette) -> some View {
        VStack(spacing: 3) {
            // Row 1: Upload
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                HStack(spacing: 4) {
                    Image(systemName: "arrowtriangle.up.fill")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(uploadColor)
                        .offset(y: -0.5)
                    Text("UP")
                        .font(.system(size: 13.5, weight: .bold, design: .default))
                        .foregroundStyle(palette.primaryInk)
                }

                Spacer(minLength: 4)

                Text(NetMonitor.formatMBps(monitor.uploadMBps))
                    .font(.system(size: 12.5, weight: .semibold, design: .default))
                    .monospacedDigit()
                    .foregroundStyle(uploadColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
            }

            // Row 2: Download
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                HStack(spacing: 4) {
                    Image(systemName: "arrowtriangle.down.fill")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(downloadColor)
                        .offset(y: -0.5)
                    Text("DOWN")
                        .font(.system(size: 12.5, weight: .medium, design: .default))
                        .foregroundStyle(palette.secondaryInk)
                }

                Spacer(minLength: 4)

                Text(NetMonitor.formatMBps(monitor.downloadMBps))
                    .font(.system(size: 12.5, weight: .semibold, design: .default))
                    .monospacedDigit()
                    .foregroundStyle(downloadColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
            }
        }
    }

    // MARK: - Bottom Metric Slot (Fixed 42pt height — never alters widget geometry)

    @ViewBuilder
    private func bottomMetricSection(palette: WidgetCardPalette) -> some View {
        let upApp = settings.enableHeavyAppDisplay ? monitor.activeHeavyUpload : nil
        let downApp = settings.enableHeavyAppDisplay ? monitor.activeHeavyDownload : nil

        Group {
            if let up = upApp, let down = downApp {
                VStack(spacing: 2) {
                    splitHeavyRow(app: up, isUpload: true, accent: uploadColor)
                    Rectangle()
                        .fill(Color.white.opacity(0.08))
                        .frame(height: 0.5)
                    splitHeavyRow(app: down, isUpload: false, accent: downloadColor)
                }
                .transition(.opacity)
            } else if let up = upApp {
                singleHeavyRow(app: up, isUpload: true, accent: uploadColor)
                    .transition(.opacity)
            } else if let down = downApp {
                singleHeavyRow(app: down, isUpload: false, accent: downloadColor)
                    .transition(.opacity)
            } else {
                defaultSessionsRow(palette: palette)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: upApp?.id)
        .animation(.easeInOut(duration: 0.25), value: downApp?.id)
    }

    private func defaultSessionsRow(palette: WidgetCardPalette) -> some View {
        HStack(alignment: .lastTextBaseline, spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                if !settings.selectedInterface.isEmpty {
                    Text(settings.selectedInterface.uppercased())
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(palette.mutedInk.opacity(0.85))
                }
                Text(settings.sessionMode.shortLabel)
                    .font(.system(size: 9.5, weight: .semibold))
                    .tracking(0.5)
                    .foregroundStyle(palette.mutedInk)
            }
            .padding(.bottom, 4)

            Spacer(minLength: 4)

            Text(NetMonitor.formatSessionCount(monitor.displayedSessionCount))
                .font(.system(size: 36, weight: .regular, design: .default))
                .monospacedDigit()
                .foregroundStyle(palette.primaryInk)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
    }

    private func singleHeavyRow(app: HeavyAppUsage, isUpload: Bool, accent: Color) -> some View {
        HStack(alignment: .center, spacing: 6) {
            ZStack(alignment: .bottomTrailing) {
                Image(nsImage: app.icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 30, height: 30)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                Image(systemName: isUpload ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(accent)
                    .padding(2)
                    .background(Color(red: 0.08, green: 0.085, blue: 0.095).opacity(0.92), in: Circle())
                    .offset(x: 3, y: 3)
            }
            .help("\(app.name) · \(NetMonitor.formatMBps(app.speedMBps))")

            Spacer(minLength: 4)

            HStack(alignment: .lastTextBaseline, spacing: 2.5) {
                Text(NetMonitor.formatMBpsValueOnly(app.speedMBps))
                    .font(.system(size: 27, weight: .regular, design: .default))
                    .monospacedDigit()
                    .foregroundStyle(accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.62)

                Text("MB/s")
                    .font(.system(size: 9.5, weight: .semibold, design: .default))
                    .foregroundStyle(accent.opacity(0.76))
                    .lineLimit(1)
            }
        }
    }

    private func splitHeavyRow(app: HeavyAppUsage, isUpload: Bool, accent: Color) -> some View {
        HStack(alignment: .center, spacing: 5) {
            Image(nsImage: app.icon)
                .resizable()
                .interpolation(.high)
                .frame(width: 17, height: 17)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .help("\(app.name) · \(NetMonitor.formatMBps(app.speedMBps))")

            Image(systemName: isUpload ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill")
                .font(.system(size: 6.5, weight: .bold))
                .foregroundStyle(accent.opacity(0.90))

            Spacer(minLength: 4)

            Text(NetMonitor.formatMBps(app.speedMBps))
                .font(.system(size: 12.5, weight: .semibold, design: .default))
                .monospacedDigit()
                .foregroundStyle(accent)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(height: 19)
    }
}

// MARK: - Silky 60fps Pure-Quartz Binomial-Smoothed Monotone Spline Area Chart
// Renders directly via CoreGraphics `CGContext` in an `NSView` (avoiding SwiftUI `Canvas` / `RenderBox`
// Metal 128MB heap & 60Hz AttributeGraph diffing), with automatic idle sleep when curves are flat.

final class QuartzWaveformNSView: NSView {
    override var isFlipped: Bool { true }

    var smoothDown: [Double] = []
    var smoothUp: [Double] = []
    var prevCeiling: Double = 0.2
    var targetCeiling: Double = 0.2
    var lastSampleMediaTime: CFTimeInterval = CACurrentMediaTime()
    var sampleDuration: Double = 0.35
    var visibleSegments: Int = 40
    var rightPad: Int = 4
    var downloadRGB: RGBColor = .defaultDownload {
        didSet { if downloadRGB != oldValue { cachedGradientsRGB = nil } }
    }
    var uploadRGB: RGBColor = .defaultUpload {
        didSet { if uploadRGB != oldValue { cachedGradientsRGB = nil } }
    }

    private var displayTimer: Timer?
    private var isFlatState: Bool = true
    private var cachedGradientsRGB: (RGBColor, RGBColor, CGGradient, CGGradient)?

    // Reusable scratch buffers to avoid 60fps per-frame heap array allocations
    private var upPts: [CGPoint] = []
    private var downPts: [CGPoint] = []
    private var dxBuf: [CGFloat] = []
    private var deltaBuf: [CGFloat] = []
    private var mBuf: [CGFloat] = []

    deinit {
        displayTimer?.invalidate()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateTimerState()
    }

    override func viewDidHide() {
        super.viewDidHide()
        stopTimer()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        updateTimerState()
    }

    func applySamples(
        downloadValues: [Double],
        uploadValues: [Double],
        prevCeiling: Double,
        targetCeiling: Double,
        lastSampleMediaTime: CFTimeInterval,
        sampleDuration: Double,
        visibleSegments: Int,
        rightPad: Int,
        downloadRGB: RGBColor,
        uploadRGB: RGBColor
    ) {
        Self.binomialSmooth(downloadValues, into: &smoothDown)
        Self.binomialSmooth(uploadValues, into: &smoothUp)
        self.prevCeiling = prevCeiling
        self.targetCeiling = targetCeiling
        self.lastSampleMediaTime = lastSampleMediaTime
        self.sampleDuration = sampleDuration
        self.visibleSegments = visibleSegments
        self.rightPad = rightPad
        self.downloadRGB = downloadRGB
        self.uploadRGB = uploadRGB

        let downSpan = (smoothDown.max() ?? 0) - (smoothDown.min() ?? 0)
        let upSpan = (smoothUp.max() ?? 0) - (smoothUp.min() ?? 0)
        let ceilingDelta = abs(targetCeiling - prevCeiling)
        let flatEps = max(targetCeiling * 0.0015, 0.0005)
        // A completely flat horizontal line looks pixel-identical at every horizontal scroll offset,
        // so we can draw once and pause the animation timer until visible variation arrives!
        self.isFlatState = (downSpan < flatEps && upSpan < flatEps && ceilingDelta < flatEps)

        needsDisplay = true
        updateTimerState()
    }

    private func updateTimerState() {
        let shouldAnimate = (window?.isVisible == true) && !isHiddenOrHasHiddenAncestor && !isFlatState
        if shouldAnimate {
            if displayTimer == nil {
                // 30fps smooth horizontal scroll (~0.3px/frame) cuts CoreGraphics CPU usage in half with silky motion
                let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
                    guard let self else { return }
                    if self.window?.isVisible != true || self.isFlatState {
                        self.stopTimer()
                        return
                    }
                    let elapsed = CACurrentMediaTime() - self.lastSampleMediaTime
                    if elapsed <= self.sampleDuration * 1.15 {
                        self.needsDisplay = true
                    }
                }
                RunLoop.main.add(t, forMode: .common)
                displayTimer = t
            }
        } else {
            stopTimer()
        }
    }

    private func stopTimer() {
        displayTimer?.invalidate()
        displayTimer = nil
    }

    private static func binomialSmooth(_ values: [Double], into out: inout [Double]) {
        let n = values.count
        if out.count != n {
            out = values
        } else {
            for idx in 0..<n { out[idx] = values[idx] }
        }
        guard n >= 5 else { return }
        for i in 2..<(n - 2) {
            out[i] = (
                values[i - 2]
                + 4.0 * values[i - 1]
                + 6.0 * values[i]
                + 4.0 * values[i + 1]
                + values[i + 2]
            ) / 16.0
        }
    }

    private func ensureGradients(colorSpace: CGColorSpace) -> (up: CGGradient, down: CGGradient)? {
        if let cached = cachedGradientsRGB, cached.0 == uploadRGB, cached.1 == downloadRGB {
            return (cached.2, cached.3)
        }
        let uR = CGFloat(uploadRGB.red), uG = CGFloat(uploadRGB.green), uB = CGFloat(uploadRGB.blue)
        let dR = CGFloat(downloadRGB.red), dG = CGFloat(downloadRGB.green), dB = CGFloat(downloadRGB.blue)
        let locs: [CGFloat] = [0.0, 0.5, 1.0]

        let upColors = [
            CGColor(srgbRed: uR, green: uG, blue: uB, alpha: 0.28),
            CGColor(srgbRed: uR, green: uG, blue: uB, alpha: 0.15),
            CGColor(srgbRed: uR, green: uG, blue: uB, alpha: 0.04)
        ] as CFArray
        let downColors = [
            CGColor(srgbRed: dR, green: dG, blue: dB, alpha: 0.34),
            CGColor(srgbRed: dR, green: dG, blue: dB, alpha: 0.18),
            CGColor(srgbRed: dR, green: dG, blue: dB, alpha: 0.05)
        ] as CFArray

        guard let upGrad = CGGradient(colorsSpace: colorSpace, colors: upColors, locations: locs),
              let downGrad = CGGradient(colorsSpace: colorSpace, colors: downColors, locations: locs) else {
            return nil
        }
        cachedGradientsRGB = (uploadRGB, downloadRGB, upGrad, downGrad)
        return (upGrad, downGrad)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let size = bounds.size
        guard size.width > 4, size.height > 4 else { return }

        let elapsed = CACurrentMediaTime() - lastSampleMediaTime
        let progress = min(max(elapsed / max(sampleDuration, 0.08), 0.0), 1.0)
        let easedY = 1.0 - pow(1.0 - progress, 2.2)
        let currentCeiling = max(prevCeiling + (targetCeiling - prevCeiling) * easedY, 0.01)

        ctx.saveGState()
        ctx.clip(to: CGRect(origin: .zero, size: size))

        let topInset: CGFloat = 6
        let bottomInset: CGFloat = 1.5
        let baselineY = size.height - bottomInset
        let usableHeight = max(baselineY - topInset, 1)

        // 1. Quiet horizontal dashed reference line
        let refY = topInset + usableHeight * 0.16
        ctx.saveGState()
        ctx.setStrokeColor(CGColor(
            srgbRed: CGFloat(downloadRGB.red),
            green: CGFloat(downloadRGB.green),
            blue: CGFloat(downloadRGB.blue),
            alpha: 0.14
        ))
        ctx.setLineWidth(0.75)
        ctx.setLineDash(phase: 0, lengths: [3.0, 2.8])
        ctx.move(to: CGPoint(x: 0, y: refY))
        ctx.addLine(to: CGPoint(x: size.width, y: refY))
        ctx.strokePath()
        ctx.restoreGState()

        // 2. Build spline points into reusable buffers
        populatePoints(
            values: smoothUp,
            into: &upPts,
            size: size,
            baselineY: baselineY,
            usableHeight: usableHeight,
            ceiling: currentCeiling,
            scrollProgress: progress
        )
        populatePoints(
            values: smoothDown,
            into: &downPts,
            size: size,
            baselineY: baselineY,
            usableHeight: usableHeight,
            ceiling: currentCeiling,
            scrollProgress: progress
        )

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let grads = ensureGradients(colorSpace: colorSpace)
        let upCurve = buildMonotoneSplineCGPath(points: upPts)
        let downCurve = buildMonotoneSplineCGPath(points: downPts)

        // 3. Upload velvety translucent area fill
        if let upCurve, let upGrad = grads?.up, let first = upPts.first, let last = upPts.last {
            if let area = upCurve.mutableCopy() {
                area.addLine(to: CGPoint(x: last.x, y: baselineY))
                area.addLine(to: CGPoint(x: first.x, y: baselineY))
                area.closeSubpath()
                ctx.saveGState()
                ctx.addPath(area)
                ctx.clip()
                ctx.drawLinearGradient(
                    upGrad,
                    start: CGPoint(x: 0, y: topInset),
                    end: CGPoint(x: 0, y: baselineY),
                    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
                )
                ctx.restoreGState()
            }
        }

        // 4. Download velvety translucent area fill
        if let downCurve, let downGrad = grads?.down, let first = downPts.first, let last = downPts.last {
            if let area = downCurve.mutableCopy() {
                area.addLine(to: CGPoint(x: last.x, y: baselineY))
                area.addLine(to: CGPoint(x: first.x, y: baselineY))
                area.closeSubpath()
                ctx.saveGState()
                ctx.addPath(area)
                ctx.clip()
                ctx.drawLinearGradient(
                    downGrad,
                    start: CGPoint(x: 0, y: topInset),
                    end: CGPoint(x: 0, y: baselineY),
                    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
                )
                ctx.restoreGState()
            }
        }

        // 5. Upload softened contour stroke (C1-smooth spline needs no expensive `.round` cubic offset solver)
        if let upCurve {
            ctx.setStrokeColor(CGColor(
                srgbRed: CGFloat(uploadRGB.red),
                green: CGFloat(uploadRGB.green),
                blue: CGFloat(uploadRGB.blue),
                alpha: 0.50
            ))
            ctx.setLineWidth(1.0)
            ctx.setLineCap(.butt)
            ctx.setLineJoin(.bevel)
            ctx.addPath(upCurve)
            ctx.strokePath()
        }

        // 6. Download softened contour stroke
        if let downCurve {
            ctx.setStrokeColor(CGColor(
                srgbRed: CGFloat(downloadRGB.red),
                green: CGFloat(downloadRGB.green),
                blue: CGFloat(downloadRGB.blue),
                alpha: 0.56
            ))
            ctx.setLineWidth(1.05)
            ctx.setLineCap(.butt)
            ctx.setLineJoin(.bevel)
            ctx.addPath(downCurve)
            ctx.strokePath()
        }

        ctx.restoreGState()
    }

    private func populatePoints(
        values: [Double],
        into out: inout [CGPoint],
        size: CGSize,
        baselineY: CGFloat,
        usableHeight: CGFloat,
        ceiling: Double,
        scrollProgress: Double
    ) {
        let count = values.count
        guard count > rightPad + 2, visibleSegments >= 2 else {
            out.removeAll(keepingCapacity: true)
            return
        }
        if out.count != count {
            out = [CGPoint](repeating: .zero, count: count)
        }
        let stepX = size.width / CGFloat(visibleSegments)
        let scrollOffset = CGFloat(scrollProgress) * stepX
        let rightAnchorIndex = count - rightPad

        for index in 0..<count {
            let offsetFromRight = CGFloat(index - rightAnchorIndex)
            let x = size.width + offsetFromRight * stepX - scrollOffset
            let normalized = min(max(values[index] / ceiling, 0.0), 1.0)
            let y = baselineY - usableHeight * CGFloat(normalized)
            out[index] = CGPoint(x: x, y: y)
        }
    }

    private func buildMonotoneSplineCGPath(points pts: [CGPoint]) -> CGPath? {
        let n = pts.count
        guard n >= 2 else { return nil }
        let path = CGMutablePath()

        if n == 2 {
            path.move(to: pts[0])
            path.addLine(to: pts[1])
            return path
        }

        if dxBuf.count != n - 1 {
            dxBuf = [CGFloat](repeating: 0, count: n - 1)
            deltaBuf = [CGFloat](repeating: 0, count: n - 1)
        }
        if mBuf.count != n {
            mBuf = [CGFloat](repeating: 0, count: n)
        }

        for i in 0..<(n - 1) {
            dxBuf[i] = max(pts[i + 1].x - pts[i].x, 0.0001)
            deltaBuf[i] = (pts[i + 1].y - pts[i].y) / dxBuf[i]
        }

        mBuf[0] = deltaBuf[0]
        mBuf[n - 1] = deltaBuf[n - 2]
        for i in 1..<(n - 1) {
            if deltaBuf[i - 1] * deltaBuf[i] <= 0 {
                mBuf[i] = 0
            } else {
                mBuf[i] = (deltaBuf[i - 1] + deltaBuf[i]) * 0.5
            }
        }

        for i in 0..<(n - 1) {
            let d = deltaBuf[i]
            if abs(d) < 1e-6 {
                mBuf[i] = 0
                mBuf[i + 1] = 0
            } else {
                let alpha = mBuf[i] / d
                let beta = mBuf[i + 1] / d
                let hyp = hypot(alpha, beta)
                if hyp > 3.0 {
                    let scale = 3.0 / hyp
                    mBuf[i] = scale * alpha * d
                    mBuf[i + 1] = scale * beta * d
                }
            }
        }

        path.move(to: pts[0])
        for i in 0..<(n - 1) {
            let h = dxBuf[i]
            let c1 = CGPoint(x: pts[i].x + h / 3.0, y: pts[i].y + mBuf[i] * h / 3.0)
            let c2 = CGPoint(x: pts[i + 1].x - h / 3.0, y: pts[i + 1].y - mBuf[i + 1] * h / 3.0)
            path.addCurve(to: pts[i + 1], control1: c1, control2: c2)
        }
        return path
    }
}

private struct QuartzWaveformRepresentable: NSViewRepresentable {
    let downloadValues: [Double]
    let uploadValues: [Double]
    let prevCeiling: Double
    let targetCeiling: Double
    let lastSampleMediaTime: CFTimeInterval
    let sampleDuration: Double
    let visibleSegments: Int
    let rightPad: Int
    let downloadRGB: RGBColor
    let uploadRGB: RGBColor

    func makeNSView(context: Context) -> QuartzWaveformNSView {
        let view = QuartzWaveformNSView()
        view.applySamples(
            downloadValues: downloadValues,
            uploadValues: uploadValues,
            prevCeiling: prevCeiling,
            targetCeiling: targetCeiling,
            lastSampleMediaTime: lastSampleMediaTime,
            sampleDuration: sampleDuration,
            visibleSegments: visibleSegments,
            rightPad: rightPad,
            downloadRGB: downloadRGB,
            uploadRGB: uploadRGB
        )
        return view
    }

    func updateNSView(_ nsView: QuartzWaveformNSView, context: Context) {
        nsView.applySamples(
            downloadValues: downloadValues,
            uploadValues: uploadValues,
            prevCeiling: prevCeiling,
            targetCeiling: targetCeiling,
            lastSampleMediaTime: lastSampleMediaTime,
            sampleDuration: sampleDuration,
            visibleSegments: visibleSegments,
            rightPad: rightPad,
            downloadRGB: downloadRGB,
            uploadRGB: uploadRGB
        )
    }
}

struct SmoothScrollingBandwidthChart: View {
    let downloadValues: [Double]
    let uploadValues: [Double]
    let prevCeiling: Double
    let targetCeiling: Double
    let lastSampleMediaTime: CFTimeInterval
    let sampleDuration: Double
    let visibleSegments: Int
    let rightPad: Int
    let downloadRGB: RGBColor
    let uploadRGB: RGBColor
    let hintColor: Color
    let showScaleHint: Bool
    var customHintText: String? = nil

    var body: some View {
        ZStack(alignment: .topTrailing) {
            QuartzWaveformRepresentable(
                downloadValues: downloadValues,
                uploadValues: uploadValues,
                prevCeiling: prevCeiling,
                targetCeiling: targetCeiling,
                lastSampleMediaTime: lastSampleMediaTime,
                sampleDuration: sampleDuration,
                visibleSegments: visibleSegments,
                rightPad: rightPad,
                downloadRGB: downloadRGB,
                uploadRGB: uploadRGB
            )

            if showScaleHint {
                Text(customHintText ?? "MAX \(NetMonitor.formatMBps(targetCeiling))")
                    .font(.system(size: 8.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(hintColor)
                    .padding(.top, 1)
                    .allowsHitTesting(false)
            }
        }
    }
}
