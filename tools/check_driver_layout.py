#!/usr/bin/env python3
"""Validate the CarPlay Maps MU1367 patched ipod-drvr-iap2.so against the hook's layout constants.
Read-only; no car. Usage: check_driver_layout.py <driver.so>
"""
import hashlib
import os
import shutil
import struct
import subprocess
import sys

EXPECTED_SHA = "0ca39135a9f2326d9781ae7b010b96ad0355a97562d133d6dec8a1633921ee85"
EXPECTED_SYMS = {
    "ipod_module": 0x27E7C,
    "packet_addparam_blob": 0x1E2C4,
    "packet_sendlist_pop": 0x1F198,
    "packet_sendlist_push": 0x1EE00,
    "link_send_message": 0x1165C,
    "iap2_msg": 0xF4C8,
    "ident_info_request": 0xE0AC,
    "link_get_transport_data": 0x12208,
    "ident_info_vehinfocomp": 0xD190,
    "ident_info_vehstatuscomp": 0xCE9C,
    "ident_info_gpscomp": 0xCB70,
}
# ident_info_funcs: {id, builder} entries; the hook replaces only 0x14/0x15 builders.
EXPECTED_IDENT_FUNCS = [
    ("ident_info_funcs[0x14].id", 0xA9B90, 0x14),
    ("ident_info_funcs[0x14].builder (stock, replaced at runtime)", 0xA9B94, 0xD190),
    ("ident_info_funcs[0x15].id", 0xA9B98, 0x15),
    ("ident_info_funcs[0x15].builder (stock, replaced at runtime)", 0xA9B9C, 0xCE9C),
    ("ident_info_funcs[0x16].id (GPS, untouched)", 0xA9BA0, 0x16),
    ("ident_info_funcs[0x16].builder (GPS, untouched)", 0xA9BA4, 0xCB70),
    ("iap2_msg callback slot (untouched)", 0xA9BD4, 0xF4C8),
    ("iap2_close callback slot (untouched)", 0xA9BE8, 0x107B4),
]
# Control message group 0xA1 ("Vehicle Status"): 3 messages.
EXPECTED_GROUP_A1 = [
    ("group 0xA1 name ptr", 0xAD60C, 0x230C4),
    ("group 0xA1 messages ptr", 0xAD610, 0xAE39C),
    ("group 0xA1 count", 0xAD614, 3),
    ("group 0xA1 msg[0] 0xA100 flags (host->accessory)", 0xAE3A0, 2),
    ("group 0xA1 msg[1] 0xA101 flags (accessory->host)", 0xAE3AC, 1),
    ("group 0xA1 msg[2] 0xA102 flags (host->accessory)", 0xAE3B8, 2),
]


def main() -> int:
    if len(sys.argv) != 2:
        print(__doc__)
        return 2
    path = sys.argv[1]
    data = open(path, "rb").read()
    fails = 0

    def check(name, ok, detail=""):
        nonlocal fails
        print(("PASS " if ok else "FAIL ") + name + ((": " + detail) if detail else ""))
        if not ok:
            fails += 1

    sha = hashlib.sha256(data).hexdigest()
    check("driver SHA-256", sha == EXPECTED_SHA, sha)

    out = subprocess.check_output(["nm", "-n", path], text=True, errors="replace")
    syms = {}
    for line in out.splitlines():
        parts = line.split()
        if len(parts) >= 3:
            try:
                syms[parts[2]] = int(parts[0], 16)
            except ValueError:
                pass
    for name, want in EXPECTED_SYMS.items():
        got = syms.get(name)
        check("symbol " + name, got == want, ("0x%x" % got) if got is not None else "missing")

    # ELF section map for virtual-address reads.
    e_shoff = struct.unpack_from("<I", data, 32)[0]
    e_shentsize = struct.unpack_from("<H", data, 46)[0]
    e_shnum = struct.unpack_from("<H", data, 48)[0]
    secs = [struct.unpack_from("<IIIIIIIIII", data, e_shoff + i * e_shentsize)
            for i in range(e_shnum)]

    def vread(addr, n):
        for s in secs:
            if s[1] == 8:
                continue
            if s[3] <= addr and addr + n <= s[3] + s[5]:
                off = s[4] + addr - s[3]
                return data[off:off + n]
        return None

    def vstr(addr):
        b = vread(addr, 64)
        return b.split(b"\0", 1)[0].decode("ascii", "replace") if b else None

    for label, addr, want in EXPECTED_IDENT_FUNCS + EXPECTED_GROUP_A1:
        b = vread(addr, 4)
        got = struct.unpack("<I", b)[0] if b else None
        check(label, got == want, ("0x%x" % got) if got is not None else "unmapped")

    check("group 0xA1 name string", vstr(0x230C4) == "Vehicle Status", repr(vstr(0x230C4)))
    check("group 0xA1 msg[0] name", vstr(0x2566C) == "StartVehicleStatusUpdates", repr(vstr(0x2566C)))
    check("group 0xA1 msg[1] name", vstr(0x25688) == "VehicleStatusUpdate", repr(vstr(0x25688)))
    check("group 0xA1 msg[2] name", vstr(0x2569C) == "StopVehicleStatusUpdates", repr(vstr(0x2569C)))

    # Group 0x52 is CarPlay Maps' route guidance and must stay untouched.
    group52 = vread(0xAD258, 12)
    check("group 0x52 slot untouched (three zero words)",
          group52 == b"\0" * 12, group52.hex() if group52 else "unmapped")
    # Config keys used for message advertisement ([ident] sendmsgs / recvmsgs).
    check("'ident' cfg key string", vstr(0x2303C) == "ident", repr(vstr(0x2303C)))
    check("'sendmsgs' cfg key string", vstr(0x23070) == "sendmsgs", repr(vstr(0x23070)))
    check("'recvmsgs' cfg key string", vstr(0x23044) == "recvmsgs", repr(vstr(0x23044)))
    # Context field offsets used by the sender gate (link flag + 0xA100 subscription).
    # vehicle_recv_start at 0x21a50 ORs bit 0 into [ctx+0x104]; see disassembly check below.
    objdump = shutil.which("llvm-objdump") or (
        "/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/llvm-objdump")
    if os.path.exists(objdump):
        dis = subprocess.check_output([
            objdump, "-d", "--no-show-raw-insn",
            "--start-address=0x21a50", "--stop-address=0x21a88", path,
        ], text=True, errors="replace")
        check("vehicle_recv_start sets ctx+0x104 bit 0 (subscription flag)",
              "[r6, #0x104]" in dis and "orr" in dis, "checked disassembly 0x21a50..0x21a88")
    else:
        print("SKIP vehicle_recv_start disassembly check (llvm-objdump not found)")
    print("RESULT:", "PASS" if fails == 0 else "FAIL")
    return 0 if fails == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
