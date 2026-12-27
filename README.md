# SOC CarPlay e-Golf

**Live traction-battery state of charge (SoC) and electric range for Apple Maps EV routing on a VW MIB2 High (Discover Pro) head unit.**

[![License: GPL-3.0-or-later](https://img.shields.io/badge/license-GPL--3.0--or--later-blue.svg)](LICENSE)
[![Platform: MIB2 High / MU1367](https://img.shields.io/badge/platform-MIB2%20High%20%C2%B7%20MU1367-0f766e.svg)](#compatibility)
[![Status: tested in car](https://img.shields.io/badge/status-tested%20in%20car-16a34a.svg)](#what-works)

This plugin teaches the iPhone what the e-Golf already knows: how full the traction battery is and how far it goes. Apple Maps shows the real SoC under **Vehicles** and uses it for EV routing — arrival charge, range and charging stops — on the CarPlay screen.

<table>
<tr>
<td align="center" width="33%"><img src="docs/images/iphone-vehicle.jpg" alt="Apple Maps Vehicles page showing e-Golf 60 %"><br><sub>Apple Maps → Vehicles: live e-Golf SoC, CCS2 + Mennekes</sub></td>
<td align="center" width="33%"><img src="docs/images/iphone-route.jpg" alt="Apple Maps EV route with charging stops"><br><sub>EV routing: live start SoC, arrival SoC, charging stops</sub></td>
<td align="center" width="33%"><img src="docs/images/carplay-arrival.jpg" alt="CarPlay Apple Maps trip panel showing arrival SoC"><br><sub>CarPlay: battery on arrival on the trip panel</sub></td>
</tr>
</table>

*Screenshots from a test vehicle, cropped and stripped of metadata.*

---

## What works

- **Live SoC** from the car's own HMI (`DSICarHybrid` / `DSICarEco`) → Apple Maps **Vehicles** page and EV routing (no static values, updates while driving).
- **Apple Maps EV routing** on CarPlay: estimated battery on arrival and automatic charging stops, using the car's live SoC/range and editable charging/consumption models.
- **AID map stays untouched**: CarPlay Maps keeps mirroring the Apple Maps cluster stream to the Active Info Display.
- **Fail-closed installer** with SHA-256 checks, backups, rollback and an uninstaller.
- Everything runs through a **Green Engineering Menu (GEM)** menu entry on the unit.

> The green battery badge inside the AID cluster view is **not solved yet** — Apple Maps currently draws the SoC on the iPhone/CarPlay main screens, not in the cluster video stream. See [Open issues](#open-issues).

---

## How it works

```mermaid
flowchart LR
    A[DSICarHybrid<br/>updateHybridCharge → SoC %] --> C[EvSocFeed.jar<br/>HMI Java 1.2 shim]
    B[DSICarEco<br/>current range, residual energy] --> C
    C -->|writes every 2 s| D[//dev/shmem/evsoc.live/]
    D -->|read every 200 ms| E[libev_mu1367.so<br/>LD_PRELOAD in mm-ipod]
    E -->|ident: VehicleInformation + VehicleStatus<br/>0xA101 every 10 s| F[Apple Maps EV routing]
    F --> G[iPhone: Vehicles + arrival SoC + charging stops]
    F --> H[CarPlay main screen → CarPlay Maps mirror → AID]
```

1. **`EvSocFeed.jar`** (prebuilt Java 1.2 / J9 shim for MU1367 HMI `H29.319.75`) is prepended to the HMI boot classpath in `lsd.sh`. It taps the stock HMI callbacks for SoC and range and writes a heartbeat snapshot to `/dev/shmem/evsoc.live`.
2. **`libev_mu1367.so`** is preloaded into `mm-ipod` by the `mm-ipod` launcher wrapper. After verifying the CarPlay Maps driver (SHA-256 and table layout) it:
   - replaces the stock `VehicleInformationComponent` (0x14) and `VehicleStatusComponent` (0x15) identification builders with EV-aware ones (electric, e-Golf, CCS2 40 kW, Type 2 7.2 kW; EV status flags 3, 6, 11, 15, 21, 30),
   - listens read-only on the iAP2 receive path for `StartVehicleStatusUpdates` (`0xA100`) / `StopVehicleStatusUpdates` (`0xA102`),
   - sends `VehicleStatusUpdate` (`0xA101`) immediately and every 10 s while subscribed, with `range`, `range_electric`, `min/current/max energy`, `displayed_battery_percentage ×1000`, charging/consumption JSON contracts and `max_range_electric`.
   - Live values take precedence; if `/dev/shmem/evsoc.live` is missing, invalid or its heartbeat stops, the hook falls back to the static values in `ev.conf`.
3. **`iap2.cfg`** is a copy of the CarPlay Maps configuration with only the `[ident]` lines extended:
   `sendmsgs=…,0xA101`, `recvmsgs=…,0xA100,0xA102`. The original `/mnt/system/etc/mm/iap2.cfg` is never modified.
4. **`mm-ipod` launcher** (`mm-ipod` in the payload) replaces `/mnt/app/armle/usr/sbin/mm-ipod`. It verifies the saved stock `mm-ipod` (`de99a7f4…`, 40 297 bytes), sets `LD_PRELOAD` and redirects the `config=…` token in the `-d` argument to `/mnt/app/evsoc/iap2.cfg`. `/mnt/app/evsoc/disable` makes it run the stock binary unchanged.

---

## Compatibility

Currently supported (fail-closed — anything else is refused before the first write):

| Component | Required value |
|---|---|
| Head unit | MIB2 High (Discover Pro), VW **MU1367 K4525**, AID **791** 12.3" |
| HMI | `/ifs/lsd.jxe` size 55 840 541 bytes, SHA-256 `09167f1d0ae5340e992821bf92a56bcc5d45965b1dc24af3e4cc9d096a07507a` (HMI `H29.319.75`) |
| CarPlay Maps | **v1.7.0-e**, driver `ipod-drvr-iap2.so` SHA-256 `0ca39135a9f2326d9781ae7b010b96ad0355a97562d133d6dec8a1633921ee85` |
| CarPlay Maps config | `/mnt/system/etc/mm/iap2.cfg` SHA-256 `0d41293494fbac1ec4aa73dce0082e5ffcb656f4164aef8f0afbda48f25f8713` |
| Stock `mm-ipod` | SHA-256 `de99a7f4dd941589c6d5173b7601856275c4ea615229058ec84b8e3efa748d27`, 40 297 bytes |
| Toolbox | MIB2 Toolbox / Green Engineering Menu installed |
| Phone | iPhone with CarPlay (EV routing set up) |
| Connection | USB cable directly to the unit (unplug any CarPlay SmartDongle) |

Other firmware trains (e.g. P4521, other CarPlay Maps versions) need new offsets/hashes — see [Open issues](#open-issues).

---

## Installation

1. **Copy the SD tree** from this repository to the root of a FAT32 SD card, merging into the existing MIB2 Toolbox card:
   - `installer/sd/Custom/evsoc/…`
   - `installer/sd/Toolbox/GEM/evsoc.esd`
   - `installer/sd/Toolbox/scripts/evsoc_*.sh`
   
   Existing `Custom/` and `Toolbox/` files are not overwritten.
2. **In the car:** insert the SD card, open the **Green Engineering Menu** and run **Update toolbox** once. This installs the small GEM helper scripts under `/mnt/app/eso/hmi/engdefs/` and adds:
   **MQB Coding → Customization → EV-Status**.
3. Open **EV-Status** and choose **EV-Status installieren / aktualisieren**. The installer checks every hash (firmware, driver, config, stock `mm-ipod`, payload), backs up the stock `mm-ipod` and `lsd.sh`, installs the files and adds `EvSocFeed.jar` to the boot classpath.
   Success ends with `EVSOC_INSTALL_OK`. Logs are written to `Log/evsoc/` on the SD card.
4. **Reboot the unit** (Toolbox → Reboot unit or hold the power knob).
5. **iPhone:** connect by USB cable to CarPlay. If EV routing was not set up before, open Apple Maps on the iPhone while connected:
   - Maps → profile → **Vehicles**: the e-Golf should appear with its live SoC and connector type CCS2/Mennekes.
   - If the vehicle list is missing, go to iPhone Settings → General → CarPlay → forget the car, reconnect, and accept the EV routing prompt; then plan a route in Apple Maps.
6. The EV-Status **Status** entry shows hashes, the live snapshot and the hook log.

### Uninstall

GEM → **EV-Status → EV-Status entfernen**: restores the verified stock `mm-ipod` (from `/mnt/app/evsoc/backup/mm-ipod.stock` or the SD backup `Log/evsoc/mm-ipod.stock.backup`), removes the `EvSocFeed.jar` entry from `lsd.sh` and deletes `/mnt/app/evsoc`. Reboot afterwards.

Immediate kill switch without uninstalling: create `/mnt/app/evsoc/disable` and restart `mm-ipod` / reboot; the launcher then runs the stock binary without the hook.

---

## What changes on the unit

| Path | Change | Backup / undo |
|---|---|---|
| `/mnt/app/evsoc/` | new: hook, launcher copy, `EvSocFeed.jar`, `iap2.cfg`, `ev.conf`, `evsoc_verify`, `SHA256SUMS` | removed by uninstall |
| `/mnt/app/evsoc/backup/mm-ipod.stock` | copy of stock `mm-ipod` | restored by uninstall; extra off-device copy on SD under `Log/evsoc/mm-ipod.stock.backup` |
| `/mnt/app/evsoc/backup/lsd.sh.orig` | copy of `lsd.sh` before the boot-classpath edit | used by installer rollback |
| `/mnt/app/armle/usr/sbin/mm-ipod` | replaced by the launcher wrapper | stock restored by uninstall |
| `/mnt/app/eso/hmi/lsd/lsd.sh` | one `-Xbootclasspath/p:/mnt/app/evsoc/EvSocFeed.jar:` entry added to the existing `BOOTCLASSPATH` prepend line | token removed by uninstall |
| `/mnt/app/eso/hmi/engdefs/evsoc.esd`, `scripts/mqb/evsoc_*.sh` | GEM menu helpers (after Update toolbox) | harmless; can be deleted manually |
| `ipod-drvr-iap2.so`, `/mnt/system/etc/mm/iap2.cfg`, `core.so`, `dio_manager`, CarPlay JARs, HMI JARs, coding, cluster | **not modified** | — |

The installer aborts before touching anything if a hash, layout or syntax check fails. It writes through temporary files and renames them only after verification.

---

## Configuration

`/mnt/app/evsoc/ev.conf` holds fallback values and the vehicle profile:

```ini
soc=77
range_km=168
full_range_km=218
max_wh=32000
min_wh=0
current_wh=24640
low_range_warning=0
charging=0
interval_s=10
name=e-Golf
dc_max_w=40000
ac_max_w=7200
```

While the live feed is running, SoC and range come from the car (charging/plug state is prepared; see [Open issues](#open-issues)). `max_wh`, connectors, name and the charging/consumption contracts are still profile values.

---

## Build and test

The C code is portable C99 and tested on the host:

```sh
make test        # core tests, launcher rewrite test, installer/uninstaller mock-root tests
make host-audit  # compile the QNX hook/launcher sources with host warnings
```

QNX 6.5 ARMv7 cross-build (needs Docker and the
[`luka-dev/qnx65-armv7-toolchain`](https://github.com/luka-dev/qnx65-armv7-toolchain) image `qnx65-armv7-toolchain:8.5`):

```sh
./build-qnx.sh   # builds libev_mu1367.so, mm-ipod, evsoc_verify twice and compares hashes
```

`EvSocFeed.jar` is a prebuilt shim for the MU1367 HMI `H29.319.75`; its own helper
source is in `livefeed/src/evsoc/feed/EvSocFeed.java`. It is not rebuilt from this
repository because the stock HMI class it extends is proprietary.

Repository layout:

```
├── src/                 C core, live parser, LD_PRELOAD hook, launcher, verifier, SHA-256
├── tests/               host tests
├── livefeed/            EvSocFeed helper source + notes on the prebuilt JAR
├── installer/           install/uninstall/status/dump scripts, GEM wrappers, payload, host tests
│   ├── payload/         prebuilt QNX binaries, EvSocFeed.jar, iap2.cfg, ev.conf, SHA256SUMS
│   └── sd/              ready-to-copy SD tree
├── config/              example fallback config
├── tools/               driver layout checker
└── docs/images/         screenshots
```

---

## Troubleshooting

| Symptom | Check |
|---|---|
| Install refuses with `…_HASH_MISMATCH` / `…REQUIRED` | Unit or CarPlay Maps version differs from the [compatibility table](#compatibility). Nothing was changed. |
| Install refuses with `LSD_SH_LAYOUT_UNSUPPORTED` | `lsd.sh` layout differs; do not force it. |
| Apple Maps still shows 77 % / 168 km | Live feed not active. Run GEM → EV-Status → **Status** and inspect `Log/evsoc/latest-status.log`: `evsoc.live` must exist (`soc=…`, `range_km=…`, `end=1`) and `evsoc.log` must contain `live_values_applied`. |
| `evsoc.live` missing | HMI did not load `EvSocFeed.jar` (check `lsd.sh` entry and reboot) or `/dev/shmem` write failed. |
| Vehicles list missing in Apple Maps | Forget and reconnect CarPlay on the iPhone, then open Apple Maps while connected. |
| No charging stops / odd arrival % | Charging and consumption contracts are still example curves; see open issues. |

---

## Open issues

Tracked on GitHub:

- [#1 AID: grüner Akku-Badge erscheint nicht im Apple-Maps-Cluster-Stream](https://github.com/amnesia106/SOC-Carplay-eGolf/issues/1)
- [#2 Verbrauchs- und Ladekurven kalibrieren; Vollreichweite aus Live-Reichweite/SoC ableiten](https://github.com/amnesia106/SOC-Carplay-eGolf/issues/2)
- [#3 ResidualEnergy, Lade- und Steckerzustand anbinden (0xA101 Feld 25/28)](https://github.com/amnesia106/SOC-Carplay-eGolf/issues/3)
- [#4 Unterstützung weiterer Firmware- und CarPlay-Maps-Versionen](https://github.com/amnesia106/SOC-Carplay-eGolf/issues/4)

---

## Privacy and disclaimer

- This repository contains **no firmware images, no vehicle dumps, no VIN, no logs, no pairing data and no personal data**. The screenshots are cropped and stripped of metadata.
- It installs only on top of a unit that already runs the required stock firmware and CarPlay Maps layer; it does not bypass any paid feature, licence or Apple authentication.
- Modifying a head unit can break CarPlay or the HMI. Use at your own risk, keep the on-unit backup, and only install if the installer's checks pass.
- Not affiliated with or endorsed by Volkswagen, Harman, Apple, BlackBerry/QNX or the CarPlay Maps authors.

## Credits

- [andy83-projects/mh2p-cluster](https://github.com/andy83-projects/mh2p-cluster) — iAP2 EV status reference (`evroute`, `EvDataFeed`)
- [samrum/egmp-carplay-ev-routing](https://github.com/samrum/egmp-carplay-ev-routing) — iAP2 EV fields/contracts reference
- [brisoleg/e-golf-mib2](https://github.com/brisoleg/e-golf-mib2) — MU1367 AID / launcher / stock hash reference
- [tomasz-twardzicki/MHI2-Carplay-Maps](https://github.com/tomasz-twardzicki/MHI2-Carplay-Maps) / omonob — CarPlay Maps VC integration for MU1367/AID 791
- [luka-dev/qnx65-armv7-toolchain](https://github.com/luka-dev/qnx65-armv7-toolchain) — QNX 6.5 cross-toolchain
- [jilleb/mib2-toolbox](https://github.com/jilleb/mib2-toolbox) — Green Engineering Menu / Toolbox

## License

[GNU General Public License v3.0 or later](LICENSE) for this project's own code.
