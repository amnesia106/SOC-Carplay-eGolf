/* SPDX-License-Identifier: GPL-3.0-or-later
 * mm-ipod launcher for the EV status layer. The stock mm-ipod is kept as
 * /mnt/app/evsoc/backup/mm-ipod.stock; this launcher only sets LD_PRELOAD and
 * redirects the config=... token inside the -d argument
 * (e.g. "-d iap2,config=/etc/mm/iap2.cfg,probe,ppsdir=...") to
 * /mnt/app/evsoc/iap2.cfg, leaving /etc/mm/iap2.cfg untouched.
 * QNX target; host-audited only (-DEVSOC_HOST_AUDIT).
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include "mu1367_stock_mmipod.h"
#include "sha256.h"

#define EVSOC_REAL_MMIPOD   "/mnt/app/evsoc/backup/mm-ipod.stock"
#define EVSOC_HOOK_LIB      "/mnt/app/evsoc/libev_mu1367.so"
#define EVSOC_CONF_TOKEN    "config=/mnt/app/evsoc/iap2.cfg"
#define EVSOC_DISABLE_PATH  "/mnt/app/evsoc/disable"

static const char *const k_old_tokens[] = {
    "config=/etc/mm/iap2.cfg",
    "config=/mnt/system/etc/mm/iap2.cfg"
};

/* Duplicate argv[i] with every known config token replaced by EVSOC_CONF_TOKEN. */
char *evsoc_rewrite_arg(const char *arg) {
    static const char token[] = EVSOC_CONF_TOKEN;
    size_t token_len = sizeof(token) - 1;
    long extra = 0;
    size_t i, out_len, pos = 0;
    char *out;

    if (!arg) return NULL;
    for (i = 0; i < sizeof(k_old_tokens) / sizeof(k_old_tokens[0]); i++) {
        size_t old_len = strlen(k_old_tokens[i]);
        const char *p = arg;
        while ((p = strstr(p, k_old_tokens[i])) != NULL) {
            extra += (long)token_len - (long)old_len;
            p += old_len;
        }
    }
    if (extra < 0 && (size_t)(-extra) > strlen(arg)) return NULL;
    out_len = (size_t)((long)strlen(arg) + extra);
    out = (char *)malloc(out_len + 1);
    if (!out) return NULL;

    /* Single left-to-right pass; longest token first is unnecessary because
     * "config=/etc/mm/iap2.cfg" is not a substring of the /mnt/system token. */
    for (i = 0; arg[i] != '\0';) {
        size_t m;
        for (m = 0; m < sizeof(k_old_tokens) / sizeof(k_old_tokens[0]); m++) {
            size_t old_len = strlen(k_old_tokens[m]);
            if (strncmp(arg + i, k_old_tokens[m], old_len) == 0) {
                memcpy(out + pos, token, token_len);
                pos += token_len;
                i += old_len;
                break;
            }
        }
        if (m == sizeof(k_old_tokens) / sizeof(k_old_tokens[0])) {
            out[pos++] = arg[i++];
        }
    }
    out[pos] = '\0';
    return out;
}

#ifndef EVSOC_LAUNCHER_TEST
static int stock_mmipod_matches(void) {
    uint8_t got[32];
    static const char hex[] = "0123456789abcdef";
    char hexbuf[65];
    int i;
    if (evsoc_sha256_file(EVSOC_REAL_MMIPOD, got) != 0) return 0;
    for (i = 0; i < 32; i++) {
        hexbuf[i * 2] = hex[got[i] >> 4];
        hexbuf[i * 2 + 1] = hex[got[i] & 15];
    }
    hexbuf[64] = '\0';
    return strcmp(hexbuf, EVSOC_STOCK_MMIPOD_SHA256) == 0;
}

static int preload_has(const char *preload, const char *lib) {
    size_t want = strlen(lib);
    const char *s = preload;
    if (!s) return 0;
    while (*s) {
        const char *end = strchr(s, ':');
        size_t len = end ? (size_t)(end - s) : strlen(s);
        if (len == want && memcmp(s, lib, want) == 0) return 1;
        if (!end) break;
        s = end + 1;
    }
    return 0;
}

static int enable_preload(void) {
    const char *old = getenv("LD_PRELOAD");
    char merged[2048];
    if (access(EVSOC_HOOK_LIB, R_OK) != 0) return 0;
    if (old && preload_has(old, EVSOC_HOOK_LIB)) return 1;
    if (!old || !*old) {
        return setenv("LD_PRELOAD", EVSOC_HOOK_LIB, 1) == 0;
    }
    if (snprintf(merged, sizeof(merged), "%s:%s", old, EVSOC_HOOK_LIB) >= (int)sizeof(merged))
        return 0;
    return setenv("LD_PRELOAD", merged, 1) == 0;
}
#endif /* EVSOC_LAUNCHER_TEST */

#ifndef EVSOC_LAUNCHER_TEST
int main(int argc, char **argv) {
    char **args;
    int enabled;
    int i;
    if (access(EVSOC_REAL_MMIPOD, X_OK) != 0) {
        fprintf(stderr, "evsoc: %s not executable\n", EVSOC_REAL_MMIPOD);
        return 127;
    }
    enabled = 0;
    if (access(EVSOC_DISABLE_PATH, F_OK) != 0) {
        if (!stock_mmipod_matches()) {
            fprintf(stderr, "evsoc: stock mm-ipod hash mismatch - passive\n");
        } else {
            enabled = enable_preload();
        }
    }

    args = (char **)calloc((size_t)argc + 2u, sizeof(char *));
    if (!args) return 127;
    args[0] = (char *)EVSOC_REAL_MMIPOD;
    for (i = 1; i < argc; i++) {
        if (enabled) {
            char *rewritten = evsoc_rewrite_arg(argv[i]);
            if (!rewritten) return 127;
            args[i] = rewritten;
        } else {
            args[i] = argv[i];
        }
    }
    args[argc] = NULL;
    execv(EVSOC_REAL_MMIPOD, args);
    perror("evsoc: execv " EVSOC_REAL_MMIPOD);
    return 127;
}
#endif /* EVSOC_LAUNCHER_TEST */
