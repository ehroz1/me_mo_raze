#ifndef CMAC_MEMORY_H
#define CMAC_MEMORY_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    uint64_t total_ram_bytes;
    uint64_t app_ram_bytes;
    uint64_t wired_ram_bytes;
    uint64_t compressed_ram_bytes;
    uint64_t cached_files_bytes;
    uint64_t free_ram_bytes;
    uint64_t available_ram_bytes;
    uint64_t used_ram_bytes;

    uint64_t swap_total_bytes;
    uint64_t swap_used_bytes;
    uint64_t swap_free_bytes;
    uint64_t swapins_bytes_total;
    uint64_t swapouts_bytes_total;
    uint32_t page_size_bytes;
    int32_t  swap_encrypted;
    int32_t  pressure_level; /* 1 = normal, 2 = warning, 4 = critical */
} mmr_system_memory_t;

typedef struct {
    int32_t  pid;
    int32_t  ppid;
    uint32_t uid;
    int32_t  is_stopped;
    uint64_t phys_footprint_bytes;
    uint64_t resident_bytes;
    uint64_t cpu_time_ns;
    char     name[256];
    char     exec_path[1024];
} mmr_raw_proc_t;

/* Populates system-wide RAM, VM Compressor, Swap, and Memory Pressure metrics. Returns 0 on success. */
int mmr_get_system_memory(mmr_system_memory_t *out_mem);

/* Lists running processes into out_procs up to max_procs. Returns count >= 0, or -1 on error. */
int mmr_list_processes(mmr_raw_proc_t *out_procs, int max_procs);

/* Sends a POSIX signal to a single PID. Returns 0 on success, errno on failure. */
int mmr_send_signal(int32_t pid, int32_t sig);

/* Current user UID */
uint32_t mmr_current_uid(void);

/* Current process PID */
int32_t mmr_current_pid(void);

#ifdef __cplusplus
}
#endif

#endif /* CMAC_MEMORY_H */
