# Third-party notice / attribution

This directory is part of the GPL-3.0-or-later project in the repository root
(`../LICENSE`). Its own code (`src/`, `tests/`, `build.sh`, `install.sh` and the
binary built from `src/`) is licensed under GPL-3.0-or-later.

It interoperates with and adapts parts of
[octacon84/carplay-vc-dongle](https://github.com/octacon84/carplay-vc-dongle)
(GPL-3.0-or-later), which provides the V851SE SmartDongle AID second-screen
shim (`native111.so`) that must already be installed on the dongle:

- `assets/native_start.sh.orig` is the unmodified launcher from that project
  (MD5 `215ff3c2b18d630f91223cb41fe13766`).
- `payload/native_start.sh.evident` is derived from it; the only change is
  chaining `evident.so` behind `native111.so` via `LD_PRELOAD` (`EVSO`,
  `PRELOAD`, and a loader probe with fallback to `native111.so` only).
- The chunked upload helper in `install.sh` is adapted from that project's
  `installer/install.sh`.

No vendor firmware, vendor libraries, `sdDongle` binaries, `native111.so`
binaries, device dumps, VINs, logs or pairing data are redistributed here.
`native111.so` and the root `shell.cgi` channel are prerequisites installed by
the octacon84 project; the overlay only replaces the dongle's phone-facing EV
Identify metadata and remains removable.
