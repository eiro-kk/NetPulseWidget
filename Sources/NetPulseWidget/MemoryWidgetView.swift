import SwiftUI
import AppKit

struct MemoryWidgetView: View {
    @ObservedObject var memoryMonitor: MemoryMonitor
    @ObservedObject var settings: WidgetSettings

    private let cornerRadius: CGFloat = 27.88

    private var usedColor: Color { settings.memoryUsedColor.swiftUIColor }
    private var pressureColor: Color { settings.memoryPressureColor.swiftUIColor }

    var body: some View {
        WidgetGlassCardShell(settings: settings, cornerRadius: cornerRadius) { palette in
            VStack(alignment: .leading, spacing: 0) {
                headerSection(palette: palette)
                    .padding(.top, 13)
                    .padding(.horizontal, 14)

                Spacer(minLength: 6)

                SmoothScrollingBandwidthChart(
                    downloadValues: memoryMonitor.usedHistory,
                    uploadValues: memoryMonitor.pressureHistory,
                    prevCeiling: 100.0,
                    targetCeiling: 100.0,
                    lastSampleMediaTime: memoryMonitor.lastSampleMediaTime,
                    sampleDuration: memoryMonitor.lastSampleDuration,
                    visibleSegments: MemoryMonitor.visibleSegments,
                    rightPad: MemoryMonitor.rightPad,
                    downloadRGB: settings.memoryUsedColor,
                    uploadRGB: settings.memoryPressureColor,
                    hintColor: palette.mutedInk,
                    showScaleHint: memoryMonitor.isHovering,
                    customHintText: String(format: "%.1f / %.0f GB", memoryMonitor.usedGB, memoryMonitor.totalGB)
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
                memoryMonitor.isHovering = hovering
            }
        }
    }

    // MARK: - Top Header (PRESS orange on top, MEM green below — mirrors UP/DOWN card)

    private func headerSection(palette: WidgetCardPalette) -> some View {
        VStack(spacing: 3) {
            // Row 1: Memory Pressure (Orange default)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                HStack(spacing: 4) {
                    Image(systemName: "arrowtriangle.up.fill")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(pressureColor)
                        .offset(y: -0.5)
                    Text("PRESS")
                        .font(.system(size: 13.5, weight: .bold, design: .default))
                        .foregroundStyle(palette.primaryInk)
                }

                Spacer(minLength: 4)

                Text(MemoryMonitor.formatPercent(memoryMonitor.pressurePercent))
                    .font(.system(size: 12.5, weight: .semibold, design: .default))
                    .monospacedDigit()
                    .foregroundStyle(pressureColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
            }

            // Row 2: Memory Used (Green default)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                HStack(spacing: 4) {
                    Image(systemName: "arrowtriangle.down.fill")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(usedColor)
                        .offset(y: -0.5)
                    Text("MEM")
                        .font(.system(size: 12.5, weight: .medium, design: .default))
                        .foregroundStyle(palette.secondaryInk)
                }

                Spacer(minLength: 4)

                Text(MemoryMonitor.formatPercent(memoryMonitor.usedPercent))
                    .font(.system(size: 12.5, weight: .semibold, design: .default))
                    .monospacedDigit()
                    .foregroundStyle(usedColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
            }
        }
    }

    // MARK: - Bottom Fixed 42pt Metric Slot (Top Memory App Icon + Footprint, or FREE RAM)

    @ViewBuilder
    private func bottomMetricSection(palette: WidgetCardPalette) -> some View {
        let topApp = memoryMonitor.activeDisplayedTopApp

        Group {
            if let app = topApp {
                let parts = MemoryMonitor.formatValueAndUnit(app.memoryGB)
                HStack(alignment: .center, spacing: 6) {
                    if let icon = app.icon {
                        ZStack(alignment: .bottomTrailing) {
                            Image(nsImage: icon)
                                .resizable()
                                .interpolation(.high)
                                .frame(width: 30, height: 30)
                                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                            Image(systemName: "memorychip.fill")
                                .font(.system(size: 7.0, weight: .bold))
                                .foregroundStyle(usedColor)
                                .padding(2)
                                .background(Color(red: 0.08, green: 0.085, blue: 0.095).opacity(0.92), in: Circle())
                                .offset(x: 3, y: 3)
                        }
                        .help("\(app.name) (PID \(app.pid)) · \(MemoryMonitor.formatGB(app.memoryGB))")
                    } else {
                        VStack(alignment: .leading, spacing: 0.5) {
                            Text("PID")
                                .font(.system(size: 7.5, weight: .bold))
                                .tracking(0.6)
                                .foregroundStyle(palette.mutedInk)
                            Text(String(app.pid))
                                .font(.system(size: 11.5, weight: .semibold, design: .default))
                                .monospacedDigit()
                                .foregroundStyle(palette.primaryInk)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 3.5)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(palette.isLightSurface ? Color.black.opacity(0.06) : Color.white.opacity(0.09))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(
                                            palette.isLightSurface ? Color.black.opacity(0.08) : Color.white.opacity(0.14),
                                            lineWidth: 0.6
                                        )
                                )
                        )
                        .help("\(app.name) (PID \(app.pid)) · \(MemoryMonitor.formatGB(app.memoryGB))")
                    }

                    Spacer(minLength: 4)

                    HStack(alignment: .lastTextBaseline, spacing: 2.5) {
                        Text(parts.value)
                            .font(.system(size: 27, weight: .regular, design: .default))
                            .monospacedDigit()
                            .foregroundStyle(usedColor)
                            .lineLimit(1)
                            .minimumScaleFactor(0.62)

                        Text(parts.unit)
                            .font(.system(size: 10.0, weight: .semibold, design: .default))
                            .foregroundStyle(usedColor.opacity(0.76))
                            .lineLimit(1)
                    }
                }
                .transition(.opacity)
            } else {
                let freeParts = MemoryMonitor.formatValueAndUnit(memoryMonitor.freeGB)
                HStack(alignment: .lastTextBaseline, spacing: 6) {
                    Text("FREE")
                        .font(.system(size: 9.5, weight: .semibold))
                        .tracking(0.5)
                        .foregroundStyle(palette.mutedInk)
                        .padding(.bottom, 4)

                    Spacer(minLength: 4)

                    HStack(alignment: .lastTextBaseline, spacing: 2.5) {
                        Text(freeParts.value)
                            .font(.system(size: 32, weight: .regular, design: .default))
                            .monospacedDigit()
                            .foregroundStyle(palette.primaryInk)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)

                        Text(freeParts.unit)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(palette.secondaryInk)
                    }
                }
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: topApp?.id)
    }
}

/// Switches between Network and Memory views inside the primary window when in Single Card mode.
struct SwitchableWidgetRootView: View {
    @ObservedObject var netMonitor: NetMonitor
    @ObservedObject var memoryMonitor: MemoryMonitor
    @ObservedObject var settings: WidgetSettings

    var body: some View {
        Group {
            if settings.displayMode == .singleCard && settings.activeSingleCard == .memory {
                MemoryWidgetView(memoryMonitor: memoryMonitor, settings: settings)
                    .transition(.opacity)
            } else {
                BandwidthWidgetView(monitor: netMonitor, settings: settings)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.22), value: settings.activeSingleCard)
        .animation(.easeInOut(duration: 0.22), value: settings.displayMode)
    }
}
