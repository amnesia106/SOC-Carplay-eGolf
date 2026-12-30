/* SPDX-License-Identifier: GPL-3.0-or-later */
#include "evident_core.h"

#include <string.h>

static uint16_t rd16(const uint8_t *p) {
    return (uint16_t)(((uint16_t)p[0] << 8) | p[1]);
}

static void wr16(uint8_t *p, uint16_t v) {
    p[0] = (uint8_t)(v >> 8);
    p[1] = (uint8_t)v;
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

static void put_bytes(wbuf *w, const uint8_t *p, size_t n) {
    uint8_t *d = wreserve(w, n);
    if (d && n) memcpy(d, p, n);
}

/* iAP2 parameter TLV: u16 total length (including this 4-byte header),
 * u16 parameter id, then payload. */
static void put_param(wbuf *w, uint16_t id, const uint8_t *data, size_t n) {
    uint8_t *h;
    if (n > 0xFFFBu) {
        w->bad = 1;
        return;
    }
    h = wreserve(w, 4);
    if (!h) return;
    wr16(h, (uint16_t)(4u + n));
    wr16(h + 2, id);
    put_bytes(w, data, n);
}

/* Inner sub-TLV writer (same layout as evsoc_core.c). */
static void sub_hdr(wbuf *w, uint16_t id, size_t datalen) {
    uint8_t *h;
    if (datalen > 0xFFFBu) {
        w->bad = 1;
        return;
    }
    h = wreserve(w, 4);
    if (!h) return;
    wr16(h, (uint16_t)(4u + datalen));
    wr16(h + 2, id);
}

static void sub_none(wbuf *w, uint16_t id) {
    sub_hdr(w, id, 0);
}

static void sub_u8(wbuf *w, uint16_t id, uint8_t v) {
    sub_hdr(w, id, 1);
    {
        uint8_t *d = wreserve(w, 1);
        if (d) d[0] = v;
    }
}

static void sub_u16(wbuf *w, uint16_t id, uint16_t v) {
    sub_hdr(w, id, 2);
    {
        uint8_t *d = wreserve(w, 2);
        if (d) wr16(d, v);
    }
}

static void sub_u32(wbuf *w, uint16_t id, uint32_t v) {
    sub_hdr(w, id, 4);
    {
        uint8_t *d = wreserve(w, 4);
        if (d) {
            d[0] = (uint8_t)(v >> 24);
            d[1] = (uint8_t)(v >> 16);
            d[2] = (uint8_t)(v >> 8);
            d[3] = (uint8_t)v;
        }
    }
}

static void sub_str(wbuf *w, uint16_t id, const char *s) {
    size_t k = strlen(s) + 1u;
    sub_hdr(w, id, k);
    put_bytes(w, (const uint8_t *)s, k);
}

static size_t build_vehicle_info(uint8_t *out, size_t cap) {
    wbuf w;
    w.p = out; w.n = 0; w.cap = cap; w.bad = 0;
    sub_u16(&w, 0x0000, EV_CID_VEHICLE_INFO);
    sub_str(&w, 0x0001, EV_E_GOLF_NAME);
    sub_u8 (&w, 0x0002, EV_ENGINE_ELECTRIC);
    sub_str(&w, 0x0006, EV_E_GOLF_NAME);
    sub_str(&w, 0x0008, EV_E_GOLF_NAME);
    sub_u8 (&w, 0x000B, EV_CONNECTOR_CCS2);
    sub_u8 (&w, 0x000B, EV_CONNECTOR_TYPE2);
    sub_u32(&w, 0x000D, EV_POWER_CCS2_W);
    sub_u32(&w, 0x0010, EV_POWER_TYPE2_W);
    return w.bad ? 0 : w.n;
}

static size_t build_vehicle_status(uint8_t *out, size_t cap) {
    wbuf w;
    w.p = out; w.n = 0; w.cap = cap; w.bad = 0;
    sub_u16(&w, 0x0000, EV_CID_VEHICLE_STATUS);
    sub_str(&w, 0x0001, "VehicleStatusComponent");
    sub_none(&w, 0x0003); /* Range */
    sub_none(&w, 0x0006); /* RangeWarning */
    sub_none(&w, 0x000B); /* RangeElectric */
    sub_none(&w, 0x000F); /* RangeWarningElectric */
    sub_none(&w, 0x0015); /* ElectricChargeInfo */
    sub_none(&w, 0x001E); /* MaxRangeElectric */
    return w.bad ? 0 : w.n;
}

static int list_has(const uint8_t *d, size_t dlen, uint16_t id) {
    size_t i;
    for (i = 0; i + 2 <= dlen; i += 2) {
        if (rd16(d + i) == id) return 1;
    }
    return 0;
}

/* Copy or create a message-ID list parameter, adding required IDs without
 * duplicating any existing entry. */
static void put_list_param(wbuf *w, uint16_t pid,
                           const uint8_t *orig, size_t plen,
                           const uint16_t *req, size_t nreq,
                           int *added_any, int *was_missing) {
    const uint8_t *d = NULL;
    size_t dlen = 0, i, extra = 0;
    uint8_t tmp[512];
    size_t n = 0;
    if (orig) {
        if (plen < 4 || ((plen - 4) & 1u)) {
            w->bad = 1;
            return;
        }
        d = orig + 4;
        dlen = plen - 4;
        if (dlen > sizeof tmp) {
            w->bad = 1;
            return;
        }
        memcpy(tmp, d, dlen);
        n = dlen;
    } else if (was_missing) {
        *was_missing = 1;
    }
    for (i = 0; i < nreq; ++i) {
        if (!list_has(tmp, n, req[i])) {
            if (n + 2 > sizeof tmp) {
                w->bad = 1;
                return;
            }
            wr16(tmp + n, req[i]);
            n += 2;
            extra = 1;
        }
    }
    if (extra) *added_any = 1;
    put_param(w, pid, tmp, n);
}

size_t ev_rewrite_identify(const uint8_t *in, size_t inlen,
                           uint8_t *out, size_t outcap,
                           ev_rewrite_stats *stats) {
    static const uint16_t req_sent[] = { EV_ID_STATUS_UPDATE };
    static const uint16_t req_recv[] = { EV_ID_STATUS_START, EV_ID_STATUS_STOP };
    ev_rewrite_stats local;
    wbuf w;
    size_t off;
    int seen_sent = 0, seen_recv = 0;
    uint8_t inner[512];
    size_t n;

    if (!in || !out || !stats) stats = &local;
    memset(stats, 0, sizeof *stats);
    if (!in || !out) return 0;
    if (inlen < 6u || inlen > 0xFFFFu) return 0;
    if (in[0] != 0x40 || in[1] != 0x40) return 0;
    if (rd16(in + 2) != inlen) return 0;
    if (rd16(in + 4) != EV_IDENTIFY_MSG_ID) return 0;

    w.p = out; w.n = 0; w.cap = outcap; w.bad = 0;
    /* Header is filled after all parameters are written. */
    put_bytes(&w, in, 6);
    if (w.bad) return 0;

    /* Validate and copy all original parameters except 20/21. */
    for (off = 6; off < inlen; ) {
        uint16_t plen, pid;
        if (off + 4 > inlen) return 0;
        plen = rd16(in + off);
        pid = rd16(in + off + 2);
        if (plen < 4 || off + plen > inlen) return 0;
        if (pid == EV_PARAM_VEHICLE_INFO) {
            stats->removed_info++;
        } else if (pid == EV_PARAM_VEHICLE_STATUS) {
            stats->removed_status++;
        } else if (pid == EV_PARAM_MSGS_SENT) {
            if (seen_sent) return 0;
            seen_sent = 1;
            put_list_param(&w, pid, in + off, plen,
                           req_sent, sizeof req_sent / sizeof req_sent[0],
                           &stats->added_sent, &stats->inserted_sent_list);
        } else if (pid == EV_PARAM_MSGS_RECV) {
            if (seen_recv) return 0;
            seen_recv = 1;
            put_list_param(&w, pid, in + off, plen,
                           req_recv, sizeof req_recv / sizeof req_recv[0],
                           &stats->added_recv, &stats->inserted_recv_list);
        } else {
            put_bytes(&w, in + off, plen);
        }
        if (w.bad) return 0;
        off += plen;
    }
    if (off != inlen) return 0;

    if (!seen_sent) {
        int dummy = 0;
        put_list_param(&w, EV_PARAM_MSGS_SENT, NULL, 0,
                       req_sent, sizeof req_sent / sizeof req_sent[0],
                       &dummy, &stats->inserted_sent_list);
        stats->added_sent = 1;
    }
    if (!seen_recv) {
        int dummy = 0;
        put_list_param(&w, EV_PARAM_MSGS_RECV, NULL, 0,
                       req_recv, sizeof req_recv / sizeof req_recv[0],
                       &dummy, &stats->inserted_recv_list);
        stats->added_recv = 1;
    }

    n = build_vehicle_info(inner, sizeof inner);
    if (!n) return 0;
    put_param(&w, EV_PARAM_VEHICLE_INFO, inner, n);

    n = build_vehicle_status(inner, sizeof inner);
    if (!n) return 0;
    put_param(&w, EV_PARAM_VEHICLE_STATUS, inner, n);

    if (w.bad || w.n < 6u || w.n > 0xFFFFu) return 0;
    wr16(out + 2, (uint16_t)w.n);
    return w.n;
}
