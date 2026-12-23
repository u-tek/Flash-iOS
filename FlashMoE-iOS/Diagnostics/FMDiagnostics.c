/*
 * FMDiagnostics.c — see FMDiagnostics.h
 */

#include "FMDiagnostics.h"

#include <dlfcn.h>
#include <errno.h>
#include <execinfo.h>
#include <signal.h>
#include <fcntl.h>
#include <limits.h>
#include <libkern/OSByteOrder.h>
#include <mach-o/dyld.h>
#include <mach-o/fat.h>
#include <mach-o/loader.h>
#include <mach/mach.h>
#include <os/proc.h>
#include <pthread.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

// ---------------------------------------------------------------------------
// Memory
// ---------------------------------------------------------------------------

#define FM_HAS_FIELD(count, type, field) \
    ((size_t)(count) * sizeof(natural_t) >= offsetof(type, field) + sizeof(((type *)0)->field))

void fm_memory_snapshot(FMMemorySnapshot *out) {
    memset(out, 0, sizeof(*out));
    task_vm_info_data_t vmi;
    memset(&vmi, 0, sizeof(vmi));
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&vmi, &count) == KERN_SUCCESS) {
        out->resident_size = vmi.resident_size;
        out->virtual_size = vmi.virtual_size;
        if (FM_HAS_FIELD(count, task_vm_info_data_t, phys_footprint))
            out->phys_footprint = vmi.phys_footprint;
        if (FM_HAS_FIELD(count, task_vm_info_data_t, max_address)) {
            out->min_address = vmi.min_address;
            out->max_address = vmi.max_address;
        }
        if (FM_HAS_FIELD(count, task_vm_info_data_t, ledger_phys_footprint_peak) &&
            vmi.ledger_phys_footprint_peak > 0)
            out->phys_footprint_peak = (uint64_t)vmi.ledger_phys_footprint_peak;
        if (FM_HAS_FIELD(count, task_vm_info_data_t, limit_bytes_remaining))
            out->limit_remaining = vmi.limit_bytes_remaining;
    }
    out->available = (uint64_t)os_proc_available_memory();

    vm_statistics64_data_t vs;
    memset(&vs, 0, sizeof(vs));
    mach_msg_type_number_t n = HOST_VM_INFO64_COUNT;
    static mach_port_t host;
    if (!host) host = mach_host_self();
    if (host_statistics64(host, HOST_VM_INFO64, (host_info64_t)&vs, &n) == KERN_SUCCESS) {
        uint64_t page = vm_kernel_page_size;
        out->sys_free = (uint64_t)vs.free_count * page;
        out->sys_reclaimable = (uint64_t)vs.external_page_count * page;
        out->sys_compressed = (uint64_t)vs.compressor_page_count * page;
        out->sys_wired = (uint64_t)vs.wire_count * page;
    }
}

// ---------------------------------------------------------------------------
// Code signature → entitlements
// ---------------------------------------------------------------------------

static uint32_t be32(const uint8_t *p) {
    uint32_t v;
    memcpy(&v, p, 4);
    return OSSwapBigToHostInt32(v);
}

static void set_err(char *err, size_t cap, const char *fmt, ...) {
    if (!err || cap == 0) return;
    va_list ap;
    va_start(ap, fmt);
    vsnprintf(err, cap, fmt, ap);
    va_end(ap);
}

static int read_exact(int fd, void *buf, size_t n, off_t off) {
    uint8_t *p = buf;
    size_t done = 0;
    while (done < n) {
        ssize_t r = pread(fd, p + done, n - done, off + (off_t)done);
        if (r < 0) { if (errno == EINTR) continue; return -1; }
        if (r == 0) return -1;
        done += (size_t)r;
    }
    return 0;
}

// Finds the arm64 slice offset in a (possibly fat) Mach-O. Returns -1 on failure.
static long long find_arm64_slice(int fd) {
    uint8_t hdr[8];
    if (read_exact(fd, hdr, sizeof(hdr), 0) != 0) return -1;
    uint32_t magic_be = be32(hdr);
    if (magic_be == FAT_MAGIC || magic_be == FAT_MAGIC_64) {
        uint32_t n = be32(hdr + 4);
        int is64 = (magic_be == FAT_MAGIC_64);
        size_t esz = is64 ? sizeof(struct fat_arch_64) : sizeof(struct fat_arch);
        for (uint32_t i = 0; i < n && i < 16; i++) {
            uint8_t e[32];
            if (read_exact(fd, e, esz, 8 + (off_t)(i * esz)) != 0) return -1;
            int32_t cputype = (int32_t)be32(e);
            if (cputype == CPU_TYPE_ARM64) {
                if (is64) {
                    uint64_t off;
                    memcpy(&off, e + 8, 8);
                    return (long long)OSSwapBigToHostInt64(off);
                }
                return (long long)be32(e + 8);
            }
        }
        return -1;
    }
    return 0;  // thin binary
}

long fm_copy_signed_entitlements(char *buf, size_t cap,
                                 char *signer, size_t signer_cap,
                                 char *team_id, size_t team_cap,
                                 char *err, size_t err_cap) {
    if (buf && cap) buf[0] = 0;
    if (signer && signer_cap) signer[0] = 0;
    if (team_id && team_cap) team_id[0] = 0;
    if (err && err_cap) err[0] = 0;

    char path[PATH_MAX];
    uint32_t psize = sizeof(path);
    if (_NSGetExecutablePath(path, &psize) != 0) {
        set_err(err, err_cap, "executable path too long");
        return -1;
    }
    int fd = open(path, O_RDONLY);
    if (fd < 0) {
        set_err(err, err_cap, "open(%s): %s", path, strerror(errno));
        return -1;
    }

    long result = -1;
    uint8_t *cmds = NULL, *sig = NULL;

    long long base = find_arm64_slice(fd);
    if (base < 0) { set_err(err, err_cap, "no arm64 slice"); goto done; }

    struct mach_header_64 mh;
    if (read_exact(fd, &mh, sizeof(mh), (off_t)base) != 0 || mh.magic != MH_MAGIC_64) {
        set_err(err, err_cap, "not a 64-bit Mach-O");
        goto done;
    }
    if (mh.sizeofcmds == 0 || mh.sizeofcmds > (16u << 20)) {
        set_err(err, err_cap, "bad sizeofcmds");
        goto done;
    }
    cmds = malloc(mh.sizeofcmds);
    if (!cmds || read_exact(fd, cmds, mh.sizeofcmds, (off_t)base + (off_t)sizeof(mh)) != 0) {
        set_err(err, err_cap, "cannot read load commands");
        goto done;
    }

    uint32_t sig_off = 0, sig_size = 0;
    for (uint32_t i = 0, pos = 0; i < mh.ncmds && pos + sizeof(struct load_command) <= mh.sizeofcmds; i++) {
        struct load_command lc;
        memcpy(&lc, cmds + pos, sizeof(lc));
        if (lc.cmdsize < sizeof(lc) || pos + lc.cmdsize > mh.sizeofcmds) break;
        if (lc.cmd == LC_CODE_SIGNATURE && lc.cmdsize >= sizeof(struct linkedit_data_command)) {
            struct linkedit_data_command ld;
            memcpy(&ld, cmds + pos, sizeof(ld));
            sig_off = ld.dataoff;
            sig_size = ld.datasize;
        }
        pos += lc.cmdsize;
    }
    if (sig_size == 0) {
        set_err(err, err_cap, "binary is not code-signed (no LC_CODE_SIGNATURE)");
        goto done;
    }
    if (sig_size > (64u << 20)) sig_size = 64u << 20;
    sig = malloc(sig_size);
    if (!sig || read_exact(fd, sig, sig_size, (off_t)base + (off_t)sig_off) != 0) {
        set_err(err, err_cap, "cannot read code signature");
        goto done;
    }
    if (sig_size < 12 || be32(sig) != 0xfade0cc0u) {
        set_err(err, err_cap, "unexpected signature magic 0x%08x", sig_size >= 4 ? be32(sig) : 0);
        goto done;
    }
    uint32_t count = be32(sig + 8);
    result = 0;
    for (uint32_t i = 0; i < count && 12 + (size_t)i * 8 + 8 <= sig_size; i++) {
        uint32_t type = be32(sig + 12 + i * 8);
        uint32_t off = be32(sig + 12 + i * 8 + 4);
        if (off + 8 > sig_size) continue;
        uint32_t magic = be32(sig + off);
        uint32_t len = be32(sig + off + 4);
        if (len < 8 || off + len > sig_size) continue;

        if (type == 0 && magic == 0xfade0c02u && len >= 52) {
            // CodeDirectory: pull the team identifier (version >= 0x20200)
            const uint8_t *cd = sig + off;
            uint32_t version = be32(cd + 8);
            uint32_t team_off = (version >= 0x20200) ? be32(cd + 48) : 0;
            if (team_off && team_off < len && team_id && team_cap) {
                snprintf(team_id, team_cap, "%.*s", (int)(len - team_off), (const char *)cd + team_off);
            }
        } else if (type == 5 && magic == 0xfade7171u) {
            size_t n = len - 8;
            if (buf && cap) {
                if (n >= cap) n = cap - 1;
                memcpy(buf, sig + off + 8, n);
                buf[n] = 0;
            }
            result = (long)(len - 8);
        } else if (type == 0x10000 && magic == 0xfade0b01u && signer && signer_cap) {
            // CMS blob: identify the leaf certificate class by its common name.
            static const char *names[] = {
                "Apple iPhone OS Application Signing",  // App Store / TestFlight (Apple re-signed)
                "Apple Distribution",                   // ad hoc / pre-upload distribution
                "iPhone Distribution",
                "Apple Development",                    // development
                "iPhone Developer",
            };
            const uint8_t *blob = sig + off + 8;
            size_t blen = len - 8;
            for (size_t k = 0; k < sizeof(names) / sizeof(names[0]) && !signer[0]; k++) {
                size_t nl = strlen(names[k]);
                for (size_t j = 0; j + nl <= blen; j++) {
                    if (memcmp(blob + j, names[k], nl) == 0) {
                        snprintf(signer, signer_cap, "%s", names[k]);
                        break;
                    }
                }
            }
            if (!signer[0] && blen == 0) snprintf(signer, signer_cap, "ad-hoc (no certificate)");
        }
    }
    if (signer && signer_cap && !signer[0]) snprintf(signer, signer_cap, "ad-hoc / unknown");

done:
    free(cmds);
    free(sig);
    close(fd);
    return result;
}

// ---------------------------------------------------------------------------
// Virtual address space probe
// ---------------------------------------------------------------------------

static void *reserve(uint64_t size) {
    void *p = mmap(NULL, (size_t)size, PROT_NONE, MAP_ANON | MAP_PRIVATE, -1, 0);
    return p == MAP_FAILED ? NULL : p;
}

void fm_vm_probe(FMVMProbe *out, uint64_t cap_bytes) {
    memset(out, 0, sizeof(*out));
    const uint64_t GiB = 1ull << 30;
    if (cap_bytes < GiB) cap_bytes = GiB;

    // Largest single reservation: halve from the cap, then walk back up in 1 GiB steps.
    uint64_t best = 0;
    for (uint64_t sz = cap_bytes; sz >= (256ull << 20); sz /= 2) {
        void *p = reserve(sz);
        if (p) { munmap(p, (size_t)sz); best = sz; break; }
    }
    if (best >= GiB) {
        for (uint64_t sz = best + GiB; sz <= cap_bytes && sz < best * 2; sz += GiB) {
            void *p = reserve(sz);
            if (!p) break;
            munmap(p, (size_t)sz);
            best = sz;
        }
    }
    out->largest_single = best;

    // Total reservable in 1 GiB chunks.
    enum { MAX_CHUNKS = 1024 };
    void **chunks = calloc(MAX_CHUNKS, sizeof(void *));
    if (!chunks) return;
    int n = 0;
    uint64_t total = 0;
    while (n < MAX_CHUNKS && total + GiB <= cap_bytes) {
        void *p = reserve(GiB);
        if (!p) break;
        chunks[n++] = p;
        total += GiB;
    }
    for (int i = 0; i < n; i++) munmap(chunks[i], (size_t)GiB);
    free(chunks);
    out->total_reserved = total;
    out->chunks = n;
}

// ---------------------------------------------------------------------------
// stdout/stderr capture
// ---------------------------------------------------------------------------

static int g_orig_stderr = -1;
static int g_log_fd = -1;
static pthread_mutex_t g_log_lock = PTHREAD_MUTEX_INITIALIZER;
static const off_t kMaxLogBytes = 8 << 20;

static void log_write_raw(const char *buf, size_t n) {
    pthread_mutex_lock(&g_log_lock);
    if (g_log_fd >= 0) {
        off_t pos = lseek(g_log_fd, 0, SEEK_END);
        if (pos > kMaxLogBytes) {
            // Keep the file bounded; the newest output matters most.
            ftruncate(g_log_fd, 0);
            const char *note = "[log truncated at 8 MB]\n";
            write(g_log_fd, note, strlen(note));
        }
        write(g_log_fd, buf, n);
    }
    pthread_mutex_unlock(&g_log_lock);
}

static void *log_reader(void *arg) {
    int rfd = (int)(intptr_t)arg;
    char buf[8192];
    for (;;) {
        ssize_t n = read(rfd, buf, sizeof(buf));
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) break;
        if (g_orig_stderr >= 0) write(g_orig_stderr, buf, (size_t)n);
        log_write_raw(buf, (size_t)n);
    }
    return NULL;
}

// MARK: - crash capture

static int g_pipe_rd = -1;
static struct sigaction g_prev_actions[NSIG];

static void crash_write(const char *s) { if (g_log_fd >= 0 && s) write(g_log_fd, s, strlen(s)); }

static void crash_write_hex(uintptr_t v) {
    char buf[20]; int i = 19; buf[i] = 0;
    do { buf[--i] = "0123456789abcdef"[v & 0xF]; v >>= 4; } while (v && i > 2);
    buf[--i] = 'x'; buf[--i] = '0';
    crash_write(buf + i);
}

static void crash_write_dec(int v) {
    char buf[12]; int i = 11; buf[i] = 0;
    if (v < 0) v = -v;
    do { buf[--i] = (char)('0' + v % 10); v /= 10; } while (v && i > 0);
    crash_write(buf + i);
}

static const char *crash_signal_name(int sig) {
    switch (sig) {
    case SIGTRAP: return "SIGTRAP (a Swift runtime error: force unwrap, index out of range, fatalError)";
    case SIGABRT: return "SIGABRT (abort: an uncaught exception or failed assertion)";
    case SIGSEGV: return "SIGSEGV (bad memory access)";
    case SIGBUS: return "SIGBUS (bad memory access)";
    case SIGILL: return "SIGILL (illegal instruction)";
    case SIGFPE: return "SIGFPE (arithmetic error)";
    default: return "signal";
    }
}

/// On a crash: drain stderr's last words (Swift prints "Fatal error: ..." just before it
/// traps), then the signal and the call stack as image + offset, which the build's dSYM
/// turns into function names. Only async-signal-safe calls, then the default crash.
static void crash_handler(int sig, siginfo_t *info, void *uc) {
    (void)uc;
    if (g_pipe_rd >= 0) {
        int fl = fcntl(g_pipe_rd, F_GETFL);
        fcntl(g_pipe_rd, F_SETFL, fl | O_NONBLOCK);
        char buf[4096]; ssize_t n;
        while ((n = read(g_pipe_rd, buf, sizeof(buf))) > 0) write(g_log_fd, buf, (size_t)n);
    }
    crash_write("\n=== CRASH: ");
    crash_write(crash_signal_name(sig));
    crash_write(" signal "); crash_write_dec(sig);
    crash_write(" at "); crash_write_hex((uintptr_t)(info ? info->si_addr : 0));
    crash_write(" ===\n");
    void *frames[48];
    int count = backtrace(frames, 48);
    for (int i = 0; i < count; i++) {
        Dl_info d;
        crash_write_dec(i); crash_write(" ");
        if (dladdr(frames[i], &d) && d.dli_fname) {
            const char *base = strrchr(d.dli_fname, '/');
            crash_write(base ? base + 1 : d.dli_fname);
            crash_write(" +");
            crash_write_hex((uintptr_t)frames[i] - (uintptr_t)d.dli_fbase);
            if (d.dli_sname) { crash_write(" "); crash_write(d.dli_sname); }
        } else {
            crash_write_hex((uintptr_t)frames[i]);
        }
        crash_write("\n");
    }
    crash_write("=== end of crash ===\n");
    sigaction(sig, &g_prev_actions[sig], NULL);
    raise(sig);
}

void fm_crash_capture_start(void) {
    static int installed = 0;
    if (installed) return;
    installed = 1;
    // its own stack, so a stack overflow can still be written down
    stack_t ss;
    ss.ss_size = 64 * 1024;
    ss.ss_sp = malloc(ss.ss_size);
    ss.ss_flags = 0;
    if (ss.ss_sp) sigaltstack(&ss, NULL);
    int sigs[] = { SIGTRAP, SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGFPE };
    for (size_t i = 0; i < sizeof(sigs) / sizeof(sigs[0]); i++) {
        struct sigaction sa;
        memset(&sa, 0, sizeof(sa));
        sa.sa_sigaction = crash_handler;
        sa.sa_flags = SA_SIGINFO | SA_ONSTACK;
        sigemptyset(&sa.sa_mask);
        sigaction(sigs[i], &sa, &g_prev_actions[sigs[i]]);
    }
}

int fm_log_capture_start(const char *log_path) {
    if (g_orig_stderr >= 0) return 0;
    int fds[2];
    if (pipe(fds) != 0) return -1;
    g_log_fd = open(log_path, O_WRONLY | O_CREAT | O_APPEND, 0644);
    g_orig_stderr = dup(STDERR_FILENO);
    fflush(stdout);
    fflush(stderr);
    dup2(fds[1], STDERR_FILENO);
    dup2(fds[1], STDOUT_FILENO);
    close(fds[1]);
    setvbuf(stderr, NULL, _IONBF, 0);
    setvbuf(stdout, NULL, _IOLBF, 0);

    pthread_t th;
    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
    g_pipe_rd = fds[0];
    int rc = pthread_create(&th, &attr, log_reader, (void *)(intptr_t)fds[0]);
    pthread_attr_destroy(&attr);
    return rc == 0 ? 0 : -1;
}

void fm_log_line(const char *line) {
    struct timeval tv;
    gettimeofday(&tv, NULL);
    struct tm tm;
    localtime_r(&tv.tv_sec, &tm);
    char ts[32];
    strftime(ts, sizeof(ts), "%H:%M:%S", &tm);
    char out[2048];
    int n = snprintf(out, sizeof(out), "%s.%03d %s\n", ts, (int)(tv.tv_usec / 1000), line ? line : "");
    if (n < 0) return;
    if ((size_t)n >= sizeof(out)) n = (int)sizeof(out) - 1;
    if (g_orig_stderr >= 0) write(g_orig_stderr, out, (size_t)n);
    log_write_raw(out, (size_t)n);
}
