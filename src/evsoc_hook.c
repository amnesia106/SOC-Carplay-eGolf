/* SPDX-License-Identifier: GPL-3.0-or-later
 * MU1367 cable-path EV status preload hook (LD_PRELOAD in mm-ipod).
 *
 * It does NOT replace ipod-drvr-iap2.so, iap2.cfg, lsd.sh or any CarPlay Maps file.
 * It validates the exact CarPlay Maps patched driver (SHA-256 0ca39135...),
 * replaces only the two stock identification builders for VehicleInformation
 * (0x14) and VehicleStatus (0x15) with EV-aware builders, listens (read-only)
 * for 0xA100/0xA102 on the verified RX callsite, and sends 0xA101 with the
 * static values from /mnt/app/evsoc/ev.conf while the link/subscription is active.
 *
 * Why the two builder slots are replaced rather than appended:
 * the stock ident_info_funcs table already has 0x14/0x15 entries, but they return 0
 * while ctx+0xa4 bit 0x800 is clear (CarPlay Maps cfg has [vehicle] disabled).
 * Replacing those two pointers advertises EV components exactly once; the three
 * message IDs 0xA100/0xA101/0xA102 are advertised by the driver's own
 * ident_info_sendmsgs/recvmsgs from the [ident] lines in /mnt/app/evsoc/iap2.cfg.
 *
 * This file has only been host-audited (-DEVSOC_HOST_AUDIT) and not yet run on QNX/car.
 */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#include "evsoc_core.h"
#include "evsoc_engine.h"
#include "evsoc_live.h"
#include "mu1367_patched_offsets.h"
#include "sha256.h"

#ifdef EVSOC_HOST_AUDIT
#define EVSOC_LOG_PATH  "/tmp/evsoc-host-audit.log"
#define EVSOC_CONF_PATH "/tmp/evsoc.conf"
#define EVSOC_LIVE_PATH "/tmp/evsoc-host-audit.live"
#else
#define EVSOC_LOG_PATH  "/dev/shmem/evsoc.log"
#define EVSOC_CONF_PATH "/mnt/app/evsoc/ev.conf"
#define EVSOC_LIVE_PATH "/dev/shmem/evsoc.live"
#endif
#define EVSOC_DISABLE_PATH "/mnt/app/evsoc/disable"

typedef void *(*dlopen_fn)(const char *, int);
typedef int (*builder_fn)(void *, void *);
typedef int (*addblob_fn)(void *, void *, uint16_t, const void *, size_t);
typedef void *(*pop_fn)(void *);
typedef int (*push_fn)(void *, void *);
typedef int (*send_fn)(void *, void *, uint16_t);
typedef void *(*memcpy_fn)(void *, const void *, size_t);

static builder_fn g_orig_vehinfo;
static builder_fn g_orig_vehstatus;
static addblob_fn g_addblob;
static pop_fn g_pop;
static push_fn g_push;
static send_fn g_send;
static uint8_t *g_base;
static volatile int g_installed;
static volatile int g_rx_armed;
static volatile int g_thread_started;
static void *g_ctx;

static pthread_mutex_t g_lock = PTHREAD_MUTEX_INITIALIZER;
static evsoc_engine g_engine;
static evsoc_vehicle g_veh = { "e-Golf", EVSOC_ENGINE_ELECTRIC, EVSOC_CONNECTOR_CCS2,
                                EVSOC_CONNECTOR_TYPE2, 40000, 7200 };

static memcpy_fn g_real_memcpy;
static volatile int g_resolving_memcpy;
static unsigned long g_rx_calls;
static unsigned long g_rx_bad;

static uint64_t now_ms(void) {
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) return 0;
    return (uint64_t)ts.tv_sec * 1000u + (uint64_t)ts.tv_nsec / 1000000u;
}

static void evlog(const char *s) {
    FILE *f = fopen(EVSOC_LOG_PATH, "a");
    if (f) {
        fprintf(f, "evsoc: %s\n", s);
        fclose(f);
    }
}

static void evlog_int(const char *what, unsigned long v) {
    FILE *f = fopen(EVSOC_LOG_PATH, "a");
    if (f) {
        fprintf(f, "evsoc: %s=%lu\n", what, v);
        fclose(f);
    }
}

static int parse_long(const char *s, long *out) {
    char *end = NULL;
    long v;
    if (!s || !*s) return 0;
    v = strtol(s, &end, 10);
    if (end == s) return 0;
    *out = v;
    return 1;
}

static void load_conf(void) {
    evsoc_state st;
    FILE *f;
    int have_conf;
    unsigned interval_s = 10;
    evsoc_state_default(&st);
    f = fopen(EVSOC_CONF_PATH, "r");
    have_conf = (f != NULL);
    if (f) {
        char line[256];
        while (fgets(line, sizeof(line), f)) {
            char *eq = strchr(line, '=');
            char *key = line, *val, *p;
            long v;
            if (line[0] == '#' || !eq) continue;
            *eq = 0;
            val = eq + 1;
            p = val + strlen(val);
            while (p > val && (p[-1] == '\n' || p[-1] == '\r' || p[-1] == ' ' || p[-1] == '\t')) *--p = 0;
            while (*key == ' ' || *key == '\t') key++;
            if (strcmp(key, "soc") == 0 && parse_long(val, &v)) st.soc_pct = (int)v;
            else if (strcmp(key, "max_wh") == 0 && parse_long(val, &v)) st.max_wh = (uint32_t)v;
            else if (strcmp(key, "min_wh") == 0 && parse_long(val, &v)) st.min_wh = (uint32_t)v;
            else if (strcmp(key, "current_wh") == 0 && parse_long(val, &v)) st.current_wh = (uint32_t)v;
            else if (strcmp(key, "range_km") == 0 && parse_long(val, &v)) st.range_km = (uint16_t)v;
            else if (strcmp(key, "full_range_km") == 0 && parse_long(val, &v)) st.full_range_km = (uint16_t)v;
            else if (strcmp(key, "low_range_warning") == 0 && parse_long(val, &v)) st.low_range_warning = (uint8_t)(v != 0);
            else if (strcmp(key, "charging") == 0 && parse_long(val, &v)) st.charging = (uint8_t)(v != 0);
            else if (strcmp(key, "interval_s") == 0 && parse_long(val, &v) && v >= 5 && v <= 120) interval_s = (unsigned)v;
            else if (strcmp(key, "name") == 0 && val[0]) {
                static char name_buf[64];
                snprintf(name_buf, sizeof(name_buf), "%s", val);
                g_veh.name = name_buf;
            }
            else if (strcmp(key, "dc_max_w") == 0 && parse_long(val, &v)) g_veh.dc_max_w = (uint32_t)v;
            else if (strcmp(key, "ac_max_w") == 0 && parse_long(val, &v)) g_veh.ac_max_w = (uint32_t)v;
        }
        fclose(f);
    }
    /* Rebuild contracts from max_wh unless a live-data feed overrides them. */
    if (!evsoc_build_charging_json(st.charging_json, sizeof(st.charging_json), st.max_wh) ||
        !evsoc_build_consumption_json(st.consumption_json, sizeof(st.consumption_json)) ||
        !evsoc_state_valid(&st)) {
        evlog("config_invalid_using_defaults");
        evsoc_state_default(&st);
    }
    evsoc_engine_init(&g_engine, &st, interval_s * 1000u);
    evlog(have_conf ? "config_loaded" : "config_missing_defaults");
    evlog_int("soc", (unsigned long)st.soc_pct);
    evlog_int("range_km", st.range_km);
}

static void capture_ctx(void *ctx) {
    if (!ctx || g_ctx) return;
    pthread_mutex_lock(&g_lock);
    if (!g_ctx) {
        g_ctx = ctx;
        evlog("driver_ctx_captured");
    }
    pthread_mutex_unlock(&g_lock);
}

/* ident_info_funcs[0x14]: VehicleInformationComponent. Returns 1 on success,
 * 0 on failure, matching the stock builder convention (only -1 aborts Identify). */
static int vehinfo_builder(void *ctx, void *pkt) {
    uint8_t inner[256];
    size_t n;
    int rc;
    if (!ctx || !pkt || !g_addblob) return 0;
    capture_ctx(ctx);
    n = evsoc_build_vehicle_info_inner(inner, sizeof(inner), &g_veh);
    if (!n) {
        evlog("vehinfo_build_failed");
        return 0;
    }
    rc = g_addblob(ctx, pkt, EVSOC_ID_VEHICLE_INFO, inner, n);
    if (rc != 0) {
        evlog_int("vehinfo_add_rc", (unsigned long)(long)rc);
        return 0;
    }
    evlog("vehinfo_component_added");
    return 1;
}

/* ident_info_funcs[0x15]: VehicleStatusComponent (EV fields advertised). */
static int vehstatus_builder(void *ctx, void *pkt) {
    uint8_t inner[256];
    size_t n;
    int rc;
    if (!ctx || !pkt || !g_addblob) return 0;
    capture_ctx(ctx);
    n = evsoc_build_vehicle_status_inner(inner, sizeof(inner));
    if (!n) {
        evlog("vehstatus_build_failed");
        return 0;
    }
    rc = g_addblob(ctx, pkt, EVSOC_ID_VEHICLE_STATUS, inner, n);
    if (rc != 0) {
        evlog_int("vehstatus_add_rc", (unsigned long)(long)rc);
        return 0;
    }
    evlog("vehstatus_component_added");
    return 1;
}

/* Same prerequisites as the stock vehicle sender: link ready + 0xA100 active. */
static int ctx_ready(const void *ctx) {
    const uint8_t *c = (const uint8_t *)ctx;
    uint32_t link = *(const volatile uint32_t *)(c + EVSOC_CTX_LINK_FLAGS);
    uint32_t subs = *(const volatile uint32_t *)(c + EVSOC_CTX_VEHICLE_SUBS);
    return (link & EVSOC_LINK_READY_BIT) != 0 &&
           (subs & EVSOC_VEHICLE_SUBSCRIBED_BIT) != 0;
}

static void send_status(void *ctx, const uint8_t *msg, size_t n) {
    void *pkt;
    size_t off = 6, dl;
    uint16_t id;
    const uint8_t *d;
    int bad = 0, sent = -1;
    if (!ctx || !g_pop || !g_push || !g_addblob || !g_send) return;
    /* Re-check right before touching the driver's packet/link helpers. */
    if (!ctx_ready(ctx) || access(EVSOC_DISABLE_PATH, F_OK) == 0) return;
    pkt = g_pop(ctx);
    if (!pkt) {
        evlog("packet_pop_failed");
        return;
    }
    while (evsoc_next_tlv(msg, n, &off, &id, &d, &dl)) {
        if (g_addblob(ctx, pkt, id, d, dl) != 0) {
            bad = 1;
            break;
        }
    }
    if (!bad && off == n) sent = g_send(ctx, pkt, EVSOC_MSG_STATUS_UPDATE);
    if (g_push(ctx, pkt) != 0) evlog("packet_push_failed");
    evlog_int("0xA101_send_rc", (unsigned long)(long)sent);
}

static void handle_rx_frame(const uint8_t *d, size_t n) {
    const uint8_t *m;
    uint16_t len, id;
    unsigned mask;
    uint64_t now;
    if (!g_rx_armed || !d || n < 15 || n > 65535u) return;
    g_rx_calls++;
    /* Raw link packet: FF 5A + 7 bytes, then 40 40 LL LL MM MM ... */
    if (d[0] != 0xFF || d[1] != 0x5A) {
        g_rx_bad++;
        return;
    }
    m = d + 9;
    if (m[0] != 0x40 || m[1] != 0x40) {
        g_rx_bad++;
        return;
    }
    len = evsoc_rd16(m + 2);
    if (len < 6 || (size_t)len > n - 9) {
        g_rx_bad++;
        return;
    }
    id = evsoc_rd16(m + 4);
    now = now_ms();
    if (id == EVSOC_MSG_STATUS_START) {
        mask = evsoc_parse_start_payload(m + 6, (size_t)len - 6);
        pthread_mutex_lock(&g_lock);
        evsoc_engine_on_start(&g_engine, m + 6, (size_t)len - 6, now);
        pthread_mutex_unlock(&g_lock);
        evlog_int("0xA100_received_mask", mask);
    } else if (id == EVSOC_MSG_STATUS_STOP) {
        pthread_mutex_lock(&g_lock);
        evsoc_engine_on_stop(&g_engine);
        pthread_mutex_unlock(&g_lock);
        evlog("0xA102_received");
    } else if (id == 0x1D02) {
        evlog("identification_accepted");
    } else if (id == 0x1D03) {
        evlog("identification_rejected");
    }
}

static void *copy_fallback(void *out, const void *in, size_t n) {
    volatile unsigned char *d = (volatile unsigned char *)out;
    const volatile unsigned char *s = (const volatile unsigned char *)in;
    size_t i;
    for (i = 0; i < n; i++) d[i] = s[i];
    return out;
}

/* Interpose memcpy only to observe the verified RX callsite inside the driver. */
#undef memcpy
void *memcpy(void *dst, const void *src, size_t n) {
    uintptr_t caller = (uintptr_t)__builtin_return_address(0);
    memcpy_fn fn;
    void *ret;
    if (!g_real_memcpy && !g_resolving_memcpy) {
        g_resolving_memcpy = 1;
        g_real_memcpy = (memcpy_fn)dlsym(RTLD_NEXT, "memcpy");
        g_resolving_memcpy = 0;
    }
    fn = g_real_memcpy;
    ret = fn ? fn(dst, src, n) : copy_fallback(dst, src, n);
    if (g_rx_armed && g_base &&
        (caller & ~(uintptr_t)1) == (uintptr_t)(g_base + EVSOC_RX_MEMCPY_RA)) {
        handle_rx_frame((const uint8_t *)dst, n);
    }
    return ret;
}

static void *sender_thread(void *arg) {
    static int last_soc = -999, last_range = -999, last_full = -999;
    static uint64_t live_last_ts = 0, live_last_change = 0;
    (void)arg;
    while (g_installed) {
        void *ctx;
        uint64_t now = now_ms();
        int due;
        size_t n = 0;
        uint8_t msg[2048];
        int log_live = 0, l_soc = 0, l_range = 0, l_full = 0;

        pthread_mutex_lock(&g_lock);
        ctx = g_ctx;
        /* Prefer the live values from the HMI (EvSocFeed.jar); the Java feed
         * refreshes ts every 2 s. If the file is missing, invalid or its
         * heartbeat stopped for > 15 s, keep the last/static state. */
        {
            evsoc_live live;
            if (evsoc_live_read(EVSOC_LIVE_PATH, &live) &&
                evsoc_live_fresh(live.ts_ms, now, &live_last_ts, &live_last_change, 15000u) &&
                evsoc_live_apply(&g_engine.state, &live)) {
                if (g_engine.state.soc_pct != last_soc ||
                    g_engine.state.range_km != last_range ||
                    g_engine.state.full_range_km != last_full) {
                    last_soc = g_engine.state.soc_pct;
                    last_range = g_engine.state.range_km;
                    last_full = g_engine.state.full_range_km;
                    l_soc = last_soc;
                    l_range = last_range;
                    l_full = last_full;
                    log_live = 1;
                }
            }
        }
        due = ctx && evsoc_engine_due(&g_engine, now) &&
              access(EVSOC_DISABLE_PATH, F_OK) != 0;
        if (due && ctx_ready(ctx)) {
            n = evsoc_engine_poll(&g_engine, msg, sizeof(msg), now);
        }
        pthread_mutex_unlock(&g_lock);

        if (log_live) {
            evlog("live_values_applied");
            evlog_int("live_soc", (unsigned long)l_soc);
            evlog_int("live_range_km", (unsigned long)l_range);
            evlog_int("live_full_range_km", (unsigned long)l_full);
        }
        if (n && ctx) send_status(ctx, msg, n);

        {
            struct timespec ts;
            ts.tv_sec = 0;
            ts.tv_nsec = 200000000L; /* 200 ms */
            nanosleep(&ts, NULL);
        }
    }
    return NULL;
}

static int sha_equals_expected(const char *path) {
    uint8_t got[32];
    static const char hex[] = "0123456789abcdef";
    char hexbuf[65];
    int i;
    if (evsoc_sha256_file(path, got) != 0) return 0;
    for (i = 0; i < 32; i++) {
        hexbuf[i * 2] = hex[got[i] >> 4];
        hexbuf[i * 2 + 1] = hex[got[i] & 15];
    }
    hexbuf[64] = 0;
    if (strcmp(hexbuf, EVSOC_DRIVER_SHA256) != 0) {
        evlog("driver_sha256_mismatch_passive");
        return 0;
    }
    return 1;
}

static void install_inner(void *handle, const char *path) {
    void *sym1, *sym2;
    uint8_t *b;
    builder_fn *slot14, *slot15;
    Dl_info image;
    const char *loaded_path;
    const char *tail;
    pthread_t tid;

    if (g_installed) return;
    if (access(EVSOC_DISABLE_PATH, F_OK) == 0) {
        evlog("disable_switch_present_passive");
        return;
    }
    sym1 = dlsym(handle, "ipod_module");
    sym2 = dlsym(handle, "packet_addparam_blob");
    if (!sym1 || !sym2 || (uintptr_t)sym1 < EVSOC_IPOD_MODULE ||
        (uintptr_t)sym2 < EVSOC_ADDPARAM_BLOB) {
        evlog("driver_symbols_missing_passive");
        return;
    }
    b = (uint8_t *)((uintptr_t)sym1 - EVSOC_IPOD_MODULE);
    if ((uintptr_t)sym2 != (uintptr_t)(b + EVSOC_ADDPARAM_BLOB)) {
        evlog("driver_base_mismatch_passive");
        return;
    }
    if (dladdr(sym1, &image) == 0 || !image.dli_fname || image.dli_fbase != (void *)b) {
        evlog("driver_dladdr_failed_passive");
        return;
    }
    loaded_path = image.dli_fname;
    if (loaded_path[0] != '/') {
        if (!path || path[0] != '/') return;
        loaded_path = path;
    }
    tail = strrchr(loaded_path, '/');
    if (!tail || strcmp(tail + 1, "ipod-drvr-iap2.so") != 0) {
        evlog("driver_name_mismatch_passive");
        return;
    }
    if (!sha_equals_expected(loaded_path)) return;

    /* Validate every slot we depend on before the first write. */
    slot14 = (builder_fn *)(b + EVSOC_IDENT_VEHINFO_BUILDER);
    slot15 = (builder_fn *)(b + EVSOC_IDENT_VEHSTATUS_BUILDER);
    if (*(uint32_t *)(b + EVSOC_IDENT_VEHINFO_ID) != 0x14 ||
        *slot14 != (builder_fn)(b + EVSOC_VEHINFO_BUILDER) ||
        *(uint32_t *)(b + EVSOC_IDENT_VEHSTATUS_ID) != 0x15 ||
        *slot15 != (builder_fn)(b + EVSOC_VEHSTATUS_BUILDER)) {
        evlog("vehicle_ident_table_mismatch_passive");
        return;
    }
    /* Table sanity: untouched stock entries and callbacks. */
    if (*(uint32_t *)(b + EVSOC_IDENT_GPS_ID) != 0x16 ||
        *(void **)(b + EVSOC_IDENT_GPS_BUILDER) != (void *)(b + EVSOC_GPS_BUILDER) ||
        *(void **)(b + EVSOC_IAP2_MSG_SLOT) != (void *)(b + EVSOC_IAP2_MSG) ||
        *(void **)(b + EVSOC_IAP2_CLOSE_SLOT) != (void *)(b + EVSOC_IAP2_CLOSE) ||
        *(uint32_t *)(b + EVSOC_GROUP52_SLOT) != 0 ||
        *(uint32_t *)(b + EVSOC_GROUP52_SLOT + 4) != 0 ||
        *(uint32_t *)(b + EVSOC_GROUP52_SLOT + 8) != 0) {
        evlog("driver_table_mismatch_passive");
        return;
    }

    g_orig_vehinfo = *slot14;
    g_orig_vehstatus = *slot15;
    g_addblob = (addblob_fn)sym2;
    g_pop = (pop_fn)(b + EVSOC_SENDLIST_POP);
    g_push = (push_fn)(b + EVSOC_SENDLIST_PUSH);
    g_send = (send_fn)(b + EVSOC_LINK_SEND_MESSAGE);
    g_base = b;

    load_conf();
    __sync_synchronize();
    *slot14 = vehinfo_builder;
    if (*slot14 != vehinfo_builder) {
        *slot14 = g_orig_vehinfo;
        evlog("vehinfo_builder_write_failed_rolled_back");
        return;
    }
    *slot15 = vehstatus_builder;
    if (*slot15 != vehstatus_builder) {
        *slot15 = g_orig_vehstatus;
        *slot14 = g_orig_vehinfo;
        __sync_synchronize();
        evlog("vehstatus_builder_write_failed_rolled_back");
        return;
    }
    __sync_synchronize();
    g_installed = 1;
    g_rx_armed = 1;
    if (pthread_create(&tid, NULL, sender_thread, NULL) == 0) {
        pthread_detach(tid);
        g_thread_started = 1;
    }
    evlog("installed_driver_verified_ev_builders_armed");
    evlog_int("ev_rx_ra", (unsigned long)EVSOC_RX_MEMCPY_RA);
}

static pthread_mutex_t g_install_lock = PTHREAD_MUTEX_INITIALIZER;

static void install(void *handle, const char *path) {
    pthread_mutex_lock(&g_install_lock);
    if (!g_installed) install_inner(handle, path);
    pthread_mutex_unlock(&g_install_lock);
}

void *dlopen(const char *path, int mode) {
    static dlopen_fn real_dlopen;
    void *h;
    if (!real_dlopen) real_dlopen = (dlopen_fn)dlsym(RTLD_NEXT, "dlopen");
    if (!real_dlopen) return NULL;
    h = real_dlopen(path, mode);
    if (h && path && strstr(path, "ipod-drvr-iap2.so")) install(h, path);
    return h;
}
