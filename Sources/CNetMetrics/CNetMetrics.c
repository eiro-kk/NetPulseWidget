#include "CNetMetrics.h"

#include <stdlib.h>
#include <string.h>
#include <libproc.h>
#include <mach/mach.h>
#include <sys/proc_info.h>
#include <net/if.h>
#include <net/if_dl.h>
#include <net/if_var.h>
#include <net/route.h>
#include <sys/sysctl.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <netinet/in_pcb.h>
#include <netinet/tcp.h>
#include <netinet/tcp_fsm.h>
#include <netinet/tcp_var.h>

static bool is_physical_interface(const char *name, int flags) {
    if (!name || name[0] == '\0') return false;
    if (!(flags & IFF_UP)) return false;
    if (flags & IFF_LOOPBACK) return false;

    if (strncmp(name, "en", 2) == 0) return true;
    if (strncmp(name, "pdp_ip", 6) == 0) return true;
    return false;
}

bool net_read_byte_counters(const char *interface_name, NetByteCounters *out_counters) {
    if (!out_counters) return false;
    out_counters->bytes_in = 0;
    out_counters->bytes_out = 0;

    int mib[6] = { CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0 };
    size_t len = 0;
    if (sysctl(mib, 6, NULL, &len, NULL, 0) < 0 || len == 0) {
        return false;
    }

    char *buf = (char *)malloc(len);
    if (!buf) return false;

    if (sysctl(mib, 6, buf, &len, NULL, 0) < 0) {
        free(buf);
        return false;
    }

    bool filter_specific = (interface_name != NULL && interface_name[0] != '\0');
    uint64_t total_in = 0;
    uint64_t total_out = 0;

    char *end = buf + len;
    char *next = buf;
    while (next < end) {
        struct if_msghdr *ifm = (struct if_msghdr *)next;
        if (ifm->ifm_msglen == 0) break;
        next += ifm->ifm_msglen;

        if (ifm->ifm_type == RTM_IFINFO2) {
            struct if_msghdr2 *if2m = (struct if_msghdr2 *)ifm;
            char name[IFNAMSIZ];
            if (if_indextoname(if2m->ifm_index, name) == NULL) {
                continue;
            }

            if (filter_specific) {
                if (strcmp(name, interface_name) != 0) continue;
            } else {
                if (!is_physical_interface(name, if2m->ifm_flags)) continue;
            }

            total_in += if2m->ifm_data.ifi_ibytes;
            total_out += if2m->ifm_data.ifi_obytes;
        }
    }

    free(buf);
    out_counters->bytes_in = total_in;
    out_counters->bytes_out = total_out;
    return true;
}

int net_list_up_interfaces(char *out_buf, size_t buf_size) {
    if (!out_buf || buf_size == 0) return 0;
    out_buf[0] = '\0';

    int mib[6] = { CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0 };
    size_t len = 0;
    if (sysctl(mib, 6, NULL, &len, NULL, 0) < 0 || len == 0) {
        return 0;
    }

    char *buf = (char *)malloc(len);
    if (!buf) return 0;

    if (sysctl(mib, 6, buf, &len, NULL, 0) < 0) {
        free(buf);
        return 0;
    }

    int count = 0;
    size_t used = 0;
    char *end = buf + len;
    char *next = buf;

    while (next < end) {
        struct if_msghdr *ifm = (struct if_msghdr *)next;
        if (ifm->ifm_msglen == 0) break;
        next += ifm->ifm_msglen;

        if (ifm->ifm_type == RTM_IFINFO2) {
            struct if_msghdr2 *if2m = (struct if_msghdr2 *)ifm;
            if (!(if2m->ifm_flags & IFF_UP)) continue;
            if (if2m->ifm_flags & IFF_LOOPBACK) continue;

            char name[IFNAMSIZ];
            if (if_indextoname(if2m->ifm_index, name) == NULL) continue;
            bool interesting = (strncmp(name, "en", 2) == 0 ||
                                strncmp(name, "utun", 4) == 0 ||
                                strncmp(name, "pdp_ip", 6) == 0);
            if (!interesting) continue;
            if (if2m->ifm_data.ifi_ibytes == 0 && if2m->ifm_data.ifi_obytes == 0 && strncmp(name, "en0", 3) != 0) {
                continue;
            }

            size_t nlen = strlen(name);
            size_t needed = nlen + (count > 0 ? 1 : 0) + 1;
            if (used + needed <= buf_size) {
                if (count > 0) {
                    out_buf[used++] = ',';
                }
                memcpy(out_buf + used, name, nlen);
                used += nlen;
                out_buf[used] = '\0';
                count++;
            }
        }
    }

    free(buf);
    return count;
}

static bool read_sessions_via_libproc(NetSessionStats *out_stats) {
    int bufsize = proc_listpids(PROC_ALL_PIDS, 0, NULL, 0);
    if (bufsize <= 0) return false;

    size_t cap = (size_t)bufsize * 2;
    int *pids = (int *)malloc(cap);
    if (!pids) return false;

    int bytes = proc_listpids(PROC_ALL_PIDS, 0, pids, (int)cap);
    if (bytes <= 0) {
        free(pids);
        return false;
    }

    int count = bytes / (int)sizeof(int);
    uint32_t tcp_est = 0;
    uint32_t tcp_act = 0;
    uint32_t tcp_tot = 0;
    uint32_t udp_tot = 0;

    for (int i = 0; i < count; i++) {
        int pid = pids[i];
        if (pid <= 0) continue;

        int fdsz = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, NULL, 0);
        if (fdsz <= 0) continue;

        struct proc_fdinfo *fds = (struct proc_fdinfo *)malloc((size_t)fdsz);
        if (!fds) continue;

        int actual = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, fds, fdsz);
        int nfd = actual / (int)sizeof(struct proc_fdinfo);

        for (int j = 0; j < nfd; j++) {
            if (fds[j].proc_fdtype != PROX_FDTYPE_SOCKET) continue;

            struct socket_fdinfo si;
            int ret = proc_pidfdinfo(pid, fds[j].proc_fd, PROC_PIDFDSOCKETINFO, &si, (int)sizeof(si));
            if (ret != (int)sizeof(si)) continue;

            int fam = si.psi.soi_family;
            if (fam != AF_INET && fam != AF_INET6) continue;

            if (si.psi.soi_kind == SOCKINFO_TCP) {
                tcp_tot++;
                int st = si.psi.soi_proto.pri_tcp.tcpsi_state;
                if (st == TSI_S_ESTABLISHED) {
                    tcp_est++;
                    tcp_act++;
                } else if (st != TSI_S_LISTEN && st != TSI_S_CLOSED) {
                    tcp_act++;
                }
            } else if (si.psi.soi_kind == SOCKINFO_IN) {
                udp_tot++;
            }
        }

        free(fds);
    }

    free(pids);
    out_stats->tcp_established = tcp_est;
    out_stats->tcp_active = tcp_act;
    if (tcp_tot > out_stats->tcp_total) {
        out_stats->tcp_total = tcp_tot;
    }
    if (out_stats->udp_total == 0) {
        out_stats->udp_total = udp_tot;
    }
    out_stats->has_tcp_breakdown = true;
    return true;
}

bool net_read_session_stats(NetSessionStats *out_stats) {
    if (!out_stats) return false;
    memset(out_stats, 0, sizeof(NetSessionStats));

    uint32_t udp_count = 0;
    size_t udp_len = sizeof(udp_count);
    if (sysctlbyname("net.inet.udp.pcbcount", &udp_count, &udp_len, NULL, 0) == 0) {
        out_stats->udp_total = udp_count;
    }

    uint32_t tcp_pcb_count = 0;
    size_t tcp_pcb_len = sizeof(tcp_pcb_count);
    if (sysctlbyname("net.inet.tcp.pcbcount", &tcp_pcb_count, &tcp_pcb_len, NULL, 0) == 0) {
        out_stats->tcp_total = tcp_pcb_count;
    }

    // Fast path: Darwin sysctl pcblist64 (if not redacted by OS privacy hardening)
    size_t len = 0;
    if (sysctlbyname("net.inet.tcp.pcblist64", NULL, &len, NULL, 0) == 0 && len > 0) {
        size_t cap = len + len / 4 + 4096;
        char *buf = (char *)malloc(cap);
        if (buf) {
            size_t actual_len = cap;
            if (sysctlbyname("net.inet.tcp.pcblist64", buf, &actual_len, NULL, 0) == 0 &&
                actual_len > sizeof(struct xinpgen) * 2) {
                struct xinpgen *xig = (struct xinpgen *)buf;
                char *end = buf + actual_len;
                char *ptr = buf + xig->xig_len;
                uint32_t parsed = 0;

                while (ptr + sizeof(uint32_t) <= end) {
                    struct xtcpcb64 *tp = (struct xtcpcb64 *)ptr;
                    if (tp->xt_len == 0 || tp->xt_len == sizeof(struct xinpgen)) break;
                    if (ptr + tp->xt_len > end) break;

                    if (tp->xt_len >= offsetof(struct xtcpcb64, t_state) + sizeof(tp->t_state)) {
                        parsed += 1;
                        int state = tp->t_state;
                        if (state == TCPS_ESTABLISHED) {
                            out_stats->tcp_established += 1;
                            out_stats->tcp_active += 1;
                        } else if (state != TCPS_LISTEN && state != TCPS_CLOSED) {
                            out_stats->tcp_active += 1;
                        }
                    }

                    ptr += tp->xt_len;
                }

                if (parsed > 0) {
                    out_stats->tcp_total = parsed;
                    out_stats->has_tcp_breakdown = true;
                    free(buf);
                    return true;
                }
            }
            free(buf);
        }
    }

    // Pure-C fallback via libproc (works reliably in ad-hoc signed user apps on macOS)
    return read_sessions_via_libproc(out_stats);
}

bool net_pid_exec_path(int32_t pid, char *out_buf, size_t buf_size) {
    if (pid <= 0 || !out_buf || buf_size == 0) return false;
    out_buf[0] = '\0';
    int ret = proc_pidpath(pid, out_buf, (uint32_t)buf_size);
    return ret > 0 && out_buf[0] != '\0';
}

int32_t net_pid_parent(int32_t pid) {
    if (pid <= 0) return -1;
    struct proc_bsdshortinfo info;
    int ret = proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, (int)sizeof(info));
    if (ret == (int)sizeof(info)) {
        return (int32_t)info.pbsi_ppid;
    }
    return -1;
}

bool net_read_memory_stats(NetMemoryStats *out_stats) {
    if (!out_stats) return false;
    memset(out_stats, 0, sizeof(NetMemoryStats));

    uint64_t memsize = 0;
    size_t sz = sizeof(memsize);
    if (sysctlbyname("hw.memsize", &memsize, &sz, NULL, 0) != 0 || memsize == 0) {
        return false;
    }

    vm_statistics64_data_t vm;
    mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
    if (host_statistics64(mach_host_self(), HOST_VM_INFO64, (host_info64_t)&vm, &count) != KERN_SUCCESS) {
        return false;
    }

    uint64_t page = (uint64_t)vm_kernel_page_size;
    uint64_t internal_minus_purge = (vm.internal_page_count > vm.purgeable_count)
        ? (uint64_t)(vm.internal_page_count - vm.purgeable_count)
        : 0;
    uint64_t app_bytes = internal_minus_purge * page;
    uint64_t wired_bytes = (uint64_t)vm.wire_count * page;
    uint64_t comp_bytes = (uint64_t)vm.compressor_page_count * page;

    uint64_t used = app_bytes + wired_bytes + comp_bytes;
    if (used > memsize) used = memsize;
    uint64_t free_b = memsize - used;

    // Pressure level from Darwin kernel (1 = normal, 2 = warn, 4 = critical)
    uint32_t level = 1;
    size_t lvl_sz = sizeof(level);
    if (sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &lvl_sz, NULL, 0) != 0) {
        level = 1;
    }

    // Swap usage adds pressure when macOS starts swapping heavily
    struct xsw_usage swap_info;
    memset(&swap_info, 0, sizeof(swap_info));
    size_t swap_sz = sizeof(swap_info);
    uint64_t swap_used = 0;
    if (sysctlbyname("vm.swapusage", &swap_info, &swap_sz, NULL, 0) == 0) {
        swap_used = swap_info.xsu_used;
    }

    // Continuous pressure % calibrated against macOS `memory_pressure`:
    // wired + occupied compressor + 10% of compressed expansion + 25% of swap usage
    uint64_t total_pages = memsize / page;
    double stored_extra = (vm.total_uncompressed_pages_in_compressor > vm.compressor_page_count)
        ? (double)(vm.total_uncompressed_pages_in_compressor - vm.compressor_page_count) * 0.10
        : 0.0;
    double pressure_pages = (double)vm.wire_count
        + (double)vm.compressor_page_count
        + stored_extra
        + ((double)swap_used / (double)page) * 0.25;

    double pressure_pct = (total_pages > 0) ? (pressure_pages * 100.0 / (double)total_pages) : 0.0;
    if (level == 2 && pressure_pct < 65.0) pressure_pct = 65.0;
    if (level >= 4 && pressure_pct < 85.0) pressure_pct = 85.0;
    if (pressure_pct < 0.0) pressure_pct = 0.0;
    if (pressure_pct > 100.0) pressure_pct = 100.0;

    out_stats->total_bytes = memsize;
    out_stats->used_bytes = used;
    out_stats->free_bytes = free_b;
    out_stats->used_percent = (double)used * 100.0 / (double)memsize;
    out_stats->pressure_percent = pressure_pct;
    out_stats->pressure_level = level;
    return true;
}

int net_list_process_memory(NetProcessMemory *out_list, int max_count) {
    if (!out_list || max_count <= 0) return 0;

    int bufsize = proc_listpids(PROC_ALL_PIDS, 0, NULL, 0);
    if (bufsize <= 0) return 0;

    size_t cap = (size_t)bufsize * 2;
    int *pids = (int *)malloc(cap);
    if (!pids) return 0;

    int bytes = proc_listpids(PROC_ALL_PIDS, 0, pids, (int)cap);
    if (bytes <= 0) {
        free(pids);
        return 0;
    }

    int pid_count = bytes / (int)sizeof(int);
    int written = 0;

    for (int i = 0; i < pid_count && written < max_count; i++) {
        int pid = pids[i];
        if (pid <= 0) continue;

        struct rusage_info_v4 ri;
        if (proc_pid_rusage(pid, RUSAGE_INFO_V4, (rusage_info_t *)&ri) == 0) {
            if (ri.ri_phys_footprint > 0) {
                out_list[written].pid = (int32_t)pid;
                out_list[written].footprint_bytes = ri.ri_phys_footprint;
                written++;
            }
        }
    }

    free(pids);
    return written;
}
