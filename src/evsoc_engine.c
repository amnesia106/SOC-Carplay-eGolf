/* SPDX-License-Identifier: GPL-3.0-or-later */
#include "evsoc_engine.h"

#include <string.h>

void evsoc_engine_init(evsoc_engine *e, const evsoc_state *st, unsigned interval_ms) {
    if (!e) return;
    memset(e, 0, sizeof(*e));
    if (st) e->state = *st;
    e->interval_ms = interval_ms < 1000u ? 1000u : interval_ms;
}

unsigned evsoc_engine_on_start(evsoc_engine *e, const uint8_t *payload, size_t len,
                               uint64_t now_ms) {
    if (!e) return 0;
    e->requested_mask = evsoc_parse_start_payload(payload, len);
    /* A StartVehicleStatusUpdates with an empty payload is still a subscription:
     * the iPhone asks for the fields advertised in VehicleStatusComponent. */
    e->subscribed = 1;
    e->sent_any = 0;
    e->last_sent_ms = now_ms;
    return e->requested_mask;
}

void evsoc_engine_on_stop(evsoc_engine *e) {
    if (!e) return;
    e->subscribed = 0;
    e->sent_any = 0;
    e->stops++;
}

int evsoc_engine_due(const evsoc_engine *e, uint64_t now_ms) {
    if (!e || !e->subscribed) return 0;
    if (!e->sent_any) return 1;
    if (now_ms < e->last_sent_ms) return 1;
    return (now_ms - e->last_sent_ms) >= (uint64_t)e->interval_ms;
}

size_t evsoc_engine_poll(evsoc_engine *e, uint8_t *out, size_t cap, uint64_t now_ms) {
    size_t n;
    if (!e || !out || !evsoc_engine_due(e, now_ms)) return 0;
    n = evsoc_build_status_update(out, cap, &e->state);
    if (!n) return 0;
    e->sent_any = 1;
    e->last_sent_ms = now_ms;
    e->sends++;
    return n;
}
