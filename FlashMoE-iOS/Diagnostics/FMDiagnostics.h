/*
 * FMDiagnostics.h — low-level probes for the Diagnostics screen.
 *
 * Everything here uses public APIs only (task_info, os_proc_available_memory,
 * mmap, reading our own executable), so it is safe in TestFlight/App Store builds.
 */

#ifndef FM_DIAGNOSTICS_H
#define FM_DIAGNOSTICS_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    uint64_t phys_footprint;        // what jetsam counts against the limit
    uint64_t phys_footprint_peak;   // lifetime peak (0 if the kernel doesn't report it)
    uint64_t resident_size;
    uint64_t virtual_size;
    uint64_t available;             // os_proc_available_memory()
    uint64_t limit_remaining;       // task_vm_info.limit_bytes_remaining (0 if n/a)
    uint64_t min_address;           // task address-space bounds (0 if n/a)
    uint64_t max_address;
    uint64_t sys_free;              // the whole phone: free pages (with speculative ones)
    uint64_t sys_reclaimable;       // ... file pages it can drop
    uint64_t sys_compressed;        // ... RAM the compressor holds
    uint64_t sys_wired;             // ... RAM that can't move (GPU and Neural Engine work too)
} FMMemorySnapshot;

void fm_memory_snapshot(FMMemorySnapshot *out);

/// Writes the signal and call stack of a crash into the captured log (start the log
/// capture first). The next launch's report shows it.
void fm_crash_capture_start(void);

/// Reads the entitlements embedded in this process's own code signature
/// (LC_CODE_SIGNATURE → SuperBlob → slot 5) and copies the XML plist into buf.
/// Also identifies the signer certificate class from the CMS blob.
/// Returns the XML length (>0), 0 if the signature has no entitlements, -1 on error.
long fm_copy_signed_entitlements(char *buf, size_t cap,
                                 char *signer, size_t signer_cap,
                                 char *team_id, size_t team_cap,
                                 char *err, size_t err_cap);

typedef struct {
    uint64_t largest_single;   // largest single PROT_NONE reservation that succeeded
    uint64_t total_reserved;   // total reservable in 1 GiB chunks (up to cap)
    int chunks;
} FMVMProbe;

/// Reserves (never touches) address space to measure how much VA the process gets.
/// PROT_NONE anonymous mappings cost no physical memory. Run while the engine is idle.
void fm_vm_probe(FMVMProbe *out, uint64_t cap_bytes);

/// Redirects stdout+stderr into a pipe; a reader thread tees everything to the
/// original stderr and appends it to log_path (the file survives a jetsam kill
/// because write() data is already in the kernel). Idempotent. Returns 0 on success.
int fm_log_capture_start(const char *log_path);

/// Writes one timestamped line to the captured log (thread-safe).
void fm_log_line(const char *line);

#ifdef __cplusplus
}
#endif

#endif /* FM_DIAGNOSTICS_H */
