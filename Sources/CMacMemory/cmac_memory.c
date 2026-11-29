#include "cmac_memory.h"

#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#ifdef __APPLE__
#include <libproc.h>
#include <mach/mach.h>
#include <mach/mach_host.h>
#include <mach/mach_time.h>
#include <mach/vm_statistics.h>
#include <sys/proc.h>
#include <sys/proc_info.h>
#include <sys/resource.h>
#include <sys/sysctl.h>
#include <sys/types.h>

static uint64_t mmr_mach_ticks_to_ns(uint64_t ticks) {
    static mach_timebase_info_data_t tb = {0, 0};
    if (tb.denom == 0) {
        mach_timebase_info(&tb);
        if (tb.denom == 0) {
            tb.numer = 1;
            tb.denom = 1;
        }
    }
    if (tb.numer == tb.denom) {
        return ticks;
    }
    /* Prevent 64-bit overflow on long-running processes */
    uint64_t q = ticks / tb.denom;
    uint64_t r = ticks % tb.denom;
    return q * tb.numer + (r * tb.numer) / tb.denom;
}

int mmr_get_system_memory(mmr_system_memory_t *out_mem) {
    if (!out_mem) {
        return -1;
    }
    memset(out_mem, 0, sizeof(*out_mem));

    uint64_t total_ram = 0;
    size_t len = sizeof(total_ram);
    if (sysctlbyname("hw.memsize", &total_ram, &len, NULL, 0) != 0 || total_ram == 0) {
        return -1;
    }
    out_mem->total_ram_bytes = total_ram;

    vm_size_t page_size = 4096;
    if (host_page_size(mach_host_self(), &page_size) != KERN_SUCCESS || page_size == 0) {
        page_size = 4096;
    }
    uint64_t ps = (uint64_t)page_size;
    out_mem->page_size_bytes = (uint32_t)page_size;

    vm_statistics64_data_t vm_stat;
    memset(&vm_stat, 0, sizeof(vm_stat));
    mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
    kern_return_t kr = host_statistics64(
        mach_host_self(),
        HOST_VM_INFO64,
        (host_info64_t)&vm_stat,
        &count
    );

    if (kr == KERN_SUCCESS) {
        uint64_t internal_pages = (vm_stat.internal_page_count > vm_stat.purgeable_count)
            ? (uint64_t)(vm_stat.internal_page_count - vm_stat.purgeable_count)
            : 0ULL;

        uint64_t app_bytes = internal_pages * ps;
        uint64_t wired_bytes = (uint64_t)vm_stat.wire_count * ps;
        uint64_t compressed_bytes = (uint64_t)vm_stat.compressor_page_count * ps;
        uint64_t cached_bytes = ((uint64_t)vm_stat.purgeable_count + (uint64_t)vm_stat.external_page_count) * ps;
        uint64_t free_pages = (uint64_t)vm_stat.free_count;
        uint64_t free_bytes = free_pages * ps;

        uint64_t used_bytes = app_bytes + wired_bytes + compressed_bytes;
        if (used_bytes > total_ram) {
            used_bytes = total_ram;
        }
        uint64_t available_bytes = (total_ram > used_bytes) ? (total_ram - used_bytes) : free_bytes;

        out_mem->app_ram_bytes = app_bytes;
        out_mem->wired_ram_bytes = wired_bytes;
        out_mem->compressed_ram_bytes = compressed_bytes;
        out_mem->cached_files_bytes = cached_bytes;
        out_mem->free_ram_bytes = free_bytes;
        out_mem->used_ram_bytes = used_bytes;
        out_mem->available_ram_bytes = available_bytes;
        out_mem->swapins_bytes_total = (uint64_t)vm_stat.swapins * ps;
        out_mem->swapouts_bytes_total = (uint64_t)vm_stat.swapouts * ps;
    }

    struct xsw_usage swap_usage;
    memset(&swap_usage, 0, sizeof(swap_usage));
    size_t swap_len = sizeof(swap_usage);
    if (sysctlbyname("vm.swapusage", &swap_usage, &swap_len, NULL, 0) == 0) {
        out_mem->swap_total_bytes = swap_usage.xsu_total;
        out_mem->swap_used_bytes = swap_usage.xsu_used;
        out_mem->swap_free_bytes = swap_usage.xsu_avail;
        out_mem->swap_encrypted = swap_usage.xsu_encrypted ? 1 : 0;
    }

    int pressure = 1;
    size_t pressure_len = sizeof(pressure);
    if (sysctlbyname("kern.memorystatus_vm_pressure_level", &pressure, &pressure_len, NULL, 0) == 0) {
        out_mem->pressure_level = (int32_t)pressure;
    } else {
        /* Fallback pressure heuristic if sysctl is unavailable */
        double avail_ratio = (total_ram > 0)
            ? ((double)out_mem->available_ram_bytes / (double)total_ram)
            : 1.0;
        if (avail_ratio < 0.08) {
            out_mem->pressure_level = 4;
        } else if (avail_ratio < 0.18) {
            out_mem->pressure_level = 2;
        } else {
            out_mem->pressure_level = 1;
        }
    }

    return 0;
}

int mmr_list_processes(mmr_raw_proc_t *out_procs, int max_procs) {
    if (!out_procs || max_procs <= 0) {
        return -1;
    }

    int estimated_bytes = proc_listpids(PROC_ALL_PIDS, 0, NULL, 0);
    if (estimated_bytes <= 0) {
        return -1;
    }

    size_t alloc_bytes = (size_t)estimated_bytes + 256 * sizeof(pid_t);
    pid_t *pids = (pid_t *)calloc(1, alloc_bytes);
    if (!pids) {
        return -1;
    }

    int actual_bytes = proc_listpids(PROC_ALL_PIDS, 0, pids, (int)alloc_bytes);
    if (actual_bytes <= 0) {
        free(pids);
        return -1;
    }

    int pid_count = actual_bytes / (int)sizeof(pid_t);
    int written = 0;

    for (int i = 0; i < pid_count && written < max_procs; i++) {
        pid_t pid = pids[i];
        if (pid <= 0) {
            continue;
        }

        struct proc_bsdinfo bsd;
        memset(&bsd, 0, sizeof(bsd));
        int ret = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, PROC_PIDTBSDINFO_SIZE);
        if (ret != PROC_PIDTBSDINFO_SIZE) {
            continue;
        }
        /* Skip zombie processes */
        if (bsd.pbi_status == SZOMB) {
            continue;
        }

        mmr_raw_proc_t *entry = &out_procs[written];
        memset(entry, 0, sizeof(*entry));
        entry->pid = (int32_t)bsd.pbi_pid;
        entry->ppid = (int32_t)bsd.pbi_ppid;
        entry->uid = (uint32_t)bsd.pbi_uid;
        entry->is_stopped = (bsd.pbi_status == SSTOP) ? 1 : 0;

        const char *raw_name = (bsd.pbi_name[0] != '\0') ? bsd.pbi_name : bsd.pbi_comm;
        snprintf(entry->name, sizeof(entry->name), "%s", raw_name);

        char pathbuf[PROC_PIDPATHINFO_MAXSIZE];
        memset(pathbuf, 0, sizeof(pathbuf));
        if (proc_pidpath(pid, pathbuf, sizeof(pathbuf)) > 0) {
            snprintf(entry->exec_path, sizeof(entry->exec_path), "%s", pathbuf);
            /* If pbi_name was truncated to 16 chars, extract full basename from exec_path */
            if (strlen(entry->name) <= 15) {
                const char *slash = strrchr(pathbuf, '/');
                if (slash && slash[1] != '\0') {
                    snprintf(entry->name, sizeof(entry->name), "%s", slash + 1);
                }
            }
        }

        struct rusage_info_v4 ri;
        memset(&ri, 0, sizeof(ri));
        if (proc_pid_rusage(pid, RUSAGE_INFO_V4, (rusage_info_t *)&ri) == 0) {
            entry->phys_footprint_bytes = ri.ri_phys_footprint;
            entry->resident_bytes = ri.ri_resident_size;
            entry->cpu_time_ns = mmr_mach_ticks_to_ns(ri.ri_user_time + ri.ri_system_time);
        } else {
            struct proc_taskinfo ti;
            memset(&ti, 0, sizeof(ti));
            if (proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &ti, PROC_PIDTASKINFO_SIZE) == PROC_PIDTASKINFO_SIZE) {
                entry->resident_bytes = ti.pti_resident_size;
                entry->phys_footprint_bytes = ti.pti_resident_size;
                entry->cpu_time_ns = mmr_mach_ticks_to_ns(ti.pti_total_user + ti.pti_total_system);
            }
        }

        written++;
    }

    free(pids);
    return written;
}

#else /* Non-Apple fallback (Linux /proc for cross-platform C verification) */

#include <ctype.h>
#include <dirent.h>

int mmr_get_system_memory(mmr_system_memory_t *out_mem) {
    if (!out_mem) {
        return -1;
    }
    memset(out_mem, 0, sizeof(*out_mem));
    out_mem->page_size_bytes = (uint32_t)sysconf(_SC_PAGESIZE);

    FILE *f = fopen("/proc/meminfo", "r");
    if (!f) {
        return -1;
    }

    uint64_t mem_total_kb = 0, mem_free_kb = 0, mem_avail_kb = 0;
    uint64_t buffers_kb = 0, cached_kb = 0, swap_total_kb = 0, swap_free_kb = 0;
    char line[256];
    while (fgets(line, sizeof(line), f)) {
        uint64_t val = 0;
        if (sscanf(line, "MemTotal: %llu kB", (unsigned long long *)&val) == 1) mem_total_kb = val;
        else if (sscanf(line, "MemFree: %llu kB", (unsigned long long *)&val) == 1) mem_free_kb = val;
        else if (sscanf(line, "MemAvailable: %llu kB", (unsigned long long *)&val) == 1) mem_avail_kb = val;
        else if (sscanf(line, "Buffers: %llu kB", (unsigned long long *)&val) == 1) buffers_kb = val;
        else if (sscanf(line, "Cached: %llu kB", (unsigned long long *)&val) == 1) cached_kb = val;
        else if (sscanf(line, "SwapTotal: %llu kB", (unsigned long long *)&val) == 1) swap_total_kb = val;
        else if (sscanf(line, "SwapFree: %llu kB", (unsigned long long *)&val) == 1) swap_free_kb = val;
    }
    fclose(f);

    out_mem->total_ram_bytes = mem_total_kb * 1024ULL;
    out_mem->free_ram_bytes = mem_free_kb * 1024ULL;
    out_mem->available_ram_bytes = mem_avail_kb * 1024ULL;
    out_mem->cached_files_bytes = (buffers_kb + cached_kb) * 1024ULL;
    out_mem->used_ram_bytes = (mem_total_kb > mem_avail_kb) ? (mem_total_kb - mem_avail_kb) * 1024ULL : 0ULL;
    out_mem->app_ram_bytes = out_mem->used_ram_bytes;
    out_mem->swap_total_bytes = swap_total_kb * 1024ULL;
    out_mem->swap_free_bytes = swap_free_kb * 1024ULL;
    out_mem->swap_used_bytes = (swap_total_kb > swap_free_kb) ? (swap_total_kb - swap_free_kb) * 1024ULL : 0ULL;
    out_mem->pressure_level = 1;
    return 0;
}

int mmr_list_processes(mmr_raw_proc_t *out_procs, int max_procs) {
    if (!out_procs || max_procs <= 0) {
        return -1;
    }
    DIR *d = opendir("/proc");
    if (!d) {
        return -1;
    }

    int written = 0;
    struct dirent *de;
    while ((de = readdir(d)) != NULL && written < max_procs) {
        if (!isdigit((unsigned char)de->d_name[0])) {
            continue;
        }
        int pid = atoi(de->d_name);
        if (pid <= 0) {
            continue;
        }

        char status_path[128];
        snprintf(status_path, sizeof(status_path), "/proc/%d/status", pid);
        FILE *sf = fopen(status_path, "r");
        if (!sf) {
            continue;
        }

        mmr_raw_proc_t *entry = &out_procs[written];
        memset(entry, 0, sizeof(*entry));
        entry->pid = pid;

        char line[256];
        uint64_t rss_kb = 0, swap_kb = 0;
        while (fgets(line, sizeof(line), sf)) {
            if (strncmp(line, "Name:\t", 6) == 0) {
                size_t l = strlen(line + 6);
                while (l > 0 && (line[6 + l - 1] == '\n' || line[6 + l - 1] == '\r')) l--;
                snprintf(entry->name, sizeof(entry->name), "%.*s", (int)l, line + 6);
            } else if (strncmp(line, "State:\t", 7) == 0) {
                if (line[7] == 'T') entry->is_stopped = 1;
            } else if (sscanf(line, "PPid: %d", &entry->ppid) == 1) {
            } else if (sscanf(line, "Uid: %u", &entry->uid) == 1) {
            } else if (sscanf(line, "VmRSS: %llu kB", (unsigned long long *)&rss_kb) == 1) {
            } else if (sscanf(line, "VmSwap: %llu kB", (unsigned long long *)&swap_kb) == 1) {
            }
        }
        fclose(sf);

        entry->resident_bytes = rss_kb * 1024ULL;
        entry->phys_footprint_bytes = (rss_kb + swap_kb) * 1024ULL;

        char exe_link[128];
        snprintf(exe_link, sizeof(exe_link), "/proc/%d/exe", pid);
        ssize_t r = readlink(exe_link, entry->exec_path, sizeof(entry->exec_path) - 1);
        if (r > 0) {
            entry->exec_path[r] = '\0';
        }

        written++;
    }
    closedir(d);
    return written;
}

#endif /* __APPLE__ */

int mmr_send_signal(int32_t pid, int32_t sig) {
    if (pid <= 1) {
        return EPERM;
    }
    if (kill((pid_t)pid, (int)sig) == 0) {
        return 0;
    }
    return errno;
}

uint32_t mmr_current_uid(void) {
    return (uint32_t)getuid();
}

int32_t mmr_current_pid(void) {
    return (int32_t)getpid();
}
