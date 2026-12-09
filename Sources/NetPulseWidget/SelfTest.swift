import AppKit
import Foundation
import Combine
import CNetMetrics

enum SelfTestRunner {
    private static var passed = 0
    private static var failed = 0

    private static func check(_ condition: Bool, _ name: String, detail: String = "") {
        if condition {
            passed += 1
            print("  [PASS] \(name)\(detail.isEmpty ? "" : " (\(detail))")")
        } else {
            failed += 1
            fputs("  [FAIL] \(name)\(detail.isEmpty ? "" : " — \(detail)")\n", stderr)
        }
    }

    @MainActor
    static func runAll() -> Int32 {
        print("Running NetPulseWidget self-test suite...")

        // 1. 64-bit physical interface counters monotonicity
        var c1 = NetByteCounters()
        var c2 = NetByteCounters()
        let ok1 = net_read_byte_counters(nil, &c1)
        Thread.sleep(forTimeInterval: 0.25)
        let ok2 = net_read_byte_counters(nil, &c2)
        check(ok1 && ok2, "64-bit NET_RT_IFLIST2 byte counters readable", detail: "in=\(c2.bytes_in), out=\(c2.bytes_out)")
        check(c2.bytes_in >= c1.bytes_in && c2.bytes_out >= c1.bytes_out, "64-bit counters monotonic")
        check(c2.bytes_in + c2.bytes_out > 0, "Non-zero cumulative physical traffic")

        // 2. Specific interface & unknown interface filtering
        var en0 = NetByteCounters()
        var missing = NetByteCounters()
        let okEn0 = net_read_byte_counters("en0", &en0)
        let okMissing = net_read_byte_counters("nonexistent_iface_999", &missing)
        check(okEn0 && okMissing && missing.bytes_in == 0 && missing.bytes_out == 0, "Interface filter isolation")

        // 3. Interface discovery
        var ifBuf = [CChar](repeating: 0, count: 512)
        let ifCount = net_list_up_interfaces(&ifBuf, ifBuf.count)
        let ifaces = String(cString: ifBuf).split(separator: ",").map(String.init)
        check(ifCount > 0 && ifaces.count == Int(ifCount) && !ifaces.contains("lo0"),
              "Active interface discovery (loopback excluded)",
              detail: ifaces.joined(separator: ","))

        // 4. Live session stats (sysctl + libproc)
        var stats = NetSessionStats()
        let okStats = net_read_session_stats(&stats)
        check(okStats && stats.has_tcp_breakdown,
              "TCP/UDP session stats readable without root",
              detail: "est=\(stats.tcp_established), act=\(stats.tcp_active), tot=\(stats.tcp_total), udp=\(stats.udp_total)")
        check(stats.tcp_established <= stats.tcp_active && stats.tcp_active <= stats.tcp_total,
              "TCP state count invariants (established <= active <= total)")

        // 5. Formatting edge cases
        check(NetMonitor.formatMBps(0.0) == "0.00 MB/s", "Format 0.00 MB/s")
        check(NetMonitor.formatMBps(12.345) == "12.35 MB/s", "Format 12.35 MB/s")
        check(NetMonitor.formatMBps(124.56) == "124.6 MB/s", "Format >=100 MB/s compact")
        check(NetMonitor.formatSessionCount(1234) == "1,234", "Format session count thousands separator")

        // 6. 5-tap binomial filter shift invariance
        func binomialSmooth(_ v: [Double]) -> [Double] {
            var out = v
            for i in 2..<(v.count - 2) {
                out[i] = (v[i - 2] + 4 * v[i - 1] + 6 * v[i] + 4 * v[i + 1] + v[i + 2]) / 16.0
            }
            return out
        }
        let seq1: [Double] = [0, 0, 0, 0, 10, 10, 10, 12, 8, 9, 10, 10, 10, 10]
        var seq2 = Array(seq1.dropFirst())
        seq2.append(15)
        let s1 = binomialSmooth(seq1)
        let s2 = binomialSmooth(seq2)
        var maxErr = 0.0
        for k in 3...(seq1.count - 4) {
            maxErr = max(maxErr, abs(s1[k] - s2[k - 1]))
        }
        check(maxErr < 1e-12, "5-tap binomial filter exact shift invariance", detail: "maxErr=\(maxErr)")

        // 7. BandwidthSnapshot save & load round-trip (with custom colors & heavy apps)
        let customUp = RGBColor(red: 0.95, green: 0.40, blue: 0.80)
        let customDown = RGBColor(red: 0.10, green: 0.75, blue: 0.95)
        let snap = BandwidthSnapshot(
            downloadMBps: 9.72,
            uploadMBps: 1.64,
            downloadHistory: [0.0, 2.5, 9.72],
            uploadHistory: [0.0, 0.5, 1.64],
            ceilingMBps: 12.5,
            sessionCount: Int(stats.tcp_established),
            sessionLabel: "SESSIONS",
            interfaceName: "",
            updatedAt: Date(),
            heavyUpload: HeavyAppSnapshot(name: "Uploader", speedMBps: 2.4, iconPNGData: nil),
            heavyDownload: HeavyAppSnapshot(name: "Downloader", speedMBps: 14.8, iconPNGData: nil),
            uploadColor: customUp,
            downloadColor: customDown,
            enableGlassEffect: true,
            backgroundColor: RGBColor(red: 0.12, green: 0.16, blue: 0.24),
            backgroundOpacity: 0.55
        )
        snap.saveToSharedLocation()
        let loaded = BandwidthSnapshot.loadFromSharedLocation(maxAgeSeconds: 60)
        check(
            loaded != nil &&
            abs((loaded?.downloadMBps ?? -1) - 9.72) < 1e-6 &&
            abs((loaded?.uploadMBps ?? -1) - 1.64) < 1e-6 &&
            loaded?.sessionCount == Int(stats.tcp_established) &&
            loaded?.uploadColor == customUp &&
            loaded?.downloadColor == customDown &&
            loaded?.enableGlassEffect == true &&
            abs((loaded?.backgroundOpacity ?? -1) - 0.55) < 1e-6 &&
            loaded?.heavyUpload?.name == "Uploader" &&
            loaded?.heavyDownload?.name == "Downloader",
            "Shared BandwidthSnapshot JSON round-trip (colors + glass + heavy apps)"
        )

        // 8. HeavyDirectionTracker sustained threshold & hysteresis state machine
        var tracker = HeavyDirectionTracker()
        let chrome = HeavyDirectionTracker.Candidate(id: "/Applications/Google Chrome.app", name: "Google Chrome", speedMBps: 2.5)
        let low = HeavyDirectionTracker.Candidate(id: "/Applications/Google Chrome.app", name: "Google Chrome", speedMBps: 0.3)

        // Below threshold -> nil
        check(tracker.update(top: low, dt: 1.0, thresholdMBps: 1.0, requiredDuration: 5.0) == nil,
              "HeavyTracker ignores traffic below threshold")
        // 4 seconds above threshold (< 5s) -> still nil
        var activeBefore5s = false
        for _ in 0..<4 {
            if tracker.update(top: chrome, dt: 1.0, thresholdMBps: 1.0, requiredDuration: 5.0) != nil {
                activeBefore5s = true
            }
        }
        check(!activeBefore5s, "HeavyTracker waits until sustained >= 5s")
        // 5th second -> triggers!
        let triggered = tracker.update(top: chrome, dt: 1.0, thresholdMBps: 1.0, requiredDuration: 5.0)
        check(triggered == chrome, "HeavyTracker activates at 5s sustained heavy traffic")
        // Brief 1s dip -> hysteresis keeps active AND updates live speed (never freezes stale 2.5)
        let duringDip = tracker.update(top: nil, dt: 1.0, thresholdMBps: 1.0, requiredDuration: 5.0, currentSpeedForID: { _ in 0.2 })
        check(duringDip != nil && abs((duringDip?.speedMBps ?? -1) - 0.2) < 1e-6,
              "HeavyTracker hysteresis holds during 1s dip with live speed")
        // Sustained drop >= 2s -> clears back to sessions
        let afterDrop = tracker.update(top: low, dt: 1.2, thresholdMBps: 1.0, requiredDuration: 5.0)
        check(afterDrop == nil, "HeavyTracker reverts to sessions after sustained drop")

        // 9. PID exec path & parent lookup
        let myPid = ProcessInfo.processInfo.processIdentifier
        var pathBuf = [CChar](repeating: 0, count: 4096)
        let pathOK = net_pid_exec_path(myPid, &pathBuf, pathBuf.count)
        let ppid = net_pid_parent(myPid)
        check(pathOK && ppid > 0, "C libproc PID exec path & parent lookup", detail: "ppid=\(ppid)")

        // 10. Magnetic snap alignment engine (exact macOS 164x164 card & 16pt gutter)
        let peer1 = CGRect(x: 16, y: 800, width: 164, height: 164)
        let widgetSize = CGSize(width: 164, height: 164)
        let screenVis = CGRect(x: 0, y: 0, width: 1728, height: 1080)

        // Dragging right below peer1 (within 6pt of exact 16pt gutter & left-edge align)
        let snapBelow = WidgetSnapEngine.snap(
            proposedOrigin: CGPoint(x: 21, y: 616), // ideal: x=16, y=800-16-164=620
            widgetSize: widgetSize,
            peerRects: [peer1],
            screenVisibleFrame: screenVis
        )
        check(snapBelow.origin == CGPoint(x: 16, y: 620),
              "WidgetSnapEngine aligns column + 16pt vertical gutter below system widget",
              detail: "origin=\(snapBelow.origin)")

        // Dragging to the right of peer1 (within 8pt of exact 16pt horizontal gutter & top align)
        let snapRight = WidgetSnapEngine.snap(
            proposedOrigin: CGPoint(x: 202, y: 805), // ideal: x=16+164+16=196, y=800
            widgetSize: widgetSize,
            peerRects: [peer1],
            screenVisibleFrame: screenVis
        )
        check(snapRight.origin == CGPoint(x: 196, y: 800),
              "WidgetSnapEngine aligns row + 16pt horizontal gutter beside system widget",
              detail: "origin=\(snapRight.origin)")

        // Far away from all guides -> free placement (no snap)
        let freeMove = WidgetSnapEngine.snap(
            proposedOrigin: CGPoint(x: 500, y: 400),
            widgetSize: widgetSize,
            peerRects: [peer1],
            screenVisibleFrame: screenVis
        )
        check(freeMove.origin == CGPoint(x: 500, y: 400) && freeMove.snappedX == nil && freeMove.snappedY == nil,
              "WidgetSnapEngine leaves position untouched outside snap threshold")

        // 11. Authoritative share projection (normal single-app, split-app, and VPN double-count cases)
        let singleShare = computeAuthoritativeShare(appSpeedMBps: 9.8, nettopSumMBps: 10.0, authoritativeTotalMBps: 10.2)
        check(singleShare >= 0.95, "Single dominant app snaps cleanly to 100% authoritative total", detail: "share=\(singleShare)")
        let splitShare = computeAuthoritativeShare(appSpeedMBps: 7.0, nettopSumMBps: 10.0, authoritativeTotalMBps: 10.0)
        check(abs(splitShare - 0.7) < 1e-6, "Multi-app traffic scales proportionally to authoritative total", detail: "share=\(splitShare)")
        let vpnShare = computeAuthoritativeShare(appSpeedMBps: 9.8, nettopSumMBps: 19.6, authoritativeTotalMBps: 10.0)
        check(vpnShare >= 0.95, "VPN/utun double-counted nettop sum projects accurately against physical NIC total", detail: "share=\(vpnShare)")

        // 12. Memory stats & per-process footprint via Mach + libproc
        var memStats = NetMemoryStats()
        let okMem = net_read_memory_stats(&memStats)
        check(
            okMem && memStats.total_bytes > 0 && memStats.used_bytes <= memStats.total_bytes &&
            memStats.used_percent > 0 && memStats.used_percent <= 100.0 &&
            memStats.pressure_percent >= 0.0 && memStats.pressure_percent <= 100.0,
            "Mach VM memory usage & pressure stats readable",
            detail: String(format: "used=%.2f/%.0f GB (%.1f%%), pressure=%.1f%%",
                           Double(memStats.used_bytes) / 1_073_741_824.0,
                           Double(memStats.total_bytes) / 1_073_741_824.0,
                           memStats.used_percent,
                           memStats.pressure_percent)
        )

        var procMem = [NetProcessMemory](repeating: NetProcessMemory(), count: 1024)
        let procMemCount = net_list_process_memory(&procMem, 1024)
        let maxFootprint = (0..<Int(procMemCount)).map { procMem[$0].footprint_bytes }.max() ?? 0
        check(procMemCount > 10 && maxFootprint > 0,
              "Per-process physical memory footprint (ri_phys_footprint) readable",
              detail: String(format: "procs=%d, max=%.2f GB", procMemCount, Double(maxFootprint) / 1_073_741_824.0))

        // 13. MemorySnapshot round-trip & formatting
        let memSnap = MemorySnapshot(
            totalGB: 24.0,
            usedGB: 14.5,
            freeGB: 9.5,
            usedPercent: 60.4,
            pressurePercent: 25.0,
            usedHistory: [58.0, 59.0, 60.4],
            pressureHistory: [24.0, 24.5, 25.0],
            topApp: HeavyMemoryAppSnapshot(name: "Chrome", memoryGB: 3.45, iconPNGData: nil),
            memoryUsedColor: .defaultDownload,
            memoryPressureColor: .defaultUpload,
            enableGlassEffect: true,
            followSystemTransparency: false,
            backgroundColor: .defaultBackground,
            backgroundOpacity: 0.25,
            updatedAt: Date()
        )
        memSnap.saveToSharedLocation()
        let loadedMem = MemorySnapshot.loadFromSharedLocation(maxAgeSeconds: 60)
        check(
            loadedMem != nil &&
            abs((loadedMem?.usedGB ?? -1) - 14.5) < 1e-6 &&
            loadedMem?.topApp?.name == "Chrome" &&
            MemoryMonitor.formatGB(0.5) == "512 MB" &&
            MemoryMonitor.formatGB(2.345) == "2.35 GB",
            "MemorySnapshot JSON round-trip & GB/MB formatting"
        )

        // 14. First-click displayMode @Published -> DispatchQueue.main post-willSet observation
        let testSettings = WidgetSettings()
        let originalMode = testSettings.displayMode
        let targetMode: WidgetDisplayMode = (originalMode == .singleCard) ? .dualIndependent : .singleCard
        var observedAfterFirstClick: WidgetDisplayMode?
        let sub = testSettings.$showDesktopWidget
            .combineLatest(testSettings.$displayMode)
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { _, _ in
                observedAfterFirstClick = testSettings.displayMode
            }
        testSettings.displayMode = targetMode
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        check(
            observedAfterFirstClick == targetMode,
            "Single/dual displayMode switch takes effect on first click",
            detail: "observed=\(observedAfterFirstClick?.rawValue ?? "nil")"
        )
        _ = sub
        testSettings.displayMode = originalMode

        // 15. Menu bar visibility toggle & anti-lockout safeguard
        let origShowBar = testSettings.showStatusBar
        let origShowDesktop = testSettings.showDesktopWidget
        testSettings.setDesktopWidgetVisible(false)
        testSettings.setStatusBarVisible(false)
        let guardRestoredDesktop = (!testSettings.showStatusBar && testSettings.showDesktopWidget)
        testSettings.setStatusBarVisible(true)
        let reenabledBar = testSettings.showStatusBar
        check(
            guardRestoredDesktop && reenabledBar,
            "Menu bar showStatusBar toggle & anti-lockout visibility safeguard"
        )
        testSettings.showStatusBar = origShowBar
        testSettings.showDesktopWidget = origShowDesktop

        // 16. Compact 64x64 icon downsampling (prevents multi-MB 1024x1024 .icns retention)
        let fullIcon = NSWorkspace.shared.icon(forFile: "/Applications")
        let (compactIcon, compactPNG) = MemoryMonitor.rasterizeCompactIcon(source: fullIcon, pixelSize: 64, pointSize: 32)
        let rep = compactIcon.representations.first
        check(
            compactIcon.representations.count == 1 &&
            rep?.pixelsWide == 64 &&
            rep?.pixelsHigh == 64 &&
            (compactPNG?.count ?? 0) > 50,
            "Compact 64x64 icon downsampling & single-representation cache",
            detail: "reps=\(compactIcon.representations.count), pngBytes=\(compactPNG?.count ?? 0)"
        )

        // 17. Memory card real-icon vs PID fallback detection
        let finderHasIcon = MemoryMonitor.hasRealAppIcon(atBundlePath: "/System/Library/CoreServices/Finder.app")
        let cliHasIcon = MemoryMonitor.hasRealAppIcon(atBundlePath: "/usr/bin/nettop")
        let xpcHasIcon = MemoryMonitor.hasRealAppIcon(atBundlePath: "/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.WebContent.xpc/Contents/MacOS/com.apple.WebKit.WebContent")
        check(
            finderHasIcon && !cliHasIcon && !xpcHasIcon,
            "Memory card real app icon vs iconless PID fallback detection",
            detail: "finder=\(finderHasIcon), cli=\(cliHasIcon), xpc=\(xpcHasIcon)"
        )

        // 18. Language auto-detection (Simplified Chinese -> zhHans; English & all other languages -> en) + manual switch
        let zhCN = ResolvedLanguage.detectSystem(preferredLanguages: ["zh-Hans-CN", "en-US"])
        let zhBare = ResolvedLanguage.detectSystem(preferredLanguages: ["zh-Hans"])
        let enUS = ResolvedLanguage.detectSystem(preferredLanguages: ["en-US"])
        let jaJP = ResolvedLanguage.detectSystem(preferredLanguages: ["ja-JP"])
        let zhHant = ResolvedLanguage.detectSystem(preferredLanguages: ["zh-Hant-TW"])
        let frFR = ResolvedLanguage.detectSystem(preferredLanguages: ["fr-FR"])
        check(
            zhCN == .zhHans &&
            zhBare == .zhHans &&
            enUS == .en &&
            jaJP == .en &&
            zhHant == .en &&
            frFR == .en &&
            AppLanguage.zhHans.resolved(preferredLanguages: ["en-US"]) == .zhHans &&
            AppLanguage.en.resolved(preferredLanguages: ["zh-Hans-CN"]) == .en,
            "Language auto-detection (zh-Hans -> zhHans; en & other -> en) and manual override"
        )

        print("Self-test summary: \(passed) passed, \(failed) failed")
        return failed == 0 ? 0 : 1
    }
}
