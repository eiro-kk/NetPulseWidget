import AppKit
import Foundation
import CNetMetrics

if CommandLine.arguments.contains("--self-test") {
    let code = MainActor.assumeIsolated {
        SelfTestRunner.runAll()
    }
    exit(code)
}

if CommandLine.arguments.contains("--verify-metrics") {
    var c1 = NetByteCounters()
    var stats = NetSessionStats()
    var ifaces = [CChar](repeating: 0, count: 512)
    let ifCount = net_list_up_interfaces(&ifaces, ifaces.count)
    let ok1 = net_read_byte_counters(nil, &c1)
    let okStats = net_read_session_stats(&stats)
    Thread.sleep(forTimeInterval: 1.0)
    var c2 = NetByteCounters()
    let ok2 = net_read_byte_counters(nil, &c2)

    let downMBps = Double(c2.bytes_in >= c1.bytes_in ? c2.bytes_in - c1.bytes_in : 0) / 1_048_576.0
    let upMBps = Double(c2.bytes_out >= c1.bytes_out ? c2.bytes_out - c1.bytes_out : 0) / 1_048_576.0

    print("interfaces(\(ifCount)): \(String(cString: ifaces))")
    print("counters_ok=\(ok1 && ok2) total_in=\(c2.bytes_in) total_out=\(c2.bytes_out)")
    print(String(format: "rate: DOWN=%.4f MB/s UP=%.4f MB/s", downMBps, upMBps))
    print("sessions_ok=\(okStats) has_breakdown=\(stats.has_tcp_breakdown) tcp_established=\(stats.tcp_established) tcp_active=\(stats.tcp_active) tcp_total=\(stats.tcp_total) udp_total=\(stats.udp_total)")
    exit(0)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
