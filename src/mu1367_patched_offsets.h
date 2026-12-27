/* SPDX-License-Identifier: GPL-3.0-or-later
 * Layout constants for the CarPlay Maps MU1367 patched ipod-drvr-iap2.so
 * SHA-256 0ca39135a9f2326d9781ae7b010b96ad0355a97562d133d6dec8a1633921ee85.
 * Verified against the SD-card payload with tools/check_driver_layout.py.
 * The hook refuses any other driver.
 */
#ifndef EVSOC_MU1367_PATCHED_OFFSETS_H
#define EVSOC_MU1367_PATCHED_OFFSETS_H

#define EVSOC_DRIVER_SHA256 \
    "0ca39135a9f2326d9781ae7b010b96ad0355a97562d133d6dec8a1633921ee85"

#define EVSOC_IPOD_MODULE              0x00027e7c
#define EVSOC_ADDPARAM_BLOB            0x0001e2c4
#define EVSOC_IDENT_FUNCS              0x000a9af0

/* ident_info_funcs entries: each is {u32 id, builder_fn fn}. The stock driver
 * already has 0x14/0x15 entries, gated on ctx+0xa4 bit 0x800 (vehicle disabled
 * in the CarPlay Maps cfg). The hook replaces these two builder pointers with
 * EV-aware builders, so no component ID is duplicated. */
#define EVSOC_IDENT_VEHINFO_ID         0x000a9b90
#define EVSOC_IDENT_VEHINFO_BUILDER    0x000a9b94
#define EVSOC_VEHINFO_BUILDER          0x0000d190
#define EVSOC_IDENT_VEHSTATUS_ID       0x000a9b98
#define EVSOC_IDENT_VEHSTATUS_BUILDER  0x000a9b9c
#define EVSOC_VEHSTATUS_BUILDER        0x0000ce9c
#define EVSOC_IDENT_GPS_ID             0x000a9ba0 /* left untouched */
#define EVSOC_IDENT_GPS_BUILDER        0x000a9ba4
#define EVSOC_GPS_BUILDER              0x0000cb70

/* Control message group table (12-byte groups; 12-byte message entries). */
#define EVSOC_CTRL_MSG_TABLE           0x000ace80
#define EVSOC_GROUP50_NAME             0x0002518c
#define EVSOC_GROUP50_MESSAGES         0x000ae30c
#define EVSOC_GROUP68_NAME             0x000251bc
#define EVSOC_GROUP68_MESSAGES         0x000ae36c
#define EVSOC_GROUP52_SLOT             0x000ad258
#define EVSOC_GROUP_A1_SLOT            0x000ad60c /* name "Vehicle Status", 3 msgs */

/* Identification callback table slots (must stay untouched by this hook). */
#define EVSOC_IAP2_MSG_SLOT            0x000a9bd4
#define EVSOC_IAP2_MSG                 0x0000f4c8
#define EVSOC_IAP2_CLOSE_SLOT          0x000a9be8
#define EVSOC_IAP2_CLOSE               0x000107b4

/* Packet/link helpers. */
#define EVSOC_SENDLIST_POP             0x0001f198
#define EVSOC_SENDLIST_PUSH            0x0001ee00
#define EVSOC_LINK_SEND_MESSAGE        0x0001165c

/* RX memcpy callsite inside link_get_transport_data. */
#define EVSOC_RX_MEMCPY_RA             0x000125e8

/* Driver context field offsets (verified in the same driver disassembly). */
#define EVSOC_CTX_LINK_FLAGS           0x05c /* bit 0x2: link ready for outgoing iAP2 */
#define EVSOC_CTX_VEHICLE_SUBS         0x104 /* bit 0x1: 0xA100 subscription active */
#define EVSOC_LINK_READY_BIT           0x00000002u
#define EVSOC_VEHICLE_SUBSCRIBED_BIT   0x00000001u

#endif /* EVSOC_MU1367_PATCHED_OFFSETS_H */
