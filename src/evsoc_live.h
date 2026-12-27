/* SPDX-License-Identifier: GPL-3.0-or-later
 * Live snapshot written by EvSocFeed.jar in the HMI to /dev/shmem/evsoc.live.
 * Pure C99, no OS/Java dependencies; host-tested.
 */
#ifndef EVSOC_LIVE_H
#define EVSOC_LIVE_H

#include "evsoc_core.h"

typedef struct {
    int      has_soc;
    int      soc_pct;
    int      has_range;
    uint16_t range_km;
    int      has_full_range;
    uint16_t full_range_km;
    int      has_charge_state;
    int      charge_state;
    int      charge_level;
    int      plug_state;
    float    residual_value;
    int      residual_unit;
    int      residual_state;
    uint64_t ts_ms;
} evsoc_live;

/* Parse the live snapshot at path. Returns 1 when the file is complete
 * (end=1) and has at least one usable value. Freshness is tracked separately
 * via the heartbeat ts field (the J9 clock counts ms since boot, not epoch). */
int evsoc_live_read(const char *path, evsoc_live *out);

/* The Java feed rewrites the file every 2 s and changes ts. Fresh while ts
 * changes or while the last change is not older than max_unchanged_ms
 * (monotonic hook time). */
int evsoc_live_fresh(uint64_t ts_ms, uint64_t now_mono_ms, uint64_t *last_ts,
                     uint64_t *last_change_ms, uint64_t max_unchanged_ms);

/* Apply live SoC/range/charging to a state (copy-on-write: returns 1 and
 * updates *st only when the resulting state is valid and actually changed).
 * full_range_km is always reset to 0 so the builder derives it from
 * range_km * 100 / soc_pct instead of using the DSI catalogue range. */
int evsoc_live_apply(evsoc_state *st, const evsoc_live *live);

#endif /* EVSOC_LIVE_H */
