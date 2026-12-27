/* SPDX-License-Identifier: GPL-3.0-or-later */
#include "evsoc_live.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int parse_int(const char *s, long *out) {
    char *end = NULL;
    long v;
    if (!s || !*s) return 0;
    v = strtol(s, &end, 10);
    if (end == s) return 0;
    *out = v;
    return 1;
}

static void trim(char *s) {
    size_t n = strlen(s);
    while (n > 0 && (s[n - 1] == '\n' || s[n - 1] == '\r' || s[n - 1] == ' ' || s[n - 1] == '\t')) s[--n] = '\0';
}

int evsoc_live_read(const char *path, evsoc_live *out) {
    FILE *f;
    char line[256];
    int end_seen = 0;
    evsoc_live v;

    if (!path || !out) return 0;
    memset(&v, 0, sizeof(v));
    v.charge_state = -1;
    v.charge_level = -1;
    v.plug_state = -1;
    v.residual_unit = -1;
    v.residual_state = -1;
    f = fopen(path, "r");
    if (!f) return 0;
    while (fgets(line, sizeof(line), f)) {
        char *eq, *key, *val;
        long n;
        trim(line);
        eq = strchr(line, '=');
        if (!eq) continue;
        *eq = '\0';
        key = line;
        val = eq + 1;
        while (*key == ' ' || *key == '\t') key++;
        if (strcmp(key, "soc") == 0 && parse_int(val, &n)) {
            if (n >= 0 && n <= 100) {
                v.has_soc = 1;
                v.soc_pct = (int)n;
            }
        } else if (strcmp(key, "range_km") == 0 && parse_int(val, &n)) {
            if (n >= 0 && n <= 1999) {
                v.has_range = 1;
                v.range_km = (uint16_t)n;
            }
        } else if (strcmp(key, "full_range_km") == 0 && parse_int(val, &n)) {
            if (n > 0 && n <= 1999) {
                v.has_full_range = 1;
                v.full_range_km = (uint16_t)n;
            }
        } else if (strcmp(key, "charge_state") == 0 && parse_int(val, &n)) {
            v.has_charge_state = 1;
            v.charge_state = (int)n;
        } else if (strcmp(key, "charge_level") == 0 && parse_int(val, &n)) {
            v.charge_level = (int)n;
        } else if (strcmp(key, "plug_state") == 0 && parse_int(val, &n)) {
            v.plug_state = (int)n;
        } else if (strcmp(key, "residual_value") == 0) {
            v.residual_value = (float)strtod(val, NULL);
        } else if (strcmp(key, "residual_unit") == 0 && parse_int(val, &n)) {
            v.residual_unit = (int)n;
        } else if (strcmp(key, "residual_state") == 0 && parse_int(val, &n)) {
            v.residual_state = (int)n;
        } else if (strcmp(key, "ts") == 0 && parse_int(val, &n)) {
            if (n > 0) v.ts_ms = (uint64_t)n;
        } else if (strcmp(key, "end") == 0 && parse_int(val, &n)) {
            if (n == 1) end_seen = 1;
        }
    }
    fclose(f);
    if (!end_seen) return 0;
    if (!v.has_soc && !v.has_range) return 0;
    *out = v;
    return 1;
}

int evsoc_live_fresh(uint64_t ts_ms, uint64_t now_mono_ms, uint64_t *last_ts,
                     uint64_t *last_change_ms, uint64_t max_unchanged_ms) {
    if (!last_ts || !last_change_ms || ts_ms == 0) return 0;
    if (ts_ms != *last_ts) {
        *last_ts = ts_ms;
        *last_change_ms = now_mono_ms;
        return 1;
    }
    if (now_mono_ms < *last_change_ms) return 1;
    return (now_mono_ms - *last_change_ms) <= max_unchanged_ms;
}

int evsoc_live_apply(evsoc_state *st, const evsoc_live *live) {
    evsoc_state next;
    if (!st || !live) return 0;
    next = *st;
    if (live->has_soc) next.soc_pct = live->soc_pct;
    if (live->has_range) next.range_km = live->range_km;
    /* The DSI catalogue range (e.g. 330 km) is a standardised full-charge
     * figure, not the current-condition full range. Always derive
     * full_range_km from the live range and SoC instead (110 km / 60 % -> 183). */
    next.full_range_km = 0;
    next.current_wh = 0; /* derive from SoC and the configured usable capacity */
    if (live->has_charge_state) {
        next.charging = (uint8_t)(live->charge_state == 2 || live->charge_state == 3);
    }
    if (!evsoc_state_valid(&next)) return 0;
    if (memcmp(&next, st, sizeof(next)) == 0) return 0;
    *st = next;
    return 1;
}
