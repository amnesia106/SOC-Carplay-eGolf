/* SPDX-License-Identifier: GPL-3.0-or-later */
#include "evsoc_core.h"

#include <stdio.h>
#include <string.h>

/* Example e-Golf values; these are deliberately visible and editable in one place.
 * They are not calibrated against a real DC charge session. */
static const uint32_t k_charge_w[11] = {
    40000, 40000, 40000, 40000, 40000, 38000, 35000, 30000, 22000, 12000, 4000
};
static const double k_ewph_shape[21] = {
    0.0, 0.04737, 0.09539, 0.14666, 0.19598, 0.24270, 0.29332,
    0.34199, 0.39131, 0.44192, 0.49124, 0.53991, 0.58923, 0.64114,
    0.68851, 0.74173, 0.79104, 0.84296, 0.89228, 0.94419, 1.0
};
static const double k_cons_wh_per_m[10] = {
    0.22, 0.18, 0.19, 0.21, 0.17, 0.17, 0.18, 0.20, 0.22, 0.26
};

uint16_t evsoc_rd16(const uint8_t *p) {
    return (uint16_t)(((uint16_t)p[0] << 8) | p[1]);
}

uint32_t evsoc_rd32(const uint8_t *p) {
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
           ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}

static void wr16(uint8_t *p, uint16_t v) {
    p[0] = (uint8_t)(v >> 8);
    p[1] = (uint8_t)v;
}

static void wr32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v >> 24);
    p[1] = (uint8_t)(v >> 16);
    p[2] = (uint8_t)(v >> 8);
    p[3] = (uint8_t)v;
}

typedef struct {
    uint8_t *p;
    size_t n;
    size_t cap;
    int bad;
} wbuf;

static uint8_t *wreserve(wbuf *w, size_t k) {
    uint8_t *r;
    if (w->bad || k > w->cap - w->n) {
        w->bad = 1;
        return NULL;
    }
    r = w->p + w->n;
    w->n += k;
    return r;
}

static void put_hdr(wbuf *w, uint16_t id, size_t datalen) {
    uint8_t *h;
    if (datalen > 0xFFFBu) {
        w->bad = 1;
        return;
    }
    h = wreserve(w, 4);
    if (!h) return;
    wr16(h, (uint16_t)(4 + datalen));
    wr16(h + 2, id);
}

static void put_none(wbuf *w, uint16_t id) {
    put_hdr(w, id, 0);
}

static void put_u8(wbuf *w, uint16_t id, uint8_t v) {
    uint8_t *d;
    put_hdr(w, id, 1);
    d = wreserve(w, 1);
    if (d) d[0] = v;
}

static void put_u16(wbuf *w, uint16_t id, uint16_t v) {
    uint8_t *d;
    put_hdr(w, id, 2);
    d = wreserve(w, 2);
    if (d) wr16(d, v);
}

static void put_u32(wbuf *w, uint16_t id, uint32_t v) {
    uint8_t *d;
    put_hdr(w, id, 4);
    d = wreserve(w, 4);
    if (d) wr32(d, v);
}

static void put_bytes(wbuf *w, const uint8_t *p, size_t n) {
    uint8_t *d = wreserve(w, n);
    if (d) memcpy(d, p, n);
}

/* UTF-8 string with the trailing NUL that iAP2 uses. */
static void put_str(wbuf *w, uint16_t id, const char *s) {
    size_t k;
    if (!s) {
        w->bad = 1;
        return;
    }
    k = strlen(s) + 1;
    if (k > 0xFFFBu) {
        w->bad = 1;
        return;
    }
    put_hdr(w, id, k);
    put_bytes(w, (const uint8_t *)s, k);
}

void evsoc_state_default(evsoc_state *st) {
    if (!st) return;
    memset(st, 0, sizeof(*st));
    st->soc_pct = 77;
    st->max_wh = 32000;
    st->min_wh = 0;
    st->current_wh = 0;       /* derive 24640 Wh */
    st->range_km = 168;
    st->full_range_km = 0;    /* derive 218 km */
    st->low_range_warning = 0;
    st->charging = 0;
    evsoc_build_charging_json(st->charging_json, sizeof(st->charging_json), st->max_wh);
    evsoc_build_consumption_json(st->consumption_json, sizeof(st->consumption_json));
}

size_t evsoc_build_charging_json(char *out, size_t cap, uint32_t max_wh) {
    size_t n = 0;
    uint32_t step, i;
    int r;
    if (!out || cap == 0 || max_wh < 10000 || max_wh > 200000) return 0;
    step = max_wh / 10u;
    r = snprintf(out, cap,
        "{\"model_id\":12582922,\"vehicle_parameters\":{\"vehicle_energy_axis_wh\":[");
    if (r < 0 || (size_t)r >= cap) return 0;
    n = (size_t)r;
    for (i = 0; i <= 10; i++) {
        r = snprintf(out + n, cap - n, "%s%u", i ? "," : "", step * i);
        if (r < 0 || (size_t)r >= cap - n) return 0;
        n += (size_t)r;
    }
    r = snprintf(out + n, cap - n, "],\"vehicle_charge_axis_w\":[");
    if (r < 0 || (size_t)r >= cap - n) return 0;
    n += (size_t)r;
    for (i = 0; i <= 10; i++) {
        r = snprintf(out + n, cap - n, "%s%u", i ? "," : "", k_charge_w[i]);
        if (r < 0 || (size_t)r >= cap - n) return 0;
        n += (size_t)r;
    }
    r = snprintf(out + n, cap - n, "],\"energy_w_per_h\":[");
    if (r < 0 || (size_t)r >= cap - n) return 0;
    n += (size_t)r;
    for (i = 0; i < 21; i++) {
        uint32_t v = (uint32_t)(k_ewph_shape[i] * (double)max_wh + 0.5);
        r = snprintf(out + n, cap - n, "%s%u", i ? "," : "", v);
        if (r < 0 || (size_t)r >= cap - n) return 0;
        n += (size_t)r;
    }
    r = snprintf(out + n, cap - n, "],\"efficiency_factor\":0.95}}");
    if (r < 0 || (size_t)r >= cap - n) return 0;
    return n + (size_t)r;
}

size_t evsoc_build_consumption_json(char *out, size_t cap) {
    size_t n = 0;
    int r;
    unsigned i;
    if (!out || cap == 0) return 0;
    r = snprintf(out, cap,
        "{\"model_id\":12582921,\"vehicle_parameters\":{\"vehicle_auxiliary_power_w\":500.0,"
        "\"vehicle_consumption_values_wh_per_m\":[");
    if (r < 0 || (size_t)r >= cap) return 0;
    n = (size_t)r;
    for (i = 0; i < 10; i++) {
        r = snprintf(out + n, cap - n, "%s%.4f", i ? "," : "", k_cons_wh_per_m[i]);
        if (r < 0 || (size_t)r >= cap - n) return 0;
        n += (size_t)r;
    }
    r = snprintf(out + n, cap - n,
        "],\"vehicle_altitude_gain_consumption_wh_per_m\":7.96,"
        "\"vehicle_altitude_loss_consumption_wh_per_m\":5.37}}");
    if (r < 0 || (size_t)r >= cap - n) return 0;
    return n + (size_t)r;
}

static uint32_t derived_current_wh(const evsoc_state *st) {
    if (st->current_wh != 0) return st->current_wh;
    return (uint32_t)(((uint64_t)st->max_wh * (uint32_t)st->soc_pct) / 100u);
}

static uint16_t derived_full_range_km(const evsoc_state *st) {
    uint32_t full;
    if (st->full_range_km != 0) return st->full_range_km;
    if (st->soc_pct <= 0) return 0;
    full = ((uint32_t)st->range_km * 100u + (uint32_t)st->soc_pct / 2u) / (uint32_t)st->soc_pct;
    if (full > 1999u) full = 1999u;
    return (uint16_t)full;
}

static uint8_t derived_warning(const evsoc_state *st) {
    if (st->low_range_warning) return 1;
    return (uint8_t)(st->range_km < EVSOC_STATUS_WARN_KM || st->soc_pct <= 10);
}

int evsoc_state_valid(const evsoc_state *st) {
    uint32_t cur;
    if (!st) return 0;
    if (st->soc_pct < 0 || st->soc_pct > 100) return 0;
    if (st->max_wh < 1000 || st->max_wh > 400000) return 0;
    if (st->min_wh > st->max_wh) return 0;
    if (st->current_wh != 0) {
        cur = st->current_wh;
        if (cur < st->min_wh || cur > st->max_wh) return 0;
    }
    if (st->range_km > 1999 || st->full_range_km > 1999) return 0;
    if (!st->charging_json[0] || !st->consumption_json[0]) return 0;
    if (strlen(st->charging_json) + 1 > 1500 || strlen(st->consumption_json) + 1 > 1000) return 0;
    return 1;
}

size_t evsoc_build_vehicle_info_inner(uint8_t *out, size_t cap, const evsoc_vehicle *veh) {
    wbuf w;
    const char *name;
    if (!out || !veh) return 0;
    name = veh->name && veh->name[0] ? veh->name : "e-Golf";
    w.p = out; w.n = 0; w.cap = cap; w.bad = 0;

    /* Parameter 20: VehicleInformationComponent (inner sub-TLVs), iAP2 layout:
     * 0x0001 Name, 0x0002 EngineType(s), 0x0006 DisplayName,
     * 0x0008 MapsDisplayName, 0x000B SupportedChargingConnectors (repeated:
     * 1 = CCS2, 4 = Type 2/Mennekes), 0x000D PowerCCS2 (W),
     * 0x0010 PowerMennekes/Type 2 (W). */
    put_u16(&w, 0x0000, EVSOC_CID_VEHICLE_INFO);
    put_str(&w, EVSOC_INFO_NAME, name);
    put_u8 (&w, EVSOC_INFO_ENGINE, veh->engine);
    put_str(&w, EVSOC_INFO_DISPLAY_NAME, name);
    put_str(&w, EVSOC_INFO_MAPS_NAME, name);
    put_u8 (&w, EVSOC_INFO_CONNECTORS, veh->dc_connector);
    put_u8 (&w, EVSOC_INFO_CONNECTORS, veh->ac_connector);
    put_u32(&w, EVSOC_INFO_POWER_CCS2, veh->dc_max_w);
    put_u32(&w, EVSOC_INFO_POWER_TYPE2, veh->ac_max_w);
    if (w.bad) return 0;
    return w.n;
}

size_t evsoc_build_vehicle_status_inner(uint8_t *out, size_t cap) {
    wbuf w;
    if (!out) return 0;
    w.p = out; w.n = 0; w.cap = cap; w.bad = 0;

    /* Parameter 21: VehicleStatusComponent (inner sub-TLVs). Only standard
     * presence flags: 3 Range, 6 RangeWarning, 11 RangeElectric,
     * 15 RangeWarningElectric, 21 ElectricChargeInfo (covers 0xA101 fields
     * 21..28), 30 MaxRangeElectric. */
    put_u16(&w, 0x0000, EVSOC_CID_VEHICLE_STATUS);
    put_str(&w, 0x0001, "VehicleStatusComponent");
    put_none(&w, 0x0003); /* Range */
    put_none(&w, 0x0006); /* RangeWarning */
    put_none(&w, 0x000B); /* RangeElectric */
    put_none(&w, 0x000F); /* RangeWarningElectric */
    put_none(&w, 0x0015); /* ElectricChargeInfo */
    put_none(&w, 0x001E); /* MaxRangeElectric */
    if (w.bad) return 0;
    return w.n;
}

size_t evsoc_build_vehicle_components(uint8_t *out, size_t cap, const evsoc_vehicle *veh) {
    wbuf w;
    uint8_t tmp[512];
    size_t n;
    if (!out || !veh) return 0;
    w.p = out; w.n = 0; w.cap = cap; w.bad = 0;

    n = evsoc_build_vehicle_info_inner(tmp, sizeof(tmp), veh);
    if (!n) return 0;
    put_hdr(&w, EVSOC_ID_VEHICLE_INFO, n);
    put_bytes(&w, tmp, n);

    n = evsoc_build_vehicle_status_inner(tmp, sizeof(tmp));
    if (!n) return 0;
    put_hdr(&w, EVSOC_ID_VEHICLE_STATUS, n);
    put_bytes(&w, tmp, n);

    if (w.bad) return 0;
    return w.n;
}

size_t evsoc_build_status_update(uint8_t *out, size_t cap, const evsoc_state *st) {
    wbuf w;
    uint8_t *h;
    uint32_t cur;
    uint16_t full;
    uint8_t warn;
    if (!out || !st || !evsoc_state_valid(st)) return 0;
    cur = derived_current_wh(st);
    full = derived_full_range_km(st);
    warn = derived_warning(st);
    w.p = out; w.n = 0; w.cap = cap; w.bad = 0;
    h = wreserve(&w, 6);
    if (!h) return 0;
    h[0] = 0x40; h[1] = 0x40; h[4] = 0xA1; h[5] = 0x01;

    put_u16(&w, 0x0003, st->range_km);
    put_u8 (&w, 0x0006, warn);
    put_u16(&w, 0x000B, st->range_km);
    put_u8 (&w, 0x000F, warn);
    put_u32(&w, 0x0015, st->min_wh);
    put_u32(&w, 0x0016, cur);
    put_u32(&w, 0x0017, st->max_wh);
    put_u32(&w, 0x0018, (uint32_t)st->soc_pct * 1000u);
    put_str(&w, 0x001A, st->charging_json);
    put_str(&w, 0x001B, st->consumption_json);
    put_u16(&w, 0x001E, full);

    if (w.bad || w.n > 0xFFFFu) return 0;
    wr16(out + 2, (uint16_t)w.n);
    return w.n;
}

unsigned evsoc_parse_start_payload(const uint8_t *payload, size_t len) {
    size_t off = 0;
    unsigned mask = 0;
    if (!payload) return 0;
    while (off + 4 <= len) {
        uint16_t plen = evsoc_rd16(payload + off);
        uint16_t id = evsoc_rd16(payload + off + 2);
        if (plen < 4 || off + plen > len) break;
        switch (id) {
        case 3:  mask |= 1u << 0; break;
        case 6:  mask |= 1u << 1; break;
        case 11: mask |= 1u << 2; break;
        case 15: mask |= 1u << 3; break;
        case 21: mask |= 1u << 4; break;
        case 22: mask |= 1u << 5; break;
        case 23: mask |= 1u << 6; break;
        case 24: mask |= 1u << 7; break;
        case 26: mask |= 1u << 8; break;
        case 27: mask |= 1u << 9; break;
        case 30: mask |= 1u << 10; break;
        default: break;
        }
        off += plen;
    }
    return mask;
}

unsigned evsoc_parse_start_message(const uint8_t *msg, size_t len) {
    if (!msg || len < 6 || msg[0] != 0x40 || msg[1] != 0x40) return 0;
    if (evsoc_rd16(msg + 2) != len || msg[4] != 0xA1 || msg[5] != 0x00) return 0;
    return evsoc_parse_start_payload(msg + 6, len - 6);
}

int evsoc_next_tlv(const uint8_t *msg, size_t len, size_t *off, uint16_t *id,
                   const uint8_t **data, size_t *dlen) {
    size_t o;
    uint16_t plen;
    if (!msg || !off || !id || !data || !dlen) return 0;
    o = *off;
    if (o + 4 > len) return 0;
    plen = evsoc_rd16(msg + o);
    if (plen < 4 || o + plen > len) return 0;
    *id = evsoc_rd16(msg + o + 2);
    *data = msg + o + 4;
    *dlen = (size_t)plen - 4u;
    *off = o + plen;
    return 1;
}
