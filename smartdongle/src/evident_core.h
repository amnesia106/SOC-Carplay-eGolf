/* SPDX-License-Identifier: GPL-3.0-or-later
 *
 * Pure iAP2 IdentificationInformation (0x1D01) rewrite for the SmartDongle
 * phone-facing Identify. Host-testable, no OS dependencies.
 *
 * The stock dongle default builder advertises a basic, non-EV
 * VehicleInformationComponent (no connectors, no charging power) and no
 * VehicleStatusComponent; its message lists also omit 0xA100..0xA102.
 * This rewrite keeps every other Identify parameter intact and only:
 *   - adds 0xA101 to parameter 6 (messages sent by accessory),
 *   - adds 0xA100 and 0xA102 to parameter 7 (messages received from device),
 *   - replaces parameter 20 with the e-Golf EV VehicleInformationComponent,
 *   - replaces parameter 21 with the EV VehicleStatusComponent.
 * It is idempotent and fails closed: returns 0 for anything it cannot parse.
 */
#ifndef EVIDENT_CORE_H
#define EVIDENT_CORE_H

#include <stddef.h>
#include <stdint.h>

#define EV_IDENTIFY_MSG_ID        0x1D01u
#define EV_ID_STATUS_START        0xA100u
#define EV_ID_STATUS_UPDATE       0xA101u
#define EV_ID_STATUS_STOP         0xA102u

#define EV_PARAM_MSGS_SENT        0x0006u
#define EV_PARAM_MSGS_RECV        0x0007u
#define EV_PARAM_VEHICLE_INFO     0x0014u /* 20 */
#define EV_PARAM_VEHICLE_STATUS   0x0015u /* 21 */

#define EV_CID_VEHICLE_INFO       0x0F20u
#define EV_CID_VEHICLE_STATUS     0x0F21u

/* e-Golf static vehicle metadata (the same values the wired MIB2 hook uses). */
#define EV_E_GOLF_NAME            "e-Golf"
#define EV_ENGINE_ELECTRIC        2u
#define EV_CONNECTOR_CCS2         1u
#define EV_CONNECTOR_TYPE2        4u
#define EV_POWER_CCS2_W           40000u
#define EV_POWER_TYPE2_W          7200u

typedef struct {
    unsigned removed_info;      /* existing param 20 entries dropped */
    unsigned removed_status;    /* existing param 21 entries dropped */
    int added_sent;             /* 0xA101 was appended to param 6 */
    int added_recv;             /* at least one of 0xA100/0xA102 appended to param 7 */
    int inserted_sent_list;     /* param 6 was missing and created */
    int inserted_recv_list;     /* param 7 was missing and created */
} ev_rewrite_stats;

/* Rewrite one raw iAP2 message buffer (starting with 40 40 len_hi len_lo
 * 1D 01) into out. Returns the new total length, or 0 if the input is not a
 * well-formed 0x1D01 message, does not fit outcap, or is malformed.
 * On 0 the caller must keep using the original buffer untouched. */
size_t ev_rewrite_identify(const uint8_t *in, size_t inlen,
                           uint8_t *out, size_t outcap,
                           ev_rewrite_stats *stats);

#endif
