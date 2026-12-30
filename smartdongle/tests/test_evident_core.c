/* SPDX-License-Identifier: GPL-3.0-or-later */
#include "../src/evident_core.h"

#include <stdio.h>
#include <string.h>

static int fails;
#define CHECK(x) do { if (!(x)) { printf("FAIL line %d: %s\n", __LINE__, #x); fails++; } } while (0)

static uint16_t rd16(const uint8_t *p) { return (uint16_t)((p[0] << 8) | p[1]); }
static void wr16(uint8_t *p, uint16_t v) { p[0] = (uint8_t)(v >> 8); p[1] = (uint8_t)v; }

typedef struct { uint8_t b[4096]; size_t n; } buf;

static void put_param(buf *m, uint16_t id, const uint8_t *d, size_t n) {
    CHECK(m->n + 4 + n <= sizeof m->b);
    wr16(m->b + m->n, (uint16_t)(4 + n));
    wr16(m->b + m->n + 2, id);
    if (n) memcpy(m->b + m->n + 4, d, n);
    m->n += 4 + n;
}
static void put_str_param(buf *m, uint16_t id, const char *s) {
    put_param(m, id, (const uint8_t *)s, strlen(s) + 1);
}
static void put_list(buf *m, uint16_t id, const uint16_t *ids, size_t n) {
    uint8_t tmp[128];
    size_t i;
    CHECK(n * 2 <= sizeof tmp);
    for (i = 0; i < n; i++) wr16(tmp + i * 2, ids[i]);
    put_param(m, id, tmp, n * 2);
}
static void begin_msg(buf *m, uint16_t msgid) {
    m->n = 6;
    m->b[0] = 0x40; m->b[1] = 0x40; m->b[4] = (uint8_t)(msgid >> 8); m->b[5] = (uint8_t)msgid;
}
static void finish_msg(buf *m) { wr16(m->b + 2, (uint16_t)m->n); }

static const uint8_t *find_param(const uint8_t *m, size_t len, uint16_t want,
                                 size_t *plen, int *count) {
    const uint8_t *hit = NULL;
    size_t off = 6;
    *count = 0;
    while (off + 4 <= len) {
        uint16_t l = rd16(m + off), id = rd16(m + off + 2);
        if (l < 4 || off + l > len) return NULL;
        if (id == want) {
            (*count)++;
            if (!hit) hit = m + off;
            if (plen) *plen = l;
        }
        off += l;
    }
    return hit;
}

static int sub_has(const uint8_t *inner, size_t len, uint16_t id,
                   const uint8_t *val, size_t vlen) {
    size_t off = 0;
    while (off + 4 <= len) {
        uint16_t l = rd16(inner + off), sid = rd16(inner + off + 2);
        if (l < 4 || off + l > len) return 0;
        if (sid == id && l - 4 == vlen && (!vlen || !memcmp(inner + off + 4, val, vlen)))
            return 1;
        off += l;
    }
    return 0;
}
static int sub_has_none(const uint8_t *inner, size_t len, uint16_t id) {
    return sub_has(inner, len, id, NULL, 0);
}
static int sub_count(const uint8_t *inner, size_t len, uint16_t id) {
    int c = 0; size_t off = 0;
    while (off + 4 <= len) {
        uint16_t l = rd16(inner + off), sid = rd16(inner + off + 2);
        if (l < 4 || off + l > len) return -1;
        if (sid == id) c++;
        off += l;
    }
    return c;
}

/* Message-ID list parameters are flat big-endian u16 arrays, not TLVs. */
static int list_count(const uint8_t *d, size_t dlen, uint16_t id) {
    int c = 0; size_t off = 0;
    if (dlen & 1u) return -1;
    while (off + 2 <= dlen) {
        if (rd16(d + off) == id) c++;
        off += 2;
    }
    return c;
}

static void make_stock_identify(buf *m) {
    static const uint16_t sent[] = {0xAA00, 0xAE02, 0xFFFB, 0x4C00};
    static const uint16_t recv[] = {0xAE01, 0x4E09, 0xFFFA, 0xFFFC};
    uint8_t inner[128];
    begin_msg(m, 0x1D01);
    put_str_param(m, 0, "CarPlay DEV");
    put_str_param(m, 1, "Android");
    put_str_param(m, 2, "custom");
    put_str_param(m, 3, "123789asd");
    put_str_param(m, 4, "sw20210320");
    put_str_param(m, 5, "HW_VER");
    put_list(m, 6, sent, sizeof sent / sizeof sent[0]);
    put_list(m, 7, recv, sizeof recv / sizeof recv[0]);
    /* synthetic HID component 18 and wireless transport 24 must survive */
    memset(inner, 0x5a, sizeof inner);
    put_param(m, 18, inner, 37);
    /* stock basic param 20 that must be replaced */
    {
        buf s; s.n = 0;
        uint8_t tmp[2];
        wr16(tmp, 1); put_param(&s, 0, tmp, 2);
        put_str_param(&s, 1, "CustomCarPlay");
        tmp[0] = 1; put_param(&s, 2, tmp, 1);
        put_str_param(&s, 6, "BMW");
        put_param(m, 20, s.b, s.n);
    }
    put_param(m, 24, inner, 19);
    finish_msg(m);
}

int main(void) {
    buf in, out, out2;
    ev_rewrite_stats st;
    size_t n, n2, plen = 0;
    const uint8_t *p;

    /* 1. stock Identify -> EV rewrite, all other params intact */
    make_stock_identify(&in);
    n = ev_rewrite_identify(in.b, in.n, out.b, sizeof out.b, &st);
    CHECK(n > in.n);
    CHECK(rd16(out.b) == 0x4040 && out.b[0] == 0x40 && out.b[1] == 0x40);
    CHECK(rd16(out.b + 2) == n);
    CHECK(rd16(out.b + 4) == 0x1D01);
    CHECK(st.removed_info == 1 && st.removed_status == 0);
    CHECK(st.added_sent == 1 && st.added_recv == 1);
    CHECK(st.inserted_sent_list == 0 && st.inserted_recv_list == 0);

    /* compare params 0..5, 18, 24 byte-for-byte */
    {
        uint16_t ids[] = {0,1,2,3,4,5,18,24};
        size_t i;
        for (i = 0; i < sizeof ids / sizeof ids[0]; i++) {
            int ca, cb;
            size_t la = 0, lb = 0;
            const uint8_t *pa = find_param(in.b, in.n, ids[i], &la, &ca);
            const uint8_t *pb = find_param(out.b, n, ids[i], &lb, &cb);
            CHECK(pa && pb && ca == 1 && cb == 1 && la == lb);
            if (pa && pb && la == lb) CHECK(memcmp(pa, pb, la) == 0);
        }
    }
    /* lists have required IDs without duplicates */
    {
        int c6, c7; size_t l6 = 0, l7 = 0;
        const uint8_t *p6 = find_param(out.b, n, 6, &l6, &c6);
        const uint8_t *p7 = find_param(out.b, n, 7, &l7, &c7);
        CHECK(p6 && p7 && c6 == 1 && c7 == 1);
        if (p6) CHECK(list_count(p6 + 4, l6 - 4, 0xA101) == 1);
        if (p6) CHECK(list_count(p6 + 4, l6 - 4, 0xAA00) == 1);
        if (p7) CHECK(list_count(p7 + 4, l7 - 4, 0xA100) == 1);
        if (p7) CHECK(list_count(p7 + 4, l7 - 4, 0xA102) == 1);
        if (p7) CHECK(list_count(p7 + 4, l7 - 4, 0xAE01) == 1);
    }
    /* vehicle info and status components */
    {
        int c20, c21; size_t l20 = 0, l21 = 0;
        const uint8_t *p20 = find_param(out.b, n, 20, &l20, &c20);
        const uint8_t *p21 = find_param(out.b, n, 21, &l21, &c21);
        uint8_t v[4];
        CHECK(p20 && p21 && c20 == 1 && c21 == 1);
        if (p20) {
            const uint8_t *d = p20 + 4; size_t dl = l20 - 4;
            wr16(v, EV_CID_VEHICLE_INFO);
            CHECK(sub_has(d, dl, 0, v, 2));
            CHECK(sub_has(d, dl, 1, (const uint8_t *)"e-Golf", 7));
            v[0] = 2; CHECK(sub_has(d, dl, 2, v, 1));
            CHECK(sub_has(d, dl, 6, (const uint8_t *)"e-Golf", 7));
            CHECK(sub_has(d, dl, 8, (const uint8_t *)"e-Golf", 7));
            v[0] = 1; CHECK(sub_has(d, dl, 0x0B, v, 1));
            v[0] = 4; CHECK(sub_has(d, dl, 0x0B, v, 1));
            CHECK(sub_count(d, dl, 0x0B) == 2);
            v[0]=0; v[1]=0; v[2]=0x9C; v[3]=0x40; /* 40000 */
            CHECK(sub_has(d, dl, 0x0D, v, 4));
            v[0]=0; v[1]=0; v[2]=0x1C; v[3]=0x20; /* 7200 */
            CHECK(sub_has(d, dl, 0x10, v, 4));
        }
        if (p21) {
            const uint8_t *d = p21 + 4; size_t dl = l21 - 4;
            wr16(v, EV_CID_VEHICLE_STATUS);
            CHECK(sub_has(d, dl, 0, v, 2));
            CHECK(sub_has(d, dl, 1, (const uint8_t *)"VehicleStatusComponent", 23));
            CHECK(sub_has_none(d, dl, 3));
            CHECK(sub_has_none(d, dl, 6));
            CHECK(sub_has_none(d, dl, 0x0B));
            CHECK(sub_has_none(d, dl, 0x0F));
            CHECK(sub_has_none(d, dl, 0x15));
            CHECK(sub_has_none(d, dl, 0x1E));
        }
    }

    /* 2. idempotent */
    n2 = ev_rewrite_identify(out.b, n, out2.b, sizeof out2.b, &st);
    CHECK(n2 == n && memcmp(out.b, out2.b, n) == 0);
    CHECK(st.removed_info == 1 && st.removed_status == 1);
    CHECK(st.added_sent == 0 && st.added_recv == 0);

    /* 3. missing 6/7 and no 20/21 -> inserted */
    {
        buf m; int c6, c7;
        begin_msg(&m, 0x1D01);
        put_str_param(&m, 0, "CarPlay DEV");
        finish_msg(&m);
        n = ev_rewrite_identify(m.b, m.n, out.b, sizeof out.b, &st);
        CHECK(n > 0);
        CHECK(find_param(out.b, n, 6, &plen, &c6) && c6 == 1);
        CHECK(find_param(out.b, n, 7, &plen, &c7) && c7 == 1);
        CHECK(st.inserted_sent_list == 1 && st.inserted_recv_list == 1);
        CHECK(st.added_sent == 1 && st.added_recv == 1);
        CHECK(find_param(out.b, n, 20, &plen, &c6) && c6 == 1);
        CHECK(find_param(out.b, n, 21, &plen, &c7) && c7 == 1);
    }

    /* 4. lists already contain IDs -> no duplicates */
    {
        buf m; static const uint16_t s[] = {0xA101, 0x5703};
        static const uint16_t r[] = {0xA100, 0xA102, 0x5702};
        begin_msg(&m, 0x1D01);
        put_list(&m, 6, s, 2); put_list(&m, 7, r, 3);
        finish_msg(&m);
        n = ev_rewrite_identify(m.b, m.n, out.b, sizeof out.b, &st);
        CHECK(n > 0 && st.added_sent == 0 && st.added_recv == 0);
        {
            int c; const uint8_t *p6 = find_param(out.b, n, 6, &plen, &c);
            CHECK(p6 && plen - 4 == 4 && list_count(p6 + 4, 4, 0xA101) == 1);
            p = find_param(out.b, n, 7, &plen, &c);
            CHECK(p && plen - 4 == 6 && list_count(p + 4, 6, 0xA100) == 1 &&
                  list_count(p + 4, 6, 0xA102) == 1);
        }
    }

    /* 5. fail-closed cases */
    {
        buf m;
        make_stock_identify(&m);
        CHECK(ev_rewrite_identify(m.b, m.n, out.b, sizeof out.b, NULL) > 0);
        CHECK(ev_rewrite_identify(m.b, m.n, out.b, 16, &st) == 0); /* too small */
        CHECK(ev_rewrite_identify(m.b, 5, out.b, sizeof out.b, &st) == 0);
        m.b[0] = 0x41; CHECK(ev_rewrite_identify(m.b, m.n, out.b, sizeof out.b, &st) == 0);
        m.b[0] = 0x40;
        wr16(m.b + 4, 0x1D00); CHECK(ev_rewrite_identify(m.b, m.n, out.b, sizeof out.b, &st) == 0);
        wr16(m.b + 4, 0x1D01);
        wr16(m.b + 2, (uint16_t)(m.n - 1)); CHECK(ev_rewrite_identify(m.b, m.n, out.b, sizeof out.b, &st) == 0);
        wr16(m.b + 2, (uint16_t)m.n);
        /* corrupt a TLV length */
        m.b[6] = 0xff; m.b[7] = 0xff;
        CHECK(ev_rewrite_identify(m.b, m.n, out.b, sizeof out.b, &st) == 0);
        /* trailing garbage (off != inlen) */
        make_stock_identify(&m);
        m.b[m.n++] = 0x00; wr16(m.b + 2, (uint16_t)m.n);
        CHECK(ev_rewrite_identify(m.b, m.n, out.b, sizeof out.b, &st) == 0);
    }

    if (fails) { printf("test_evident_core: %d FAILURES\n", fails); return 1; }
    printf("test_evident_core: PASS (rewrite, idempotence, missing lists, no duplicates, fail-closed)\n");
    return 0;
}
