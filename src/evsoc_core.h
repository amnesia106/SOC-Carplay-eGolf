/* SPDX-License-Identifier: GPL-3.0-or-later
 * evsoc_core: portable iAP2 EV-status builders for the MU1367 e-Golf AID project.
 * Pure C99, no OS dependencies; the QNX hook and the host tests both use this file.
 */
#ifndef EVSOC_CORE_H
#define EVSOC_CORE_H

#include <stddef.h>
#include <stdint.h>

#define EVSOC_MSG_IDENTIFY_INFO   0x1D01
#define EVSOC_MSG_STATUS_START    0xA100
#define EVSOC_MSG_STATUS_UPDATE   0xA101
#define EVSOC_MSG_STATUS_STOP     0xA102

#define EVSOC_ID_MSGS_SENT        0x0006
#define EVSOC_ID_MSGS_RECV        0x0007
#define EVSOC_ID_VEHICLE_INFO     0x0014 /* 20 VehicleInformationComponent */
#define EVSOC_ID_VEHICLE_STATUS   0x0015 /* 21 VehicleStatusComponent */

#define EVSOC_ENGINE_ELECTRIC     2
/* iAP2 ChargingConnectorType: 0 CCS1, 1 CCS2, 2 J1772, 3 CHAdeMO, 4 Type 2/Mennekes */
#define EVSOC_CONNECTOR_CCS2      1
#define EVSOC_CONNECTOR_TYPE2     4

/* VehicleInformationComponent (20) sub-parameter ids. */
#define EVSOC_INFO_NAME           0x0001
#define EVSOC_INFO_ENGINE         0x0002
#define EVSOC_INFO_DISPLAY_NAME   0x0006
#define EVSOC_INFO_MAPS_NAME      0x0008
#define EVSOC_INFO_CONNECTORS     0x000B
#define EVSOC_INFO_POWER_CCS2     0x000D
#define EVSOC_INFO_POWER_TYPE2    0x0010

#define EVSOC_CID_VEHICLE_INFO    0x0F20
#define EVSOC_CID_VEHICLE_STATUS  0x0F21

#define EVSOC_STATUS_WARN_KM      40u

/* Static status snapshot used by the hook config and by the host tests. */
typedef struct {
    int      soc_pct;          /* 0..100 displayed state of charge */
    uint32_t max_wh;           /* usable battery energy at 100 % (e-Golf: 32000 Wh example) */
    uint32_t min_wh;           /* minimum displayed energy, normally 0 */
    uint32_t current_wh;       /* current battery energy; 0 = derive from soc_pct/max_wh */
    uint16_t range_km;         /* current electric range */
    uint16_t full_range_km;    /* full-charge electric range; 0 = derive range/soc */
    uint8_t  low_range_warning;/* 0/1; if 0 the builder derives range_km < 40 */
    uint8_t  charging;         /* 0/1, for display/contracts only (not sent as ID 25 by the reference) */
    char     charging_json[1536];
    char     consumption_json[1024];
} evsoc_state;

typedef struct {
    const char *name;          /* display name, e.g. "e-Golf" */
    uint8_t     engine;        /* EVSOC_ENGINE_ELECTRIC */
    uint8_t     dc_connector;  /* EVSOC_CONNECTOR_CCS2 (1) */
    uint8_t     ac_connector;  /* EVSOC_CONNECTOR_TYPE2 (4, Mennekes) */
    uint32_t    dc_max_w;      /* 40000 for e-Golf CCS2 */
    uint32_t    ac_max_w;      /* 7200 for e-Golf Type 2 */
} evsoc_vehicle;

/* Build the inner sub-TLV payloads of VehicleInformationComponent (0x0014) and
 * VehicleStatusComponent (0x0015). The QNX hook passes these to the driver's
 * packet_addparam_blob(ctx, pkt, 0x0014/0x0015, data, len); the stock builder
 * table slots 0x14/0x15 are replaced, so nothing is duplicated.
 * Returns bytes written or 0 on error. */
size_t evsoc_build_vehicle_info_inner(uint8_t *out, size_t cap, const evsoc_vehicle *veh);
size_t evsoc_build_vehicle_status_inner(uint8_t *out, size_t cap);

/* Build both complete top-level TLVs (0x0014 + 0x0015) in one buffer; used by
 * the host tests / mock identification. Returns total bytes written or 0. */
size_t evsoc_build_vehicle_components(uint8_t *out, size_t cap, const evsoc_vehicle *veh);

/* Build compact JSON contract strings (trailing NUL is added by the TLV builder). */
size_t evsoc_build_charging_json(char *out, size_t cap, uint32_t max_wh);
size_t evsoc_build_consumption_json(char *out, size_t cap);

/* Initialise an example e-Golf state (77 %, 32000 Wh usable, 168 km, 10 s). */
void evsoc_state_default(evsoc_state *st);

/* Validate a state; returns 0 when it is not safe to put on the wire. */
int evsoc_state_valid(const evsoc_state *st);

/* Build the complete 0xA101 VehicleStatusUpdate message (header + TLVs).
 * Returns message length or 0 on error/overflow. */
size_t evsoc_build_status_update(uint8_t *out, size_t cap, const evsoc_state *st);

/* Parse a StartVehicleStatusUpdates (0xA100) TLV payload (without the 6-byte
 * message header) into a bitmask of requested ids:
 * bit 0=3, 1=6, 2=11, 3=15, 4=21, 5=22, 6=23, 7=24, 8=26, 9=27, 10=30.
 * Returns 1 when at least one known field was requested, 0 otherwise. */
unsigned evsoc_parse_start_payload(const uint8_t *payload, size_t len);

/* Parse the complete 0xA100 message (with 40 40 len len A1 00 header) for tests. */
unsigned evsoc_parse_start_message(const uint8_t *msg, size_t len);

/* Walk top-level TLVs of a framed 0x40 0x40 message. Returns 1 and fills
 * id/data/dlen, updating *off. Used by tests and by the hook log. */
int evsoc_next_tlv(const uint8_t *msg, size_t len, size_t *off, uint16_t *id,
                   const uint8_t **data, size_t *dlen);

uint16_t evsoc_rd16(const uint8_t *p);
uint32_t evsoc_rd32(const uint8_t *p);

#endif /* EVSOC_CORE_H */
