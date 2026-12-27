/* SPDX-License-Identifier: GPL-3.0-or-later
 * Host tests for the MU1367 EV-status core. Build/run: make test
 */
#include <stdio.h>
#include <string.h>
#include "evsoc_core.h"
#include "evsoc_engine.h"
#include "evsoc_live.h"

static int checks;
static int fails;

#define CHECK(cond) do { \
    checks++; \
    if (!(cond)) { \
        fails++; \
        fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond); \
    } \
} while (0)

typedef struct {
    uint16_t id;
    const uint8_t *data;
    size_t len;
} tlv_view;

static int find_tlv(const uint8_t *msg, size_t len, uint16_t want, tlv_view *out) {
    size_t off = 6;
    uint16_t id;
    const uint8_t *d;
    size_t dl;
    while (evsoc_next_tlv(msg, len, &off, &id, &d, &dl)) {
        if (id == want) {
            if (out) { out->id = id; out->data = d; out->len = dl; }
            return 1;
        }
    }
    return 0;
}

/* Walk a group's sub-parameters (same framing, data begins after the 4-byte header). */
static int next_sub(const uint8_t *data, size_t len, size_t *off, uint16_t *id,
                    const uint8_t **d, size_t *dl) {
    size_t o = *off;
    uint16_t plen;
    if (o + 4 > len) return 0;
    plen = evsoc_rd16(data + o);
    if (plen < 4 || o + plen > len) return 0;
    *id = evsoc_rd16(data + o + 2);
    *d = data + o + 4;
    *dl = (size_t)plen - 4;
    *off = o + plen;
    return 1;
}

static int sub_count(const uint8_t *data, size_t len, uint16_t want, int check_len, size_t expect_len) {
    size_t off = 0, dl;
    uint16_t id;
    const uint8_t *d;
    int count = 0;
    while (next_sub(data, len, &off, &id, &d, &dl)) {
        if (id == want) {
            count++;
            if (check_len) CHECK(dl == expect_len);
        }
    }
    return count;
}

static int sub_u16(const uint8_t *data, size_t len, uint16_t want, uint16_t *val) {
    size_t off = 0, dl;
    uint16_t id;
    const uint8_t *d;
    while (next_sub(data, len, &off, &id, &d, &dl)) {
        if (id == want && dl == 2) { *val = evsoc_rd16(d); return 1; }
    }
    return 0;
}

static int sub_u32(const uint8_t *data, size_t len, uint16_t want, uint32_t *val) {
    size_t off = 0, dl;
    uint16_t id;
    const uint8_t *d;
    while (next_sub(data, len, &off, &id, &d, &dl)) {
        if (id == want && dl == 4) { *val = evsoc_rd32(d); return 1; }
    }
    return 0;
}

static int sub_u8(const uint8_t *data, size_t len, uint16_t want, uint8_t *val) {
    size_t off = 0, dl;
    uint16_t id;
    const uint8_t *d;
    while (next_sub(data, len, &off, &id, &d, &dl)) {
        if (id == want && dl == 1) { *val = d[0]; return 1; }
    }
    return 0;
}

static int sub_str(const uint8_t *data, size_t len, uint16_t want, const char **val) {
    size_t off = 0, dl;
    uint16_t id;
    const uint8_t *d;
    while (next_sub(data, len, &off, &id, &d, &dl)) {
        if (id == want && dl > 0 && d[dl - 1] == 0) { *val = (const char *)d; return 1; }
    }
    return 0;
}

static void test_default_state_and_contracts(void) {
    evsoc_state st;
    evsoc_state_default(&st);
    CHECK(st.soc_pct == 77);
    CHECK(st.max_wh == 32000);
    CHECK(st.range_km == 168);
    CHECK(strstr(st.charging_json, "\"model_id\":12582922") != NULL);
    CHECK(strstr(st.charging_json, "\"vehicle_charge_axis_w\":[40000,40000,40000,40000,40000,38000,35000,30000,22000,12000,4000]") != NULL);
    CHECK(strstr(st.charging_json, "\"efficiency_factor\":0.95") != NULL);
    CHECK(strstr(st.consumption_json, "\"model_id\":12582921") != NULL);
    CHECK(strstr(st.consumption_json, "\"vehicle_auxiliary_power_w\":500.0") != NULL);
    CHECK(strstr(st.consumption_json, "\"vehicle_altitude_loss_consumption_wh_per_m\":5.37") != NULL);
    CHECK(evsoc_state_valid(&st));
    printf("default state: SoC=%d%% max=%uWh range=%u km\n", st.soc_pct, st.max_wh, st.range_km);
    printf("charging_json: %zu bytes, consumption_json: %zu bytes\n",
           strlen(st.charging_json), strlen(st.consumption_json));
}

static void test_status_update_default(void) {
    evsoc_state st;
    uint8_t msg[2048];
    size_t n, off;
    uint16_t id;
    const uint8_t *d;
    size_t dl;
    int fields = 0;
    tlv_view v;
    static const uint8_t prefix[] = {
        0x40, 0x40, 0x00, 0x00, 0xA1, 0x01,
        0x00, 0x06, 0x00, 0x03, 0x00, 0xA8,
        0x00, 0x05, 0x00, 0x06, 0x00,
        0x00, 0x06, 0x00, 0x0B, 0x00, 0xA8,
        0x00, 0x05, 0x00, 0x0F, 0x00,
        0x00, 0x08, 0x00, 0x15, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x08, 0x00, 0x16, 0x00, 0x00, 0x60, 0x40,
        0x00, 0x08, 0x00, 0x17, 0x00, 0x00, 0x7D, 0x00,
        0x00, 0x08, 0x00, 0x18, 0x00, 0x01, 0x2C, 0xC8
    };
    evsoc_state_default(&st);
    n = evsoc_build_status_update(msg, sizeof(msg), &st);
    CHECK(n > 600 && n < 1200);
    CHECK(evsoc_rd16(msg + 2) == n);
    CHECK(msg[0] == 0x40 && msg[1] == 0x40 && msg[4] == 0xA1 && msg[5] == 0x01);
    CHECK(memcmp(msg + 6, prefix + 6, sizeof(prefix) - 6) == 0);
    printf("0xA101 default packet: %zu bytes (0x%04zX), header 40 40 %02X %02X A1 01\n",
           n, n, msg[2], msg[3]);

    off = 6;
    while (evsoc_next_tlv(msg, n, &off, &id, &d, &dl)) {
        fields++;
        switch (id) {
        case 3:  CHECK(dl == 2 && evsoc_rd16(d) == 168); break;
        case 6:  CHECK(dl == 1 && d[0] == 0); break;
        case 11: CHECK(dl == 2 && evsoc_rd16(d) == 168); break;
        case 15: CHECK(dl == 1 && d[0] == 0); break;
        case 21: CHECK(dl == 4 && evsoc_rd32(d) == 0); break;
        case 22: CHECK(dl == 4 && evsoc_rd32(d) == 24640); break;
        case 23: CHECK(dl == 4 && evsoc_rd32(d) == 32000); break;
        case 24: CHECK(dl == 4 && evsoc_rd32(d) == 77000); break;
        case 26: CHECK(strstr((const char *)d, "\"model_id\":12582922") != NULL && d[dl - 1] == 0); break;
        case 27: CHECK(strstr((const char *)d, "\"model_id\":12582921") != NULL && d[dl - 1] == 0); break;
        case 30: CHECK(dl == 2 && evsoc_rd16(d) == 218); break;
        case 25:
        case 28: CHECK(!"reference builders do not send 25/28"); break;
        default: CHECK(!"unexpected TLV id"); break;
        }
    }
    CHECK(off == n);
    CHECK(fields == 11);
    CHECK(find_tlv(msg, n, 24, &v) && v.len == 4 && evsoc_rd32(v.data) == 77000);
    CHECK(find_tlv(msg, n, 25, &v) == 0);
}

static void test_status_update_warning_and_charging(void) {
    evsoc_state st;
    uint8_t msg[2048];
    size_t n;
    tlv_view v;
    evsoc_state_default(&st);
    st.soc_pct = 8;
    st.range_km = 25;
    st.charging = 1;
    n = evsoc_build_status_update(msg, sizeof(msg), &st);
    CHECK(n > 100);
    CHECK(find_tlv(msg, n, 6, &v) && v.len == 1 && v.data[0] == 1);
    CHECK(find_tlv(msg, n, 15, &v) && v.len == 1 && v.data[0] == 1);
    CHECK(find_tlv(msg, n, 22, &v) && evsoc_rd32(v.data) == 2560);
    CHECK(find_tlv(msg, n, 24, &v) && evsoc_rd32(v.data) == 8000);
    CHECK(find_tlv(msg, n, 30, &v) && evsoc_rd16(v.data) == 313);
    CHECK(find_tlv(msg, n, 25, &v) == 0);
    /* explicit low-range warning with normal SoC */
    evsoc_state_default(&st);
    st.low_range_warning = 1;
    n = evsoc_build_status_update(msg, sizeof(msg), &st);
    CHECK(find_tlv(msg, n, 6, &v) && v.data[0] == 1);
}

static void test_invalid_states(void) {
    evsoc_state st;
    uint8_t msg[2048];
    evsoc_state_default(&st);
    st.soc_pct = 101;
    CHECK(!evsoc_state_valid(&st));
    CHECK(evsoc_build_status_update(msg, sizeof(msg), &st) == 0);
    evsoc_state_default(&st);
    st.current_wh = 33000;
    CHECK(evsoc_build_status_update(msg, sizeof(msg), &st) == 0);
    evsoc_state_default(&st);
    CHECK(evsoc_build_status_update(msg, 40, &st) == 0);
    evsoc_state_default(&st);
    st.charging_json[0] = 0;
    CHECK(evsoc_build_status_update(msg, sizeof(msg), &st) == 0);
}

static void test_start_message_parser(void) {
    uint8_t msg[128];
    uint8_t *p = msg + 6;
    unsigned mask;
    size_t body = 0;
    static const uint16_t ids[] = { 3, 11, 21, 30, 99 };
    size_t i;
    for (i = 0; i < sizeof(ids) / sizeof(ids[0]); i++) {
        p[body++] = 0; p[body++] = 4; /* empty flag TLV */
        p[body++] = (uint8_t)(ids[i] >> 8); p[body++] = (uint8_t)ids[i];
    }
    msg[0] = 0x40; msg[1] = 0x40;
    msg[2] = (uint8_t)((6 + body) >> 8); msg[3] = (uint8_t)(6 + body);
    msg[4] = 0xA1; msg[5] = 0x00;
    mask = evsoc_parse_start_message(msg, 6 + body);
    CHECK(mask == ((1u << 0) | (1u << 2) | (1u << 4) | (1u << 10)));
    msg[4] = 0xA2;
    CHECK(evsoc_parse_start_message(msg, 6 + body) == 0);
    msg[4] = 0xA1;
    msg[3]--;
    CHECK(evsoc_parse_start_message(msg, 6 + body) == 0);
}

static void test_vehicle_components(void) {
    evsoc_vehicle veh;
    uint8_t buf[512];
    uint8_t ident[1024];
    size_t n, off, total, base;
    uint16_t id;
    const uint8_t *d, *sd;
    size_t dl, sdl;
    uint16_t u16;
    uint32_t u32;
    uint8_t u8;
    const char *str;
    int n11 = 0, seen_info = 0, seen_status = 0, seen_component = 0;
    size_t pos;

    veh.name = "e-Golf";
    veh.engine = EVSOC_ENGINE_ELECTRIC;
    veh.dc_connector = EVSOC_CONNECTOR_CCS2;
    veh.ac_connector = EVSOC_CONNECTOR_TYPE2;
    veh.dc_max_w = 40000;
    veh.ac_max_w = 7200;
    CHECK(EVSOC_CONNECTOR_CCS2 == 1 && EVSOC_CONNECTOR_TYPE2 == 4);

    n = evsoc_build_vehicle_components(buf, sizeof(buf), &veh);
    CHECK(n > 100 && n < sizeof(buf));

    off = 0;
    while (evsoc_next_tlv(buf, n, &off, &id, &d, &dl)) {
        if (id == EVSOC_ID_VEHICLE_INFO) {
            seen_info++;
            CHECK(sub_u16(d, dl, 0, &u16) && u16 == EVSOC_CID_VEHICLE_INFO);
            CHECK(sub_str(d, dl, 1, &str) && strcmp(str, "e-Golf") == 0);
            CHECK(sub_u8(d, dl, 2, &u8) && u8 == EVSOC_ENGINE_ELECTRIC);
            CHECK(sub_str(d, dl, 6, &str) && strcmp(str, "e-Golf") == 0);
            CHECK(sub_str(d, dl, 8, &str) && strcmp(str, "e-Golf") == 0);
            /* two repeated connector TLVs: CCS2 (1) and Type 2/Mennekes (4) */
            n11 = 0;
            pos = 0;
            while (next_sub(d, dl, &pos, &id, &sd, &sdl)) {
                if (id == EVSOC_INFO_CONNECTORS && sdl == 1) {
                    if (n11 == 0) CHECK(sd[0] == EVSOC_CONNECTOR_CCS2);
                    if (n11 == 1) CHECK(sd[0] == EVSOC_CONNECTOR_TYPE2);
                    n11++;
                }
            }
            CHECK(n11 == 2);
            CHECK(sub_u32(d, dl, EVSOC_INFO_POWER_CCS2, &u32) && u32 == 40000);
            CHECK(sub_u32(d, dl, EVSOC_INFO_POWER_TYPE2, &u32) && u32 == 7200);
            CHECK(sub_count(d, dl, 0x000C, 0, 0) == 0); /* CCS1 power unused */
            CHECK(sub_count(d, dl, 0x000E, 0, 0) == 0); /* J1772 power unused */
        } else if (id == EVSOC_ID_VEHICLE_STATUS) {
            seen_status++;
            CHECK(sub_u16(d, dl, 0, &u16) && u16 == EVSOC_CID_VEHICLE_STATUS);
            CHECK(sub_str(d, dl, 1, &str) && strcmp(str, "VehicleStatusComponent") == 0);
            CHECK(sub_count(d, dl, 0x0003, 1, 0) == 1);
            CHECK(sub_count(d, dl, 0x0006, 1, 0) == 1);
            CHECK(sub_count(d, dl, 0x000B, 1, 0) == 1);
            CHECK(sub_count(d, dl, 0x000F, 1, 0) == 1);
            CHECK(sub_count(d, dl, 0x0015, 1, 0) == 1); /* ElectricChargeInfo */
            CHECK(sub_count(d, dl, 0x001E, 1, 0) == 1); /* MaxRangeElectric */
            /* 21..28 are covered by flag 21; individual flags are not standard. */
            CHECK(sub_count(d, dl, 0x0016, 0, 0) == 0);
            CHECK(sub_count(d, dl, 0x0017, 0, 0) == 0);
            CHECK(sub_count(d, dl, 0x0018, 0, 0) == 0);
            CHECK(sub_count(d, dl, 0x001A, 0, 0) == 0);
            CHECK(sub_count(d, dl, 0x001B, 0, 0) == 0);
        } else {
            CHECK(!"unexpected top-level component id");
        }
    }
    CHECK(off == n);
    CHECK(seen_info == 1 && seen_status == 1);
    printf("vehicle components: %zu bytes (0x14 VehicleInformation + 0x15 VehicleStatus, CCS 40kW / AC 7.2kW)\n", n);

    /* The QNX hook uses the two inner builders separately on ident slots 0x14/0x15. */
    {
        uint8_t info_inner[256], status_inner[256];
        size_t ni, ns, o2, dl2;
        uint16_t id2;
        const uint8_t *d2;
        int status_flags = 0;
        ni = evsoc_build_vehicle_info_inner(info_inner, sizeof(info_inner), &veh);
        CHECK(ni > 60 && ni < sizeof(info_inner));
        CHECK(sub_u16(info_inner, ni, 0, &u16) && u16 == EVSOC_CID_VEHICLE_INFO);
        CHECK(sub_str(info_inner, ni, 1, &str) && strcmp(str, "e-Golf") == 0);
        CHECK(sub_u8(info_inner, ni, 2, &u8) && u8 == EVSOC_ENGINE_ELECTRIC);
        CHECK(sub_str(info_inner, ni, 6, &str) && strcmp(str, "e-Golf") == 0);
        CHECK(sub_str(info_inner, ni, 8, &str) && strcmp(str, "e-Golf") == 0);
        CHECK(sub_u32(info_inner, ni, EVSOC_INFO_POWER_CCS2, &u32) && u32 == 40000);
        CHECK(sub_u32(info_inner, ni, EVSOC_INFO_POWER_TYPE2, &u32) && u32 == 7200);
        ns = evsoc_build_vehicle_status_inner(status_inner, sizeof(status_inner));
        CHECK(ns > 40 && ns < sizeof(status_inner));
        CHECK(sub_u16(status_inner, ns, 0, &u16) && u16 == EVSOC_CID_VEHICLE_STATUS);
        CHECK(sub_str(status_inner, ns, 1, &str) && strcmp(str, "VehicleStatusComponent") == 0);
        o2 = 0;
        while (next_sub(status_inner, ns, &o2, &id2, &d2, &dl2)) {
            if (id2 >= 3) {
                CHECK(dl2 == 0); /* status field flags are presence-only */
                status_flags++;
            }
        }
        CHECK(o2 == ns && status_flags == 6);
        printf("inner builders: info=%zu bytes, status=%zu bytes (%d presence-only status flags)\n",
               ni, ns, status_flags);
    }

    /* Append to a minimal 0x1D01 identification and verify the result parses. */
    total = 0;
    ident[total++] = 0x40; ident[total++] = 0x40; ident[total++] = 0; ident[total++] = 0;
    ident[total++] = 0x1D; ident[total++] = 0x01;
    {
        static const uint8_t name_tlv[] = { 0x00, 0x08, 0x00, 0x00, 'M', 'H', 'I', 0 };
        static const uint8_t sent_tlv[] = { 0x00, 0x08, 0x00, 0x06, 0x52, 0x00, 0xA1, 0x01 };
        static const uint8_t recv_tlv[] = { 0x00, 0x0A, 0x00, 0x07, 0x52, 0x01, 0x52, 0x02, 0xA1, 0x00 };
        memcpy(ident + total, name_tlv, sizeof(name_tlv)); total += sizeof(name_tlv);
        memcpy(ident + total, sent_tlv, sizeof(sent_tlv)); total += sizeof(sent_tlv);
        memcpy(ident + total, recv_tlv, sizeof(recv_tlv)); total += sizeof(recv_tlv);
    }
    base = total;
    memcpy(ident + total, buf, n); total += n;
    ident[2] = (uint8_t)(total >> 8); ident[3] = (uint8_t)total;
    CHECK(evsoc_rd16(ident + 2) == total);
    off = 6;
    seen_component = 0;
    while (evsoc_next_tlv(ident, total, &off, &id, &d, &dl)) {
        if (id == EVSOC_ID_VEHICLE_INFO || id == EVSOC_ID_VEHICLE_STATUS) seen_component++;
    }
    CHECK(off == total && seen_component == 2 && base > 6);
    printf("mock identification: %zu bytes, appended 2 components, parses cleanly\n", total);
}

static void test_engine_state_machine(void) {
    evsoc_engine e;
    evsoc_state st;
    uint8_t out[2048];
    uint8_t start_payload[16];
    size_t n;
    unsigned mask;
    evsoc_state_default(&st);
    evsoc_engine_init(&e, &st, 10000);
    CHECK(!evsoc_engine_due(&e, 100000));
    CHECK(evsoc_engine_poll(&e, out, sizeof(out), 100000) == 0);

    /* empty flag TLVs for 3, 11, 21, 30 */
    {
        static const uint8_t ids[] = { 3, 11, 21, 30 };
        size_t i, o = 0;
        for (i = 0; i < sizeof(ids); i++) {
            start_payload[o++] = 0; start_payload[o++] = 4;
            start_payload[o++] = 0; start_payload[o++] = ids[i];
        }
    }
    mask = evsoc_engine_on_start(&e, start_payload, sizeof(start_payload), 100000);
    CHECK(mask == ((1u << 0) | (1u << 2) | (1u << 4) | (1u << 10)));
    CHECK(evsoc_engine_due(&e, 100000));
    n = evsoc_engine_poll(&e, out, sizeof(out), 100000);
    CHECK(n > 600 && e.sends == 1 && e.sent_any == 1);
    CHECK(!evsoc_engine_due(&e, 105000));
    CHECK(evsoc_engine_poll(&e, out, sizeof(out), 105000) == 0);
    CHECK(evsoc_engine_due(&e, 110000));
    n = evsoc_engine_poll(&e, out, sizeof(out), 110000);
    CHECK(n > 600 && e.sends == 2);
    evsoc_engine_on_stop(&e);
    CHECK(!evsoc_engine_due(&e, 200000) && e.sends == 2 && e.stops == 1);
    CHECK(evsoc_engine_poll(&e, out, sizeof(out), 200000) == 0);
    evsoc_engine_on_start(&e, start_payload, sizeof(start_payload), 250000);
    CHECK(evsoc_engine_due(&e, 250000));
    CHECK(evsoc_engine_poll(&e, out, sizeof(out), 250000) == n && e.sends == 3);
    printf("engine: 0xA100 -> send #1 immediately, #2 after 10 s, 0xA102 stops, re-subscribe works\n");
}

static void test_live_file(void) {
    evsoc_state st, before;
    evsoc_live lv;
    FILE *f;
    const char *path = "out/test-live.txt";
    uint8_t msg[2048];
    size_t n;
    tlv_view v;

    evsoc_state_default(&st);
    f = fopen(path, "w");
    CHECK(f != NULL);
    if (f) {
        fputs("soc=55\nrange_km=110\nfull_range_km=218\ncharge_state=1\nplug_state=1\nts=1000000\nend=1\n", f);
        fclose(f);
    }
    CHECK(evsoc_live_read(path, &lv) == 1);
    CHECK(lv.has_soc && lv.soc_pct == 55);
    CHECK(lv.has_range && lv.range_km == 110);
    CHECK(lv.has_full_range && lv.full_range_km == 218);
    {
        uint64_t last_ts = 0, last_change = 0;
        CHECK(evsoc_live_fresh(lv.ts_ms, 1000u, &last_ts, &last_change, 15000u) == 1);
        CHECK(evsoc_live_fresh(lv.ts_ms, 16000u, &last_ts, &last_change, 15000u) == 1);
        CHECK(evsoc_live_fresh(lv.ts_ms, 16001u, &last_ts, &last_change, 15000u) == 0); /* no heartbeat */
        lv.ts_ms += 2000u;
        CHECK(evsoc_live_fresh(lv.ts_ms, 16001u, &last_ts, &last_change, 15000u) == 1); /* heartbeat resumed */
        lv.ts_ms -= 2000u;
    }
    before = st;
    CHECK(evsoc_live_apply(&st, &lv) == 1);
    CHECK(st.soc_pct == 55 && st.range_km == 110 && st.full_range_km == 0 && st.current_wh == 0);
    CHECK(evsoc_live_apply(&st, &lv) == 0); /* idempotent */
    n = evsoc_build_status_update(msg, sizeof(msg), &st);
    CHECK(n > 100);
    CHECK(find_tlv(msg, n, 11, &v) && evsoc_rd16(v.data) == 110);
    CHECK(find_tlv(msg, n, 22, &v) && evsoc_rd32(v.data) == 17600);
    CHECK(find_tlv(msg, n, 24, &v) && evsoc_rd32(v.data) == 55000);
    CHECK(find_tlv(msg, n, 30, &v) && evsoc_rd16(v.data) == 200); /* derived: 110/55% = 200 km */

    /* missing end=1 */
    f = fopen(path, "w");
    if (f) { fputs("soc=55\nrange_km=110\nts=1000000\n", f); fclose(f); }
    CHECK(evsoc_live_read(path, &lv) == 0);
    /* invalid SoC is ignored, valid range still applies */
    f = fopen(path, "w");
    if (f) { fputs("soc=101\nrange_km=110\nfull_range_km=0\nts=1000000\nend=1\n", f); fclose(f); }
    CHECK(evsoc_live_read(path, &lv) == 1 && !lv.has_soc && lv.has_range && !lv.has_full_range);
    st = before;
    CHECK(evsoc_live_apply(&st, &lv) == 1 && st.soc_pct == 77 && st.range_km == 110);
    remove(path);
    CHECK(evsoc_live_read("out/does-not-exist.live", &lv) == 0);
    printf("live file: SoC=55%% range=110 -> 0xA101 SoC=55000, current=17600, range=110, full=200 (derived); stale/invalid rejected\n");
}

int main(void) {
    printf("=== evsoc-hook offline test (host C99) ===\n");
    test_default_state_and_contracts();
    test_status_update_default();
    test_status_update_warning_and_charging();
    test_invalid_states();
    test_start_message_parser();
    test_vehicle_components();
    test_engine_state_machine();
    test_live_file();
    printf("=== %d checks, %d failed ===\n", checks, fails);
    if (fails) {
        printf("RESULT: FAIL\n");
        return 1;
    }
    printf("RESULT: PASS\n");
    return 0;
}
