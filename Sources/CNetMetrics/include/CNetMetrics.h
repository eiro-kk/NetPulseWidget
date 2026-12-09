#ifndef CNETMETRICS_H
#define CNETMETRICS_H

#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>

typedef struct {
    uint64_t bytes_in;
    uint64_t bytes_out;
} NetByteCounters;

typedef struct {
    uint32_t tcp_established;
    uint32_t tcp_active;      // non-LISTEN, non-CLOSED TCP sockets
    uint32_t tcp_total;
    uint32_t udp_total;
    bool has_tcp_breakdown;   // false if kernel redacted pcblist64 records
} NetSessionStats;

/// Reads 64-bit cumulative RX/TX byte counters via NET_RT_IFLIST2 (never wraps at 4GB).
/// - If `interface_name` is NULL or empty, aggregates active physical interfaces
///   (`en*`, `pdp_ip*`) while excluding loopback/virtual tunnels to avoid double counting.
/// - Otherwise matches the exact interface name (e.g. "en0", "utun3").
bool net_read_byte_counters(const char *interface_name, NetByteCounters *out_counters);

/// Reads TCP/UDP session statistics via Darwin sysctl without root.
bool net_read_session_stats(NetSessionStats *out_stats);

/// Writes a comma-separated list of UP non-loopback interface names into `out_buf`.
/// Returns the number of interfaces written.
int net_list_up_interfaces(char *out_buf, size_t buf_size);

typedef struct {
    uint64_t total_bytes;
    uint64_t used_bytes;       // App + Wired + Compressed (matches macOS Activity Monitor)
    uint64_t free_bytes;       // total_bytes - used_bytes
    double used_percent;       // 0.0 ... 100.0
    double pressure_percent;   // 0.0 ... 100.0 (calibrated against macOS memory_pressure)
    uint32_t pressure_level;   // 1 = normal, 2 = warn, 4 = critical
} NetMemoryStats;

typedef struct {
    int32_t pid;
    uint64_t footprint_bytes;
} NetProcessMemory;

/// Reads system physical memory usage and memory pressure via Mach host_statistics64 + sysctl.
bool net_read_memory_stats(NetMemoryStats *out_stats);

/// Lists per-process physical memory footprint (`ri_phys_footprint`) via libproc without root.
/// Returns the number of entries written into `out_list` (up to `max_count`).
int net_list_process_memory(NetProcessMemory *out_list, int max_count);

/// Writes the executable path of `pid` into `out_buf`. Returns true on success.
bool net_pid_exec_path(int32_t pid, char *out_buf, size_t buf_size);

/// Returns the parent PID of `pid`, or -1 if unavailable.
int32_t net_pid_parent(int32_t pid);

#endif /* CNETMETRICS_H */
