/* SPDX-License-Identifier: GPL-3.0-or-later
 *
 * SmartDongle (V851SE / sdDongle firmware 202508121739CA) phone-facing EV
 * iAP2 IdentificationInformation (0x1D01) rewrite, loaded as an additional
 * LD_PRELOAD module after the existing native111.so (AID second-screen hook).
 *
 * Mechanism:
 *   - libSdCarplay.so sends every outgoing iAP2 message through its PLT for
 *     iAP2LinkQueueSendData (GOT slot 0x6e2e4, pinned firmware MD5
 *     28a49180b19fcc71eddd01b895314a5b).
 *   - This module patches only that GOT slot (like native111.so patched its
 *     own slots) after validating that the slot still points at the real
 *     iAP2LinkQueueSendData. No file on disk and no code page is modified.
 *   - Any outgoing 0x1D01 from libSdCarplay is the accessory Identify sent to
 *     the iPhone. It is rewritten in a temporary buffer with the e-Golf EV
 *     VehicleInformation/VehicleStatus components and 0xA100..0xA102 lists;
 *     everything else is passed through unchanged.
 *   - 0xA101 SoC/range live data is not touched at all; it continues to come
 *     from the MIB2 hook through the dongle's existing bridge.
 *   - Fail-open: if anything is malformed or the hook cannot validate its
 *     target, the original message is sent unchanged.
 *   - Kill switch: /mnt/UDISK/hook/evident.off (checked per Identify) or
 *     EVIDENT=0 in the environment disables the rewrite without removing the
 *     module. native111.off still disables the whole preload chain via the
 *     launcher.
 */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

#include "evident_core.h"

#define SD_LIB_PATH       "libSdCarplay.so"
#define SD_ANCHOR_SYMBOL  "AirplayClientSendCmdSetupScreen"
#define SD_SEND_SYMBOL    "iAP2LinkQueueSendData"
/* GOT slot of iAP2LinkQueueSendData in pinned libSdCarplay.so (R_ARM_JUMP_SLOT). */
#define SD_SEND_GOT_OFF   0x6e2e4u
#define SD_EXPECTED_MD5   "28a49180b19fcc71eddd01b895314a5b"

#define EVIDENT_OFF_FILE  "/mnt/UDISK/hook/evident.off"
#define LOG_PATH          "/mnt/UDISK/hook/evident.log"
#define LOG_MAX           131072L

/* Newer musl headers rename dlsym() to __dlsym_time64. The dongle's older
 * musl has no time64 ABI, so bind the original symbol name explicitly. */
extern void *dlsym_plain(void *__restrict, const char *__restrict) __asm__("dlsym");

typedef int (*send_fn)(void *link, const void *buf, uint32_t len,
                       uint32_t session, uintptr_t a5, uintptr_t a6);

static send_fn g_real_send;
static volatile int g_hook_active;
static volatile unsigned long g_rewrite_count;

static void evlog(const char *fmt, ...) {
    char b[320], line[352];
    va_list ap;
    int n, fd;
    va_start(ap, fmt);
    vsnprintf(b, sizeof b, fmt, ap);
    va_end(ap);
    n = snprintf(line, sizeof line, "evident: %s\n", b);
    if (n <= 0) return;
    if (n > (int)sizeof line - 1) n = (int)sizeof line - 1;
    fd = open(LOG_PATH, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0600);
    if (fd < 0) return;
    {
        off_t end = lseek(fd, 0, SEEK_END);
        if (end > LOG_MAX) {
            close(fd);
            unlink(LOG_PATH ".1");
            rename(LOG_PATH, LOG_PATH ".1");
            fd = open(LOG_PATH, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0600);
            if (fd < 0) return;
        }
    }
    (void)!write(fd, line, (size_t)n);
    close(fd);
}

static int rewrite_disabled(void) {
    const char *e = getenv("EVIDENT");
    if (e && e[0] == '0') return 1;
    return access(EVIDENT_OFF_FILE, F_OK) == 0;
}

/* Replacement called via libSdCarplay's patched GOT slot. Must keep the exact
 * six-argument ABI of iAP2LinkQueueSendData (r0..r3 + two stack args). */
static int ev_send_hook(void *link, const void *buf, uint32_t len,
                        uint32_t session, uintptr_t a5, uintptr_t a6) {
    const uint8_t *in = (const uint8_t *)buf;
    send_fn real = g_real_send;
    if (!real) return -1;
    if (in && len >= 6u && len <= 4096u &&
        in[0] == 0x40 && in[1] == 0x40 &&
        in[4] == 0x1D && in[5] == 0x01 &&
        !rewrite_disabled()) {
        uint8_t tmp[4096];
        ev_rewrite_stats st;
        size_t n = ev_rewrite_identify(in, len, tmp, sizeof tmp, &st);
        if (n) {
            int rc;
            unsigned long cnt = ++g_rewrite_count;
            /* Keep logging bounded but visible for each session start. */
            if (cnt <= 40u || (cnt % 50u) == 0u) {
                evlog("identify rewritten #%lu pid=%d in=%u out=%u "
                      "removed20=%u removed21=%u add6=%d add7=%d ins6=%d ins7=%d",
                      cnt, (int)getpid(), (unsigned)len, (unsigned)n,
                      st.removed_info, st.removed_status,
                      st.added_sent, st.added_recv,
                      st.inserted_sent_list, st.inserted_recv_list);
            }
            rc = real(link, tmp, (uint32_t)n, session, a5, a6);
            return rc;
        }
    }
    return real(link, buf, len, session, a5, a6);
}

static int install_got_hook(void) {
    void *h, *anchor, *expected;
    Dl_info di;
    uintptr_t base;
    void **slot;
    uintptr_t page;
    if (g_hook_active) return 1;
    h = dlopen(SD_LIB_PATH, RTLD_NOLOAD | RTLD_NOW);
    if (!h) return 0; /* not inside sdDongle (e.g. loader probe in /bin/sh) */
    anchor = dlsym_plain(h, SD_ANCHOR_SYMBOL);
    expected = dlsym_plain(h, SD_SEND_SYMBOL);
    if (!anchor || !expected || !dladdr(anchor, &di) || !di.dli_fbase) {
        dlclose(h);
        return 0;
    }
    base = (uintptr_t)di.dli_fbase;
    slot = (void **)(base + (uintptr_t)SD_SEND_GOT_OFF);
    if (*slot == (void *)ev_send_hook) {
        g_hook_active = 1;
        dlclose(h);
        return 1;
    }
    if (*slot != expected) {
        evlog("GOT mismatch at 0x%lx: slot=%p expected=%p; no hook installed",
              (unsigned long)(base + SD_SEND_GOT_OFF), (void *)*slot, expected);
        dlclose(h);
        return 0;
    }
    page = (uintptr_t)slot & ~(uintptr_t)4095;
    if (mprotect((void *)page, 4096, PROT_READ | PROT_WRITE) != 0) {
        evlog("mprotect failed at 0x%lx", (unsigned long)page);
        dlclose(h);
        return 0;
    }
    g_real_send = (send_fn)expected;
    *slot = (void *)ev_send_hook;
    g_hook_active = 1;
    dlclose(h);
    evlog("GOT hook installed lib=%s base=0x%lx slot=0x%lx fn=0x%lx pid=%d",
          SD_LIB_PATH, (unsigned long)base,
          (unsigned long)(base + SD_SEND_GOT_OFF), (unsigned long)expected,
          (int)getpid());
    return 1;
}

__attribute__((constructor)) static void evident_init(void) {
    /* Never fail the process if anything is unexpected. */
    (void)install_got_hook();
}
