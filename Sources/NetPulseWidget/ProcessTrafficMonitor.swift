import AppKit
import Darwin
import Foundation
import CNetMetrics

struct HeavyAppUsage {
    let id: String
    let name: String
    let speedMBps: Double
    /// Share of the authoritative interface bandwidth in `[0, 1]`.
    let shareOfTotal: Double
    let icon: NSImage
    let iconPNGData: Data?

    func withAuthoritativeSpeed(_ totalMBps: Double) -> HeavyAppUsage {
        // When a single app accounts for >= 95% of traffic, snap share to 1.0
        // so the bottom value matches the authoritative top header cleanly.
        let effectiveShare = shareOfTotal >= 0.95 ? 1.0 : shareOfTotal
        let syncedSpeed = max(0.0, totalMBps * effectiveShare)
        return HeavyAppUsage(
            id: id,
            name: name,
            speedMBps: syncedSpeed,
            shareOfTotal: shareOfTotal,
            icon: icon,
            iconPNGData: iconPNGData
        )
    }

    func toSnapshot() -> HeavyAppSnapshot {
        HeavyAppSnapshot(name: name, speedMBps: speedMBps, iconPNGData: iconPNGData)
    }
}

/// Computes an app's share in `[0, 1]` relative to total bandwidth, handling both normal
/// single-interface routing and VPN/TUN double-counted sums safely.
func computeAuthoritativeShare(appSpeedMBps: Double, nettopSumMBps: Double, authoritativeTotalMBps: Double) -> Double {
    guard appSpeedMBps > 0 else { return 0.0 }
    // If nettop sum significantly exceeds physical NIC total (e.g. VPN/utun + en* double counting),
    // compute share directly against the authoritative physical NIC total.
    if authoritativeTotalMBps > 0.05 && nettopSumMBps > authoritativeTotalMBps * 1.25 {
        return min(1.0, appSpeedMBps / authoritativeTotalMBps)
    }
    guard nettopSumMBps > 0.0001 else { return 1.0 }
    return min(1.0, appSpeedMBps / nettopSumMBps)
}

/// Pure, unit-testable state machine for sustained heavy bandwidth detection.
struct HeavyDirectionTracker {
    struct Candidate: Equatable {
        let id: String
        let name: String
        let speedMBps: Double
    }

    private(set) var activeCandidate: Candidate?
    private var pendingID: String?
    private var sustainedSeconds: Double = 0
    private var belowThresholdSeconds: Double = 0

    static let dropGraceSeconds: Double = 2.0

    mutating func reset() {
        activeCandidate = nil
        pendingID = nil
        sustainedSeconds = 0
        belowThresholdSeconds = 0
    }

    /// Updates state with the top consumer for a frame spanning `dt` seconds.
    /// `currentSpeedForID` supplies the exact live speed of the currently active app even when it drops below threshold.
    mutating func update(
        top: Candidate?,
        dt: Double,
        thresholdMBps: Double,
        requiredDuration: Double,
        currentSpeedForID: ((String) -> Double)? = nil
    ) -> Candidate? {
        let step = max(dt, 0.1)

        if let top, top.speedMBps >= thresholdMBps {
            belowThresholdSeconds = 0

            if activeCandidate != nil {
                activeCandidate = top
                pendingID = top.id
                sustainedSeconds = max(sustainedSeconds + step, requiredDuration)
                return activeCandidate
            }

            if pendingID == nil || pendingID == top.id {
                pendingID = top.id
                sustainedSeconds += step
            } else {
                pendingID = top.id
                sustainedSeconds = step
            }

            if sustainedSeconds >= requiredDuration {
                activeCandidate = top
                return activeCandidate
            }
            return nil
        }

        // Below threshold in this frame
        if let current = activeCandidate {
            belowThresholdSeconds += step
            if belowThresholdSeconds < Self.dropGraceSeconds {
                // Keep showing live speed of the active app (never freeze stale pre-drop speed)
                let liveSpeed: Double
                if let lookup = currentSpeedForID {
                    liveSpeed = lookup(current.id)
                } else if let top, top.id == current.id {
                    liveSpeed = top.speedMBps
                } else {
                    liveSpeed = 0.0
                }
                activeCandidate = Candidate(id: current.id, name: current.name, speedMBps: liveSpeed)
                return activeCandidate
            } else {
                reset()
                return nil
            }
        } else {
            reset()
            return nil
        }
    }
}

/// Streams real-time per-process external-interface delta RX/TX bytes via a single persistent
/// `/usr/bin/nettop -t external -P -d -L 0 -s 1 -J bytes_in,bytes_out -x` attached to a PTY
/// so stdout flushes every 1.000s immediately (avoiding C stdio block-buffering distortion).
final class ProcessTrafficMonitor {
    private struct OwnerInfo {
        let key: String
        let name: String
        let path: String?
    }

    private struct RawProcessDelta {
        let name: String
        let pid: Int32
        let bytesIn: UInt64
        let bytesOut: UInt64
    }

    private static let sampleIntervalSeconds: Double = 1.0

    private let queue = DispatchQueue(label: "local.netpulse.processtraffic", qos: .utility)
    private var process: Process?
    private var readSource: DispatchSourceRead?
    private var masterFD: Int32 = -1
    private var readBuffer = [UInt8](repeating: 0, count: 8192)
    private var isRunning = false
    private var hadActiveAppsLastFrame = false
    private var lineBuffer = ""
    private var frameIndex = 0
    private var currentFrameRows: [RawProcessDelta] = []

    private var uploadTracker = HeavyDirectionTracker()
    private var downloadTracker = HeavyDirectionTracker()

    private var pidCache: [Int32: OwnerInfo] = [:]
    private var bundleIconCache: [String: (NSImage, Data?)] = [:]

    private let onUpdate: @Sendable (HeavyAppUsage?, HeavyAppUsage?) -> Void
    private let configProvider: @Sendable () -> (enabled: Bool, thresholdMBps: Double, durationSeconds: Double, totalUpMBps: Double, totalDownMBps: Double)

    init(
        configProvider: @escaping @Sendable () -> (enabled: Bool, thresholdMBps: Double, durationSeconds: Double, totalUpMBps: Double, totalDownMBps: Double),
        onUpdate: @escaping @Sendable (HeavyAppUsage?, HeavyAppUsage?) -> Void
    ) {
        self.configProvider = configProvider
        self.onUpdate = onUpdate
    }

    func start() {
        queue.async { [weak self] in
            guard let self, !self.isRunning else { return }
            self.isRunning = true
            self.launchNettop()
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.isRunning = false
            self.teardownProcess()
            self.uploadTracker.reset()
            self.downloadTracker.reset()
        }
    }

    /// Synchronous shutdown used during app termination so child `nettop` is never orphaned.
    func stopSync() {
        queue.sync {
            self.isRunning = false
            self.teardownProcess()
            self.uploadTracker.reset()
            self.downloadTracker.reset()
        }
    }

    private func teardownProcess() {
        if let src = readSource {
            src.cancel()
            readSource = nil
        } else if masterFD >= 0 {
            Darwin.close(masterFD)
            masterFD = -1
        }
        if let proc = process {
            proc.terminationHandler = nil
            if proc.isRunning {
                proc.terminate()
            }
            process = nil
        }
    }

    private func launchNettop() {
        guard isRunning else { return }
        teardownProcess()

        // Use a pseudo-terminal so nettop treats stdout as a TTY and flushes every 1s line-by-line
        var mFD: Int32 = -1
        var sFD: Int32 = -1
        guard openpty(&mFD, &sFD, nil, nil, nil) == 0, mFD >= 0, sFD >= 0 else {
            return
        }

        // Disable echo & CR/LF translation on the PTY for clean `\n` CSV output
        var tio = termios()
        if tcgetattr(sFD, &tio) == 0 {
            tio.c_lflag &= ~UInt(ECHO)
            tio.c_oflag &= ~UInt(ONLCR)
            _ = tcsetattr(sFD, TCSANOW, &tio)
        }

        // Set non-blocking mode on masterFD for safe DispatchSourceRead polling
        let flags = fcntl(mFD, F_GETFL)
        if flags >= 0 {
            _ = fcntl(mFD, F_SETFL, flags | O_NONBLOCK)
        }

        let slaveHandle = FileHandle(fileDescriptor: sFD, closeOnDealloc: true)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
        // -t external: exclude loopback (127.0.0.1) so per-app traffic matches physical interface rates
        // -P: per-process summary, -d: 1s delta mode, -L 0: infinite CSV stream, -s 1: exact 1s interval, -x: raw bytes
        proc.arguments = ["-t", "external", "-P", "-d", "-L", "0", "-s", "1", "-J", "bytes_in,bytes_out", "-x"]
        // Attach stdin to the PTY slave (NOT /dev/null!): nettop monitors STDIN_FILENO via a
        // kqueue DISPATCH_SOURCE_TYPE_READ, and /dev/null triggers immediate EOF spinning at >100% CPU!
        proc.standardInput = slaveHandle
        proc.standardOutput = slaveHandle
        proc.standardError = FileHandle.nullDevice

        self.frameIndex = 0
        self.lineBuffer = ""
        self.currentFrameRows.removeAll()

        proc.terminationHandler = { [weak self, weak proc] _ in
            self?.queue.asyncAfter(deadline: .now() + 2.0) { [weak self, weak proc] in
                guard let self, self.isRunning, let proc, self.process === proc else { return }
                self.launchNettop()
            }
        }

        do {
            try proc.run()
            // Close parent's copy of slave FD so master sees EOF/EIO cleanly if child exits
            try? slaveHandle.close()
        } catch {
            try? slaveHandle.close()
            Darwin.close(mFD)
            return
        }

        // Use POSIX read() inside DispatchSourceRead instead of FileHandle.availableData:
        // on macOS PTY masters, child exit yields EIO which throws an uncaught ObjC exception in FileHandle.availableData.
        let src = DispatchSource.makeReadSource(fileDescriptor: mFD, queue: queue)
        src.setEventHandler { [weak self] in
            guard let self, self.masterFD == mFD else { return }
            autoreleasepool {
                while true {
                    let n = self.readBuffer.withUnsafeMutableBytes { rawBuf -> Int in
                        guard let base = rawBuf.baseAddress else { return -1 }
                        return Darwin.read(mFD, base, rawBuf.count)
                    }
                    if n > 0 {
                        let chunk = String(decoding: self.readBuffer[0..<n], as: UTF8.self)
                        self.consumeChunk(chunk)
                    } else if n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) {
                        break
                    } else {
                        // EOF or EIO (child closed PTY slave) — cancel read source cleanly
                        src.cancel()
                        if self.readSource === src {
                            self.readSource = nil
                        }
                        break
                    }
                }
            }
        }
        src.setCancelHandler { [weak self] in
            Darwin.close(mFD)
            if self?.masterFD == mFD {
                self?.masterFD = -1
            }
        }

        self.process = proc
        self.masterFD = mFD
        self.readSource = src
        src.resume()
    }

    private func consumeChunk(_ chunk: String) {
        lineBuffer.append(chunk)
        while let newlineIdx = lineBuffer.firstIndex(of: "\n") {
            let line = String(lineBuffer[..<newlineIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
            lineBuffer.removeSubrange(...newlineIdx)
            handleLine(line)
        }
    }

    private func handleLine(_ line: String) {
        guard !line.isEmpty else { return }

        // Each 1-second frame begins with `,bytes_in,bytes_out,`
        if line.hasPrefix(",bytes_in,bytes_out") {
            if frameIndex >= 2 {
                // Frame 1 is cumulative baseline; frames >= 2 are exact 1.0s deltas
                finalizeFrame()
            } else {
                currentFrameRows.removeAll(keepingCapacity: true)
            }
            frameIndex += 1
            return
        }

        // Format: `<processName>.<pid>,<bytes_in>,<bytes_out>,`
        let parts = line.split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count >= 3 else { return }

        let nameAndPid = parts[0]
        guard let dotIdx = nameAndPid.lastIndex(of: ".") else { return }
        let procName = String(nameAndPid[..<dotIdx])
        let pidStr = String(nameAndPid[nameAndPid.index(after: dotIdx)...])
        guard let pid = Int32(pidStr), pid > 0 else { return }

        let bytesIn = UInt64(parts[1]) ?? 0
        let bytesOut = UInt64(parts[2]) ?? 0
        guard bytesIn > 0 || bytesOut > 0 else { return }

        currentFrameRows.append(RawProcessDelta(name: procName, pid: pid, bytesIn: bytesIn, bytesOut: bytesOut))
    }

    private func finalizeFrame() {
        let rows = currentFrameRows
        currentFrameRows.removeAll(keepingCapacity: true)

        let dt = Self.sampleIntervalSeconds
        let config = configProvider()
        guard config.enabled else {
            if uploadTracker.activeCandidate != nil || downloadTracker.activeCandidate != nil {
                uploadTracker.reset()
                downloadTracker.reset()
                onUpdate(nil, nil)
            }
            return
        }

        if pidCache.count > 256 {
            pidCache.removeAll(keepingCapacity: true)
        }

        var appBytesIn: [String: UInt64] = [:]
        var appBytesOut: [String: UInt64] = [:]
        var appOwners: [String: OwnerInfo] = [:]

        for row in rows {
            let owner = resolveOwner(pid: row.pid, fallbackName: row.name)
            appOwners[owner.key] = owner
            if row.bytesIn > 0 {
                appBytesIn[owner.key, default: 0] &+= row.bytesIn
            }
            if row.bytesOut > 0 {
                appBytesOut[owner.key, default: 0] &+= row.bytesOut
            }
        }

        let bytesPerMB = 1_048_576.0
        let sumDownMBps = Double(appBytesIn.values.reduce(0, &+)) / bytesPerMB / dt
        let sumUpMBps = Double(appBytesOut.values.reduce(0, &+)) / bytesPerMB / dt

        let topDownCandidate: HeavyDirectionTracker.Candidate? = appBytesIn
            .max(by: { $0.value < $1.value })
            .flatMap { key, bytes in
                guard let app = appOwners[key] else { return nil }
                let rawApp = Double(bytes) / bytesPerMB / dt
                let share = computeAuthoritativeShare(
                    appSpeedMBps: rawApp,
                    nettopSumMBps: sumDownMBps,
                    authoritativeTotalMBps: config.totalDownMBps
                )
                let effectiveShare = share >= 0.95 ? 1.0 : share
                let syncedSpeed = config.totalDownMBps * effectiveShare
                return HeavyDirectionTracker.Candidate(
                    id: app.key,
                    name: app.name,
                    speedMBps: syncedSpeed
                )
            }

        let topUpCandidate: HeavyDirectionTracker.Candidate? = appBytesOut
            .max(by: { $0.value < $1.value })
            .flatMap { key, bytes in
                guard let app = appOwners[key] else { return nil }
                let rawApp = Double(bytes) / bytesPerMB / dt
                let share = computeAuthoritativeShare(
                    appSpeedMBps: rawApp,
                    nettopSumMBps: sumUpMBps,
                    authoritativeTotalMBps: config.totalUpMBps
                )
                let effectiveShare = share >= 0.95 ? 1.0 : share
                let syncedSpeed = config.totalUpMBps * effectiveShare
                return HeavyDirectionTracker.Candidate(
                    id: app.key,
                    name: app.name,
                    speedMBps: syncedSpeed
                )
            }

        let activeUp = uploadTracker.update(
            top: topUpCandidate,
            dt: dt,
            thresholdMBps: config.thresholdMBps,
            requiredDuration: config.durationSeconds,
            currentSpeedForID: { id in
                let raw = Double(appBytesOut[id] ?? 0) / bytesPerMB / dt
                let share = computeAuthoritativeShare(appSpeedMBps: raw, nettopSumMBps: sumUpMBps, authoritativeTotalMBps: config.totalUpMBps)
                return config.totalUpMBps * (share >= 0.95 ? 1.0 : share)
            }
        )
        let activeDown = downloadTracker.update(
            top: topDownCandidate,
            dt: dt,
            thresholdMBps: config.thresholdMBps,
            requiredDuration: config.durationSeconds,
            currentSpeedForID: { id in
                let raw = Double(appBytesIn[id] ?? 0) / bytesPerMB / dt
                let share = computeAuthoritativeShare(appSpeedMBps: raw, nettopSumMBps: sumDownMBps, authoritativeTotalMBps: config.totalDownMBps)
                return config.totalDownMBps * (share >= 0.95 ? 1.0 : share)
            }
        )

        // Lazily load downsampled 64x64 icons ONLY for apps that actually sustain heavy bandwidth
        let upUsage: HeavyAppUsage? = activeUp.map { cand in
            let owner = appOwners[cand.id] ?? OwnerInfo(key: cand.id, name: cand.name, path: cand.id.hasPrefix("/") ? cand.id : nil)
            let (icon, png) = cachedCompactIcon(forPath: owner.path, key: owner.key)
            let raw = Double(appBytesOut[cand.id] ?? 0) / bytesPerMB / dt
            let share = computeAuthoritativeShare(appSpeedMBps: raw, nettopSumMBps: sumUpMBps, authoritativeTotalMBps: config.totalUpMBps)
            return HeavyAppUsage(
                id: cand.id,
                name: owner.name,
                speedMBps: cand.speedMBps,
                shareOfTotal: share,
                icon: icon,
                iconPNGData: png
            )
        }

        let downUsage: HeavyAppUsage? = activeDown.map { cand in
            let owner = appOwners[cand.id] ?? OwnerInfo(key: cand.id, name: cand.name, path: cand.id.hasPrefix("/") ? cand.id : nil)
            let (icon, png) = cachedCompactIcon(forPath: owner.path, key: owner.key)
            let raw = Double(appBytesIn[cand.id] ?? 0) / bytesPerMB / dt
            let share = computeAuthoritativeShare(appSpeedMBps: raw, nettopSumMBps: sumDownMBps, authoritativeTotalMBps: config.totalDownMBps)
            return HeavyAppUsage(
                id: cand.id,
                name: owner.name,
                speedMBps: cand.speedMBps,
                shareOfTotal: share,
                icon: icon,
                iconPNGData: png
            )
        }

        let hasActiveNow = (upUsage != nil || downUsage != nil)
        if hasActiveNow || hadActiveAppsLastFrame {
            hadActiveAppsLastFrame = hasActiveNow
            onUpdate(upUsage, downUsage)
        }
    }

    private func resolveOwner(pid: Int32, fallbackName: String) -> OwnerInfo {
        if let cached = pidCache[pid] {
            return cached
        }

        var currentPid = pid
        var firstExecPath: String?
        for _ in 0..<5 {
            guard currentPid > 1 else { break }

            // Fast pure-C proc_pidpath check first (zero ObjC heap allocations)
            if let execPath = readExecPath(pid: currentPid) {
                if firstExecPath == nil { firstExecPath = execPath }
                if let outerApp = outermostAppBundlePath(from: execPath) {
                    let bundleName = ((outerApp as NSString).lastPathComponent as NSString).deletingPathExtension
                    let resolved = OwnerInfo(key: outerApp, name: bundleName.isEmpty ? fallbackName : bundleName, path: outerApp)
                    pidCache[pid] = resolved
                    return resolved
                }
            }

            if let running = NSRunningApplication(processIdentifier: currentPid),
               let bundleURL = running.bundleURL,
               bundleURL.pathExtension == "app" {
                let outerPath = outermostAppBundlePath(from: bundleURL.path) ?? bundleURL.path
                let bundleName = ((outerPath as NSString).lastPathComponent as NSString).deletingPathExtension
                let resolved = OwnerInfo(
                    key: outerPath,
                    name: bundleName.isEmpty ? (running.localizedName ?? fallbackName) : bundleName,
                    path: outerPath
                )
                pidCache[pid] = resolved
                return resolved
            }

            let parent = net_pid_parent(currentPid)
            if parent <= 1 || parent == currentPid { break }
            currentPid = parent
        }

        let key = firstExecPath ?? "proc:\(fallbackName)"
        let displayName = firstExecPath.map { ($0 as NSString).lastPathComponent } ?? fallbackName
        let resolved = OwnerInfo(key: key, name: displayName, path: firstExecPath)
        pidCache[pid] = resolved
        return resolved
    }

    private func cachedCompactIcon(forPath path: String?, key: String) -> (NSImage, Data?) {
        if let existing = bundleIconCache[key] {
            return existing
        }
        if bundleIconCache.count >= 16 {
            bundleIconCache.removeAll(keepingCapacity: true)
        }

        let pair: (NSImage, Data?) = autoreleasepool {
            let sourceIcon: NSImage
            if let path, FileManager.default.fileExists(atPath: path) {
                sourceIcon = NSWorkspace.shared.icon(forFile: path)
            } else {
                sourceIcon = NSImage(systemSymbolName: "network", accessibilityDescription: nil)
                    ?? NSWorkspace.shared.icon(forFile: "/usr/bin/curl")
            }
            return MemoryMonitor.rasterizeCompactIcon(source: sourceIcon, pixelSize: 64, pointSize: 32)
        }
        bundleIconCache[key] = pair
        return pair
    }

    private func readExecPath(pid: Int32) -> String? {
        var buf = [CChar](repeating: 0, count: 4096)
        guard net_pid_exec_path(pid, &buf, buf.count) else { return nil }
        return String(cString: buf)
    }

    private func outermostAppBundlePath(from path: String) -> String? {
        if let range = path.range(of: ".app/") {
            return String(path[..<range.upperBound].dropLast())
        }
        if path.hasSuffix(".app") {
            return path
        }
        return nil
    }
}
