/* SPDX-License-Identifier: GPL-3.0-or-later */
#ifndef EVSOC_ENGINE_H
#define EVSOC_ENGINE_H

#include <stddef.h>
#include <stdint.h>
#include "evsoc_core.h"

/* Subscription/interval state machine, independent of QNX and sockets. */
typedef struct {
    int          subscribed;
    int          sent_any;
    uint64_t     last_sent_ms;
    unsigned     interval_ms;
    unsigned     requested_mask;
    unsigned     sends;
    unsigned     stops;
    evsoc_state  state;
} evsoc_engine;

void evsoc_engine_init(evsoc_engine *e, const evsoc_state *st, unsigned interval_ms);

/* Feed an incoming 0xA100 StartVehicleStatusUpdates TLV payload.
 * Returns the parsed request bitmask; also marks subscribed. */
unsigned evsoc_engine_on_start(evsoc_engine *e, const uint8_t *payload, size_t len,
                               uint64_t now_ms);

/* Feed an incoming 0xA102 StopVehicleStatusUpdates. */
void evsoc_engine_on_stop(evsoc_engine *e);

/* True when a status update is due at now_ms. */
int evsoc_engine_due(const evsoc_engine *e, uint64_t now_ms);

/* Build 0xA101 when due. Updates send counters and timestamps.
 * Returns length or 0 when nothing is due or on error. */
size_t evsoc_engine_poll(evsoc_engine *e, uint8_t *out, size_t cap, uint64_t now_ms);

#endif /* EVSOC_ENGINE_H */
