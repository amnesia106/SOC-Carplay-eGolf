# SOC CarPlay e-Golf

**Live traction-battery state of charge (SoC) and electric range for Apple Maps EV routing on a VW MIB2 High (Discover Pro) head unit.**

[![License: GPL-3.0-or-later](https://img.shields.io/badge/license-GPL--3.0--or--later-blue.svg)](LICENSE)
[![Platform: MIB2 High / MU1367](https://img.shields.io/badge/platform-MIB2%20High%20%C2%B7%20MU1367-0f766e.svg)](#compatibility)
[![Status: tested in car](https://img.shields.io/badge/status-tested%20in%20car-16a34a.svg)](#what-works)

**Language:** English · [Deutsch](#deutsch)

> [!WARNING]
> **Use at your own risk!** Modifying the head unit can break CarPlay or the HMI. This project comes with **no warranty**; install only on a compatible unit, keep the backups and use the fail-closed installer. Not affiliated with or endorsed by Volkswagen, Harman, Apple, BlackBerry/QNX or the CarPlay Maps authors.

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
- **Native wireless CarPlay (CarPlay Maps v1.7.3)** is supported too: the installer swaps in an EV-enabled `wlcpd` (built from the GPL-3.0 open wireless source) with the same live feed, backup and rollback. Cable, SmartDongle and native wireless all feed Apple Maps.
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
| CarPlay Maps | **v1.7.0-e** (tested in car) and **v1.7.3** (same driver/config hashes; use the [CarPlay Maps update](#updating-carplay-maps) detach/reattach steps), driver `ipod-drvr-iap2.so` SHA-256 `0ca39135a9f2326d9781ae7b010b96ad0355a97562d133d6dec8a1633921ee85` |
| CarPlay Maps config | `/mnt/system/etc/mm/iap2.cfg` SHA-256 `0d41293494fbac1ec4aa73dce0082e5ffcb656f4164aef8f0afbda48f25f8713` |
| CarPlay Maps v1.7.3 wireless `wlcpd` | stock `/mnt/app/wlcp/bt/wlcpd` SHA-256 `62153a275a9fa1f818883f11470b6f33f6d896804e5a5b630e2a60d6940d3dbb`, 187 108 bytes; replaced by EV build `ee0945894b6e3bf0bd1d25ba4739114ada5a9fb96e84553e97f4e401368a1b03` when exact stock found (other versions left untouched) |
| Stock `mm-ipod` | SHA-256 `de99a7f4dd941589c6d5173b7601856275c4ea615229058ec84b8e3efa748d27`, 40 297 bytes |
| Toolbox | MIB2 Toolbox / Green Engineering Menu installed |
| Phone | iPhone with CarPlay (EV routing set up) |
| Connection | USB cable, CarPlay SmartDongle (with [`smartdongle/`](smartdongle/) EV-Identify overlay when using the AID shim) **or** CarPlay Maps v1.7.3 native wireless (EV-enabled `wlcpd`, see [`wireless/`](wireless/)) |

Other firmware trains (e.g. P4521) or CarPlay Maps versions with a different driver/config need new offsets/hashes — see [Open issues](#open-issues).

> **CarPlay Maps v1.7.3 note:** native wireless CarPlay uses its own iAP2 stack in `wlcpd`, outside the `mm-ipod` hook. The EV installer therefore also replaces the exact v1.7.3 stock `wlcpd` with an EV-enabled build (same `ev.conf`/`/dev/shmem/evsoc.live` feed, backed up and restored on detach/uninstall). If another `wlcpd` version is found, it is left untouched and EV routing stays cable/SmartDongle-only. See [`wireless/`](wireless/) and [#5](https://github.com/amnesia106/SOC-Carplay-eGolf/issues/5).

> **SmartDongle EV Identify overlay:** when a SmartDongle/V851SE runs the AID second-screen shim (`native111.so` from `octacon84/carplay-vc-dongle`), the MIB2 EV hook already delivers live `0xA101` SoC/range, but the dongle rebuilds the phone-facing iAP2 Identify and omits the EV connector/status metadata. [`smartdongle/`](smartdongle/) provides an optional GPL-3.0-or-later preload overlay (`evident.so`) that rewrites only the dongle's phone-facing `0x1D01` Identify (e-Golf, electric, CCS2 40 kW / Type 2 7.2 kW, message IDs `0xA100`–`0xA102`), leaving the live feed untouched. It has its own `install.sh`/`remove`, no firmware flash; tested in the car with live SoC/range and CCS2/Mennekes in Apple Maps. See also [#5](https://github.com/amnesia106/SOC-Carplay-eGolf/issues/5).

---

## Installation

1. **Copy the SD tree** from this repository to the root of a FAT32 SD card, merging into the existing MIB2 Toolbox card:
   - `installer/sd/Custom/evsoc/…`
   - `installer/sd/Toolbox/GEM/evsoc.esd`
   - `installer/sd/Toolbox/scripts/evsoc_*.sh`
   
   Existing `Custom/` and `Toolbox/` files are not overwritten.
2. **In the car:** insert the SD card, open the **Green Engineering Menu** and run **Update toolbox** once. This installs the small GEM helper scripts under `/mnt/app/eso/hmi/engdefs/` and adds:
   **MQB Coding → Customization → EV-Status**.
3. Open **EV-Status** and choose **EV-Status installieren / aktualisieren**. The installer checks every hash (firmware, driver, config, stock `mm-ipod`, payload), backs up the stock `mm-ipod`, `lsd.sh` and (when the exact v1.7.3 stock `wlcpd` is present) the CarPlay Maps wireless `wlcpd`, installs the files, adds `EvSocFeed.jar` to the boot classpath and activates the EV `wlcpd`.
   Success ends with `EVSOC_INSTALL_OK` (or a warning if an unknown `wlcpd` was left untouched). Logs are written to `Log/evsoc/` on the SD card.
4. **Reboot the unit** (Toolbox → Reboot unit or hold the power knob).
5. **iPhone:** connect to CarPlay — either by USB cable directly or through a CarPlay SmartDongle (both tested). If EV routing was not set up before, open Apple Maps on the iPhone while connected:
   - Maps → profile → **Vehicles**: the e-Golf should appear with its live SoC and connector type CCS2/Mennekes.
   - If the vehicle list is missing, go to iPhone Settings → General → CarPlay → forget the car, reconnect, and accept the EV routing prompt; then plan a route in Apple Maps.
6. The EV-Status **Status** entry shows hashes, the live snapshot and the hook log.

### Updating CarPlay Maps

CarPlay Maps updates (for example **v1.7.0-e → v1.7.3**) remove their old wireless layer first and verify `lsd.sh` and `/mnt/app/wlcp/bt/wlcpd` against that layer's installed file hashes. Our `EvSocFeed.jar` boot entry and EV `wlcpd` make that check fail (`INSTALLED_FILES_CHANGED_USE_RECOVER` / `UNKNOWN_CHANGED_TARGET_PRESERVED`), so detach both first and reattach them afterwards:

1. **Update toolbox** from the new CarPlay Maps SD (GEM → Update toolbox) so the EV-Status helper scripts are refreshed.
2. **Detach the EV boot entry:** GEM → **MQB Coding → Customization → EV-Status → Vor CarPlay-Maps-Update: EV-Status abkoppeln**, or run on the unit:
   `/bin/ksh /fs/sda0/Custom/evsoc/installer/detach.sh`
   
   It removes only our token from `lsd.sh`, restores the stock `wlcpd` if the EV one was active, verifies both against the installed CarPlay Maps wireless layer's `installed.index` hashes and reports `EVSOC_DETACH_OK`. EV files, `mm-ipod` launcher and backups stay in place; the live feed is paused and the hook falls back to the static values in `ev.conf` until reattached.
3. **Run the CarPlay Maps update** exactly as described in its `START_HERE.md` (phones off, repeat INSTALL and restarts until it reports `V173_COMPLETE`, or the equivalent final line of the new release).
4. **Reattach and verify:** GEM → **EV-Status → EV-Status installieren / aktualisieren** (`EVSOC_INSTALL_OK`, refreshes `/mnt/app/evsoc/backup/lsd.sh.orig` to the new CarPlay Maps `lsd.sh` and reinstalls the EV `wlcpd`), reboot, then check **Status**: it must show `lsd.sh live feed: ACTIVE` and `wireless wlcpd: EV-PATCHED`.

The driver `ipod-drvr-iap2.so` and `/mnt/system/etc/mm/iap2.cfg` are byte-identical between v1.7.0-e and v1.7.3, so the EV installer's hash checks pass unchanged. Detach fails closed without touching `lsd.sh` if its result does not match the CarPlay Maps receipt.

### Uninstall

GEM → **EV-Status → EV-Status entfernen**: restores the verified stock `mm-ipod` (from `/mnt/app/evsoc/backup/mm-ipod.stock` or the SD backup `Log/evsoc/mm-ipod.stock.backup`), removes the `EvSocFeed.jar` entry from `lsd.sh` and deletes `/mnt/app/evsoc`. Reboot afterwards.

Immediate kill switch without uninstalling: create `/mnt/app/evsoc/disable` and restart `mm-ipod` / reboot; the launcher then runs the stock binary without the hook.

---

## What changes on the unit

| Path | Change | Backup / undo |
|---|---|---|
| `/mnt/app/evsoc/` | new: hook, launcher copy, `EvSocFeed.jar`, `iap2.cfg`, `ev.conf`, `evsoc_verify`, `SHA256SUMS` | removed by uninstall |
| `/mnt/app/evsoc/backup/mm-ipod.stock` | copy of stock `mm-ipod` | restored by uninstall; extra off-device copy on SD under `Log/evsoc/mm-ipod.stock.backup` |
| `/mnt/app/evsoc/backup/lsd.sh.orig` | copy of `lsd.sh` before the boot-classpath edit; refreshed on reattach after a CarPlay Maps update | installer rollback uses a per-run pre-install snapshot |
| `/mnt/app/evsoc/backup/wlcpd.stock` | copy of stock CarPlay Maps v1.7.3 `wlcpd` (only when exact stock hash found) | restored by detach/uninstall; extra copy on SD under `Log/evsoc/wlcpd.stock.backup` |
| `/mnt/app/armle/usr/sbin/mm-ipod` | replaced by the launcher wrapper | stock restored by uninstall |
| `/mnt/app/wlcp/bt/wlcpd` | replaced by the EV-enabled `wlcpd` when the exact v1.7.3 stock binary is present (wireless EV status) | stock restored by detach/uninstall; other versions are left untouched |
| `/mnt/app/eso/hmi/lsd/lsd.sh` | one `-Xbootclasspath/p:/mnt/app/evsoc/EvSocFeed.jar:` entry added to the existing `BOOTCLASSPATH` prepend line | token removed by uninstall |
| `/mnt/app/eso/hmi/engdefs/evsoc.esd`, `scripts/mqb/evsoc_*.sh` | GEM menu helpers (after Update toolbox) | harmless; can be deleted manually |
| `ipod-drvr-iap2.so`, `/mnt/system/etc/mm/iap2.cfg`, `core.so`, `dio_manager`, CarPlay JARs, HMI JARs, other `wlcpd` versions, coding, cluster | **not modified** | — |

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
make test        # core tests, launcher rewrite test, installer/uninstaller mock-root tests, SmartDongle Identify rewrite tests
make host-audit  # compile the QNX hook/launcher sources with host warnings
```

QNX 6.5 ARMv7 cross-build (needs Docker and the
[`luka-dev/qnx65-armv7-toolchain`](https://github.com/luka-dev/qnx65-armv7-toolchain) image `qnx65-armv7-toolchain:8.5`):

```sh
./build-qnx.sh   # builds libev_mu1367.so, mm-ipod, evsoc_verify twice and compares hashes
```

The EV-enabled wireless `wlcpd` is built from the GPL-3.0 openwl source with
the patch in [`wireless/`](wireless/); the prebuilt binary is part of the
payload. `make test` covers the EV wireless helpers as well as the installer,
detach and uninstall paths including the wireless `wlcpd` backup/restore.

`EvSocFeed.jar` is a prebuilt shim for the MU1367 HMI `H29.319.75`; its own helper
source is in `livefeed/src/evsoc/feed/EvSocFeed.java`. It is not rebuilt from this
repository because the stock HMI class it extends is proprietary.

Repository layout:

```
├── src/                 C core, live parser, LD_PRELOAD hook, launcher, verifier, SHA-256
├── tests/               host tests
├── livefeed/            EvSocFeed helper source + notes on the prebuilt JAR
├── installer/           install/uninstall/detach/status/dump scripts, GEM wrappers, payload, host tests
│   ├── payload/         prebuilt QNX binaries (incl. EV wlcpd), EvSocFeed.jar, iap2.cfg, ev.conf, SHA256SUMS
│   └── sd/              ready-to-copy SD tree
├── wireless/            GPL-3.0 patch + build notes for the EV-enabled wlcpd
├── smartdongle/         optional SmartDongle EV-Identify preload overlay (GPL-3.0, not part of the SD installer)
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
| CarPlay Maps update fails with `INSTALLED_FILES_CHANGED_USE_RECOVER` / `UNKNOWN_CHANGED_TARGET_PRESERVED` | EV boot entry was still attached. Run **EV-Status → Vor CarPlay-Maps-Update: EV-Status abkoppeln** first (must end with `EVSOC_DETACH_OK`), then repeat INSTALL/restart as the CarPlay Maps guide says. |
| Status shows `lsd.sh live feed: DETACHED` or Apple Maps shows the fallback 77 % / 168 km | Detached for a CarPlay Maps update. Run **EV-Status → EV-Status installieren / aktualisieren**, reboot, check **Status** shows `ACTIVE`. |
| Status shows `wireless wlcpd: STOCK` or `DIFF` | Wireless EV daemon is not active. `STOCK` after an update: run **EV-Status installieren / aktualisieren** and reboot. `DIFF` or install warning about skipped wireless path: the installed CarPlay Maps `wlcpd` is not the supported v1.7.3 stock hash; it was left untouched (cable/SmartDongle EV routing still works). |
| Wireless CarPlay shows no CCS2/Mennekes or “Keine Routen für E-Fahrzeuge” | Check **Status**: `lsd.sh live feed: ACTIVE` **and** `wireless wlcpd: EV-PATCHED`, then reboot once so `wlcpd` restarts. With `STOCK`/`DIFF` wireless EV routing is inactive; use cable or SmartDongle. |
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
- [#5 EV-Routing über natives Wireless-CarPlay (v1.7.3, wlcpd) unterstützen](https://github.com/amnesia106/SOC-Carplay-eGolf/issues/5)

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
- [chrzanowy/mhi2-wireless-carplay](https://github.com/chrzanowy/mhi2-wireless-carplay) — GPL-3.0 open wireless CarPlay receiver (`wlcpd`/`airplayd`) that the EV wireless patch extends
- [octacon84/carplay-vc-dongle](https://github.com/octacon84/carplay-vc-dongle) — GPL-3.0 V851SE SmartDongle AID second-screen shim (`native111.so`); `smartdongle/` chains after it and its launcher/upload helper are derived from it
- [luka-dev/qnx65-armv7-toolchain](https://github.com/luka-dev/qnx65-armv7-toolchain) — QNX 6.5 cross-toolchain
- [jilleb/mib2-toolbox](https://github.com/jilleb/mib2-toolbox) — Green Engineering Menu / Toolbox

## License

[GNU General Public License v3.0 or later](LICENSE) for this project's own code.

---

<a id="deutsch"></a>
# Deutsch

**Live-Ladezustand (SoC) der Traktionsbatterie und elektrische Reichweite für Apple Maps EV-Routing auf einem VW MIB2 High (Discover Pro).**

> [!WARNING]
> **Nutzung auf eigene Gefahr!** Änderungen an der Headunit können CarPlay oder das HMI lahmlegen. Dieses Projekt kommt **ohne jegliche Gewährleistung**; nur auf einer kompatiblen Unit installieren, Backups aufbewahren und den Fail-closed-Installer nutzen. Nicht mit Volkswagen, Harman, Apple, BlackBerry/QNX oder den CarPlay-Maps-Autoren verbunden oder von ihnen unterstützt.

Dieses Plugin bringt dem iPhone bei, was der e-Golf ohnehin schon weiß: wie voll die Traktionsbatterie ist und wie weit er kommt. Apple Maps zeigt den echten SoC unter **Fahrzeuge** und nutzt ihn für das EV-Routing – Ankunftsladestand, Reichweite und Ladestopps – auf dem CarPlay-Bildschirm.

<table>
<tr>
<td align="center" width="33%"><img src="docs/images/iphone-vehicle.jpg" alt="Apple Maps Fahrzeuge-Seite mit e-Golf und 60 %"><br><sub>Apple Maps → Fahrzeuge: Live-SoC des e-Golf, CCS2 + Mennekes</sub></td>
<td align="center" width="33%"><img src="docs/images/iphone-route.jpg" alt="Apple Maps EV-Route mit Ladestopps"><br><sub>EV-Routing: Live-Start-SoC, Ankunfts-SoC, Ladestopps</sub></td>
<td align="center" width="33%"><img src="docs/images/carplay-arrival.jpg" alt="CarPlay Apple Maps Routenleiste mit Ankunfts-SoC"><br><sub>CarPlay: Akkustand bei Ankunft in der Routenleiste</sub></td>
</tr>
</table>

*Screenshots aus einem Testfahrzeug, zugeschnitten und ohne Metadaten.*

## Was funktioniert

- **Live-SoC** aus dem HMI des Fahrzeugs (`DSICarHybrid` / `DSICarEco`) → Apple Maps **Fahrzeuge**-Seite und EV-Routing (keine statischen Werte, Aktualisierung während der Fahrt).
- **Apple Maps EV-Routing** auf CarPlay: geschätzter Akkustand bei Ankunft und automatische Ladestopps, basierend auf Live-SoC/Reichweite und editierbaren Lade-/Verbrauchsmodellen.
- **AID-Karte bleibt unangetastet**: CarPlay Maps spiegelt weiterhin den Apple-Maps-Cluster-Stream auf das Active Info Display.
- **Natives Wireless-CarPlay (CarPlay Maps v1.7.3)** wird ebenfalls unterstützt: Der Installer tauscht ein EV-fähiges `wlcpd` (aus der GPL-3.0-OpenWL-Quelle gebaut) mit demselben Live-Feed, Backup und Rollback ein. Kabel, SmartDongle und natives Wireless speisen Apple Maps.
- **Fail-closed-Installer** mit SHA-256-Prüfungen, Backups, Rollback und Uninstaller.
- Alles läuft über einen Eintrag im **Green Engineering Menu (GEM)** auf der Unit.

> Der grüne Akku-Badge in der AID-Clusteransicht ist **noch nicht gelöst** – Apple Maps zeichnet den SoC derzeit auf dem iPhone und dem CarPlay-Hauptbildschirm, aber nicht im Cluster-Videostream. Siehe [Offene Issues](#offene-issues).

## So funktioniert es

```mermaid
flowchart LR
    A[DSICarHybrid<br/>updateHybridCharge → SoC %] --> C[EvSocFeed.jar<br/>HMI-Java-1.2-Shim]
    B[DSICarEco<br/>aktuelle Reichweite, Restenergie] --> C
    C -->|schreibt alle 2 s| D[/dev/shmem/evsoc.live/]
    D -->|liest alle 200 ms| E[libev_mu1367.so<br/>LD_PRELOAD in mm-ipod]
    E -->|Ident: VehicleInformation + VehicleStatus<br/>0xA101 alle 10 s| F[Apple Maps EV-Routing]
    F --> G[iPhone: Fahrzeuge + Ankunfts-SoC + Ladestopps]
    F --> H[CarPlay-Hauptbildschirm → CarPlay-Maps-Spiegel → AID]
```

1. **`EvSocFeed.jar`** (vorgebauter Java-1.2-/J9-Shim für MU1367 HMI `H29.319.75`) wird in `lsd.sh` an den Anfang des HMI-Boot-Classpaths gehängt. Er greift die Stock-HMI-Callbacks für SoC und Reichweite ab und schreibt einen Heartbeat-Snapshot nach `/dev/shmem/evsoc.live`.
2. **`libev_mu1367.so`** wird durch den `mm-ipod`-Launcher-Wrapper in `mm-ipod` vorgeladen. Nach Prüfung des CarPlay-Maps-Treibers (SHA-256 und Tabellenlayout):
   - ersetzt er die Stock-Builder für `VehicleInformationComponent` (0x14) und `VehicleStatusComponent` (0x15) durch EV-fähige Builder (elektrisch, e-Golf, CCS2 40 kW, Typ 2 7,2 kW; EV-Status-Flags 3, 6, 11, 15, 21, 30),
   - lauscht rein lesend auf dem iAP2-Empfangspfad nach `StartVehicleStatusUpdates` (`0xA100`) / `StopVehicleStatusUpdates` (`0xA102`),
   - sendet `VehicleStatusUpdate` (`0xA101`) sofort und danach alle 10 s, solange abonniert ist – mit `range`, `range_electric`, `min/current/max energy`, `displayed_battery_percentage ×1000`, Lade-/Verbrauchs-JSON-Verträgen und `max_range_electric`.
   - Live-Werte haben Vorrang; fehlt `/dev/shmem/evsoc.live`, ist sie ungültig oder bleibt der Heartbeat aus, fällt der Hook auf die statischen Werte in `ev.conf` zurück.
3. **`iap2.cfg`** ist eine Kopie der CarPlay-Maps-Konfiguration, bei der nur die `[ident]`-Zeilen ergänzt sind:
   `sendmsgs=…,0xA101`, `recvmsgs=…,0xA100,0xA102`. Die Originaldatei `/mnt/system/etc/mm/iap2.cfg` wird nie verändert.
4. **`mm-ipod`-Launcher** (`mm-ipod` in der Payload) ersetzt `/mnt/app/armle/usr/sbin/mm-ipod`. Er prüft das gesicherte Stock-`mm-ipod` (`de99a7f4…`, 40 297 Bytes), setzt `LD_PRELOAD` und leitet das `config=…`-Token im `-d`-Argument auf `/mnt/app/evsoc/iap2.cfg` um. Mit `/mnt/app/evsoc/disable` startet er das Stock-Binary unverändert.

## Kompatibilität

Derzeit unterstützt (fail-closed – alles andere wird vor dem ersten Schreibzugriff abgelehnt):

| Komponente | Voraussetzung |
|---|---|
| Headunit | MIB2 High (Discover Pro), VW **MU1367 K4525**, AID **791** 12,3" |
| HMI | `/ifs/lsd.jxe` 55 840 541 Bytes, SHA-256 `09167f1d0ae5340e992821bf92a56bcc5d45965b1dc24af3e4cc9d096a07507a` (HMI `H29.319.75`) |
| CarPlay Maps | **v1.7.0-e** (im Auto getestet) und **v1.7.3** (gleiche Treiber-/Config-Hashes; Schritte zum [Abkoppeln/Wiederanbinden](#carplay-maps-aktualisieren) beachten), Treiber `ipod-drvr-iap2.so` SHA-256 `0ca39135a9f2326d9781ae7b010b96ad0355a97562d133d6dec8a1633921ee85` |
| CarPlay-Maps-Konfiguration | `/mnt/system/etc/mm/iap2.cfg` SHA-256 `0d41293494fbac1ec4aa73dce0082e5ffcb656f4164aef8f0afbda48f25f8713` |
| CarPlay-Maps-v1.7.3-Wireless-`wlcpd` | Stock `/mnt/app/wlcp/bt/wlcpd` SHA-256 `62153a275a9fa1f818883f11470b6f33f6d896804e5a5b630e2a60d6940d3dbb`, 187 108 Bytes; wird bei exaktem Stock-Hash durch den EV-Build `ee0945894b6e3bf0bd1d25ba4739114ada5a9fb96e84553e97f4e401368a1b03` ersetzt (andere Versionen bleiben unberührt) |
| Stock-`mm-ipod` | SHA-256 `de99a7f4dd941589c6d5173b7601856275c4ea615229058ec84b8e3efa748d27`, 40 297 Bytes |
| Toolbox | MIB2 Toolbox / Green Engineering Menu installiert |
| Telefon | iPhone mit CarPlay (EV-Routing eingerichtet) |
| Verbindung | USB-Kabel, CarPlay-SmartDongle (mit [`smartdongle/`](smartdongle/)-EV-Identify-Overlay bei AID-Shim) **oder** natives Wireless-CarPlay ab CarPlay Maps v1.7.3 (EV-fähiges `wlcpd`, siehe [`wireless/`](wireless/)) |

Andere Firmware-Stände (z. B. P4521) oder CarPlay-Maps-Versionen mit anderem Treiber/anderer Config benötigen neue Offsets/Hashes – siehe [Offene Issues](#offene-issues).

> **Hinweis zu CarPlay Maps v1.7.3:** Das native Wireless-CarPlay nutzt einen eigenen iAP2-Stack in `wlcpd` außerhalb des `mm-ipod`-Hooks. Der EV-Installer ersetzt deshalb auch das exakte v1.7.3-Stock-`wlcpd` durch einen EV-fähigen Build (gleicher `ev.conf`-/`/dev/shmem/evsoc.live`-Feed, mit Backup und Wiederherstellung beim Abkoppeln/Deinstallieren). Bei einer anderen `wlcpd`-Version bleibt diese unberührt und EV-Routing läuft nur per Kabel/SmartDongle. Siehe [`wireless/`](wireless/) und [#5](https://github.com/amnesia106/SOC-Carplay-eGolf/issues/5).

> **SmartDongle-EV-Identify-Overlay:** Läuft ein SmartDongle/V851SE mit dem AID-Second-Screen-Shim (`native111.so` aus `octacon84/carplay-vc-dongle`), liefert der MIB2-EV-Hook zwar live `0xA101`-SoC/Reichweite, aber der Dongle baut das phone-seitige iAP2-Identify neu auf und lässt die EV-Stecker-/Status-Metadaten weg. [`smartdongle/`](smartdongle/) enthält ein optionales GPL-3.0-or-later-Preload-Overlay (`evident.so`), das nur das phone-seitige `0x1D01` des Dongles umschreibt (e-Golf, electric, CCS2 40 kW / Typ 2 7,2 kW, Nachrichten-IDs `0xA100`–`0xA102`); der Live-Feed bleibt unberührt. Eigenes `install.sh`/`remove`, kein Firmware-Flash; im Auto mit Live-SoC/Reichweite und CCS2/Mennekes in Apple Maps getestet. Siehe auch [#5](https://github.com/amnesia106/SOC-Carplay-eGolf/issues/5).

## Installation

1. **SD-Baum** aus diesem Repository auf die Wurzel einer FAT32-SD-Karte kopieren und in die vorhandene MIB2-Toolbox-Karte integrieren:
   - `installer/sd/Custom/evsoc/…`
   - `installer/sd/Toolbox/GEM/evsoc.esd`
   - `installer/sd/Toolbox/scripts/evsoc_*.sh`
   
   Vorhandene Dateien unter `Custom/` und `Toolbox/` werden nicht überschrieben.
2. **Im Auto:** SD einstecken, **Green Engineering Menu** öffnen und einmal **Update toolbox** ausführen. Damit werden die kleinen GEM-Helferskripte unter `/mnt/app/eso/hmi/engdefs/` installiert und der Menüpunkt **MQB Coding → Customization → EV-Status** erscheint.
3. **EV-Status** öffnen und **EV-Status installieren / aktualisieren** wählen. Der Installer prüft alle Hashes (Firmware, Treiber, Config, Stock-`mm-ipod`, Payload), sichert Stock-`mm-ipod`, `lsd.sh` und (wenn das exakte v1.7.3-Stock-`wlcpd` vorhanden ist) das CarPlay-Maps-Wireless-`wlcpd`, installiert die Dateien, hängt `EvSocFeed.jar` an den Boot-Classpath und aktiviert das EV-`wlcpd`.
   Erfolg endet mit `EVSOC_INSTALL_OK` (bzw. einer Warnung, wenn eine unbekannte `wlcpd`-Version unberührt blieb). Logs landen auf der SD unter `Log/evsoc/`.
4. **Unit neu starten** (Toolbox → Reboot unit oder Powertaste gedrückt halten).
5. **iPhone:** mit CarPlay verbinden – per USB-Kabel direkt oder über einen CarPlay-SmartDongle (beides getestet). Falls EV-Routing noch nicht eingerichtet war, Apple Maps auf dem iPhone bei bestehender Verbindung öffnen:
   - Karten → Profil → **Fahrzeuge**: Der e-Golf sollte mit Live-SoC und Steckertyp CCS2/Mennekes erscheinen.
   - Fehlt die Fahrzeugliste: iPhone → Einstellungen → Allgemein → CarPlay → Auto ignorieren, neu verbinden und den EV-Routing-Hinweis bestätigen; danach eine Route in Apple Maps planen.
6. Der EV-Status-Eintrag **Status** zeigt Hashes, den Live-Snapshot und das Hook-Log.

### CarPlay Maps aktualisieren

CarPlay-Maps-Updates (z. B. **v1.7.0-e → v1.7.3**) entfernen zuerst ihre alte Wireless-Schicht und prüfen dabei `lsd.sh` und `/mnt/app/wlcp/bt/wlcpd` gegen die gespeicherten Hashes dieser Schicht. Unser `EvSocFeed.jar`-Boot-Eintrag und das EV-`wlcpd` lassen diese Prüfung scheitern (`INSTALLED_FILES_CHANGED_USE_RECOVER` / `UNKNOWN_CHANGED_TARGET_PRESERVED`). Deshalb vorher beide abkoppeln und danach wieder anbinden:

1. **Update toolbox** von der neuen CarPlay-Maps-SD (GEM → Update toolbox), damit die EV-Status-Helferskripte aktualisiert werden.
2. **EV-Boot-Eintrag abkoppeln:** GEM → **MQB Coding → Customization → EV-Status → Vor CarPlay-Maps-Update: EV-Status abkoppeln**, oder auf der Unit:
   `/bin/ksh /fs/sda0/Custom/evsoc/installer/detach.sh`
   
   Entfernt nur unseren Token aus `lsd.sh`, stellt das Stock-`wlcpd` wieder her, falls das EV-`wlcpd` aktiv war, prüft beides gegen die `installed.index`-Hashes der installierten CarPlay-Maps-Wireless-Schicht und meldet `EVSOC_DETACH_OK`. EV-Dateien, `mm-ipod`-Launcher und Backups bleiben erhalten; der Live-Feed pausiert und der Hook nutzt bis zum Wiederanbinden die statischen Werte aus `ev.conf`.
3. **CarPlay-Maps-Update ausführen** – genau nach dessen `START_HERE.md` (Telefone aus, INSTALL und Neustarts wiederholen, bis es `V173_COMPLETE` bzw. die entsprechende Abschlusszeile der neuen Version meldet).
4. **Wieder anbinden und prüfen:** GEM → **EV-Status → EV-Status installieren / aktualisieren** (`EVSOC_INSTALL_OK`, aktualisiert `/mnt/app/evsoc/backup/lsd.sh.orig` auf die neue CarPlay-Maps-`lsd.sh` und installiert das EV-`wlcpd` erneut), neu starten, dann **Status** prüfen: dort müssen `lsd.sh live feed: ACTIVE` und `wireless wlcpd: EV-PATCHED` stehen.

Treiber `ipod-drvr-iap2.so` und `/mnt/system/etc/mm/iap2.cfg` sind zwischen v1.7.0-e und v1.7.3 byte-identisch, daher laufen die Hash-Prüfungen des EV-Installers unverändert durch. Das Abkoppeln bricht ohne Änderung an `lsd.sh` ab, falls das Ergebnis nicht zum CarPlay-Maps-Receipt passt.

### Deinstallation

GEM → **EV-Status → EV-Status entfernen**: stellt das verifizierte Stock-`mm-ipod` wieder her (aus `/mnt/app/evsoc/backup/mm-ipod.stock` oder dem SD-Backup `Log/evsoc/mm-ipod.stock.backup`), entfernt den `EvSocFeed.jar`-Eintrag aus `lsd.sh` und löscht `/mnt/app/evsoc`. Danach neu starten.

Sofort-Schalter ohne Deinstallation: `/mnt/app/evsoc/disable` anlegen und `mm-ipod` neu starten bzw. rebooten; der Launcher führt dann das Stock-Binary ohne Hook aus.

## Was auf der Unit geändert wird

| Pfad | Änderung | Backup / Rückgängig |
|---|---|---|
| `/mnt/app/evsoc/` | neu: Hook, Launcher-Kopie, `EvSocFeed.jar`, `iap2.cfg`, `ev.conf`, `evsoc_verify`, `SHA256SUMS` | wird bei Deinstallation gelöscht |
| `/mnt/app/evsoc/backup/mm-ipod.stock` | Kopie des Stock-`mm-ipod` | wird bei Deinstallation wiederhergestellt; zusätzliche Kopie auf der SD unter `Log/evsoc/mm-ipod.stock.backup` |
| `/mnt/app/evsoc/backup/lsd.sh.orig` | Kopie von `lsd.sh` vor der Boot-Classpath-Änderung; wird beim Wiederanbinden nach einem CarPlay-Maps-Update aktualisiert | Installer-Rollback nutzt einen eigenen Pre-Install-Snapshot |
| `/mnt/app/evsoc/backup/wlcpd.stock` | Kopie des Stock-`wlcpd` von CarPlay Maps v1.7.3 (nur bei exaktem Stock-Hash) | wird beim Abkoppeln/Deinstallieren wiederhergestellt; zusätzliche Kopie auf SD unter `Log/evsoc/wlcpd.stock.backup` |
| `/mnt/app/armle/usr/sbin/mm-ipod` | durch Launcher-Wrapper ersetzt | Stock wird bei Deinstallation wiederhergestellt |
| `/mnt/app/wlcp/bt/wlcpd` | durch EV-fähiges `wlcpd` ersetzt, wenn exaktes v1.7.3-Stock-Binary vorhanden (Wireless-EV-Status) | Stock wird beim Abkoppeln/Deinstallieren wiederhergestellt; andere Versionen bleiben unberührt |
| `/mnt/app/eso/hmi/lsd/lsd.sh` | ein `-Xbootclasspath/p:/mnt/app/evsoc/EvSocFeed.jar:`-Eintrag in der vorhandenen `BOOTCLASSPATH`-Prepend-Zeile | Eintrag wird bei Deinstallation entfernt |
| `/mnt/app/eso/hmi/engdefs/evsoc.esd`, `scripts/mqb/evsoc_*.sh` | GEM-Menü-Helfer (nach Update toolbox) | unkritisch, können manuell gelöscht werden |
| `ipod-drvr-iap2.so`, `/mnt/system/etc/mm/iap2.cfg`, `core.so`, `dio_manager`, CarPlay-JARs, HMI-JARs, andere `wlcpd`-Versionen, Codierung, Cluster | **nicht verändert** | — |

Der Installer bricht ab, bevor er etwas anfasst, wenn eine Hash-, Layout- oder Syntaxprüfung fehlschlägt. Geschrieben wird über temporäre Dateien, die erst nach der Verifikation umbenannt werden.

## Konfiguration

`/mnt/app/evsoc/ev.conf` enthält Fallback-Werte und das Fahrzeugprofil:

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

Solange der Live-Feed läuft, kommen SoC und Reichweite aus dem Auto (Lade-/Steckerzustand ist vorbereitet, siehe [Offene Issues](#offene-issues)). `max_wh`, Stecker, Name sowie Lade-/Verbrauchsverträge sind weiterhin Profilwerte.

## Build und Tests

Der C-Code ist portables C99 und wird auf dem Host getestet:

```sh
make test        # Kern-Tests, Launcher-Rewrite-Test, Installer-/Uninstaller-Mock-Root-Tests, SmartDongle-Identify-Rewrite-Tests
make host-audit  # QNX-Hook-/Launcher-Quellen mit Host-Warnungen kompilieren
```

QNX-6.5-ARMv7-Cross-Build (benötigt Docker und das Image
[`qnx65-armv7-toolchain:8.5`](https://github.com/luka-dev/qnx65-armv7-toolchain)):

```sh
./build-qnx.sh   # baut libev_mu1367.so, mm-ipod, evsoc_verify zweimal und vergleicht die Hashes
```

Das EV-fähige Wireless-`wlcpd` wird mit dem Patch in [`wireless/`](wireless/) aus der GPL-3.0-OpenWL-Quelle gebaut; das vorgebaute Binary liegt in der Payload. `make test` deckt auch die Wireless-EV-Helfer sowie Installer-, Abkoppel- und Uninstall-Pfade inklusive `wlcpd`-Backup/Wiederherstellung ab.

`EvSocFeed.jar` ist ein vorgebauter Shim für MU1367 HMI `H29.319.75`; der Quellcode der eigenen Hilfsklasse liegt unter `livefeed/src/evsoc/feed/EvSocFeed.java`. Er wird nicht aus diesem Repository neu gebaut, weil die Stock-HMI-Klasse, die er erweitert, proprietär ist.

Repository-Struktur:

```
├── src/                 C-Kern, Live-Parser, LD_PRELOAD-Hook, Launcher, Verifier, SHA-256
├── tests/               Host-Tests
├── livefeed/            EvSocFeed-Hilfsquelle + Hinweise zum vorgebauten JAR
├── installer/           Install-/Uninstall-/Detach-/Status-/Dump-Skripte, GEM-Wrapper, Payload, Host-Tests
│   ├── payload/         vorgebaute QNX-Binaries (inkl. EV-wlcpd), EvSocFeed.jar, iap2.cfg, ev.conf, SHA256SUMS
│   └── sd/              fertiger SD-Baum zum Kopieren
├── wireless/            GPL-3.0-Patch + Build-Hinweise für das EV-fähige wlcpd
├── smartdongle/         optionales SmartDongle-EV-Identify-Preload-Overlay (GPL-3.0, nicht Teil des SD-Installers)
├── config/              Beispiel-Fallback-Konfiguration
├── tools/               Treiber-Layout-Prüfer
└── docs/images/         Screenshots
```

## Fehlerbehebung

| Symptom | Prüfung |
|---|---|
| Installer bricht ab mit `…_HASH_MISMATCH` / `…REQUIRED` | Unit oder CarPlay-Maps-Version weicht von der [Kompatibilitätstabelle](#kompatibilität) ab. Es wurde nichts verändert. |
| Installer bricht ab mit `LSD_SH_LAYOUT_UNSUPPORTED` | `lsd.sh`-Layout weicht ab; nicht erzwingen. |
| CarPlay-Maps-Update scheitert mit `INSTALLED_FILES_CHANGED_USE_RECOVER` / `UNKNOWN_CHANGED_TARGET_PRESERVED` | EV-Boot-Eintrag war noch angehängt. Zuerst **EV-Status → Vor CarPlay-Maps-Update: EV-Status abkoppeln** ausführen (muss mit `EVSOC_DETACH_OK` enden), dann INSTALL/Neustart nach CarPlay-Maps-Anleitung wiederholen. |
| Status zeigt `lsd.sh live feed: DETACHED` oder Apple Maps zeigt die Fallback-Werte 77 % / 168 km | Für ein CarPlay-Maps-Update abgekoppelt. **EV-Status → EV-Status installieren / aktualisieren** ausführen, neu starten, **Status** muss `ACTIVE` zeigen. |
| Status zeigt `wireless wlcpd: STOCK` oder `DIFF` | Wireless-EV-Daemon nicht aktiv. `STOCK` nach einem Update: **EV-Status installieren / aktualisieren** und neu starten. `DIFF` oder Installer-Warnung „wireless EV support skipped“: Das installierte CarPlay-Maps-`wlcpd` hat nicht den unterstützten v1.7.3-Stock-Hash und blieb unberührt (EV-Routing per Kabel/SmartDongle funktioniert weiter). |
| Wireless-CarPlay zeigt kein CCS2/Mennekes bzw. „Keine Routen für E-Fahrzeuge“ | **Status** prüfen: `lsd.sh live feed: ACTIVE` **und** `wireless wlcpd: EV-PATCHED`; danach einmal neu starten, damit `wlcpd` neu startet. Bei `STOCK`/`DIFF` ist Wireless-EV-Routing inaktiv; Kabel oder SmartDongle nutzen. |
| Apple Maps zeigt weiter 77 % / 168 km | Live-Feed nicht aktiv. GEM → EV-Status → **Status** ausführen und `Log/evsoc/latest-status.log` prüfen: `evsoc.live` muss existieren (`soc=…`, `range_km=…`, `end=1`) und `evsoc.log` muss `live_values_applied` enthalten. |
| `evsoc.live` fehlt | HMI hat `EvSocFeed.jar` nicht geladen (`lsd.sh`-Eintrag prüfen und neu starten) oder Schreiben nach `/dev/shmem` schlug fehl. |
| Fahrzeugliste fehlt in Apple Maps | CarPlay auf dem iPhone ignorieren und neu verbinden, dann Apple Maps bei bestehender Verbindung öffnen. |
| Keine Ladestopps / seltsame Ankunfts-% | Lade- und Verbrauchskurven sind noch Beispielkurven; siehe offene Issues. |

## Offene Issues

Auf GitHub verfolgt:

- [#1 AID: grüner Akku-Badge erscheint nicht im Apple-Maps-Cluster-Stream](https://github.com/amnesia106/SOC-Carplay-eGolf/issues/1)
- [#2 Verbrauchs- und Ladekurven kalibrieren; Vollreichweite aus Live-Reichweite/SoC ableiten](https://github.com/amnesia106/SOC-Carplay-eGolf/issues/2)
- [#3 ResidualEnergy, Lade- und Steckerzustand anbinden (0xA101 Feld 25/28)](https://github.com/amnesia106/SOC-Carplay-eGolf/issues/3)
- [#4 Unterstützung weiterer Firmware- und CarPlay-Maps-Versionen](https://github.com/amnesia106/SOC-Carplay-eGolf/issues/4)
- [#5 EV-Routing über natives Wireless-CarPlay (v1.7.3, wlcpd) unterstützen](https://github.com/amnesia106/SOC-Carplay-eGolf/issues/5)

## Datenschutz und Haftungsausschluss

- Dieses Repository enthält **keine Firmware-Abbilder, keine Fahrzeug-Dumps, keine VIN, keine Logs, keine Pairing-Daten und keine personenbezogenen Daten**. Die Screenshots sind zugeschnitten und ohne Metadaten.
- Es installiert nur auf einer Unit, die bereits die nötige Stock-Firmware und CarPlay-Maps-Schicht betreibt; es werden keine kostenpflichtigen Funktionen, Lizenzen oder Apple-Authentifizierung umgangen.
- Änderungen an einer Headunit können CarPlay oder das HMI lahmlegen. Nutzung auf eigenes Risiko, Backup auf der Unit aufbewahren und nur installieren, wenn die Installer-Prüfungen durchlaufen.
- Nicht mit Volkswagen, Harman, Apple, BlackBerry/QNX oder den CarPlay-Maps-Autoren verbunden oder von ihnen unterstützt.

## Danksagung

- [andy83-projects/mh2p-cluster](https://github.com/andy83-projects/mh2p-cluster) – iAP2-EV-Status-Referenz (`evroute`, `EvDataFeed`)
- [samrum/egmp-carplay-ev-routing](https://github.com/samrum/egmp-carplay-ev-routing) – iAP2-EV-Felder/Vertrags-Referenz
- [brisoleg/e-golf-mib2](https://github.com/brisoleg/e-golf-mib2) – MU1367-AID-/Launcher-/Stock-Hash-Referenz
- [tomasz-twardzicki/MHI2-Carplay-Maps](https://github.com/tomasz-twardzicki/MHI2-Carplay-Maps) / omonob – CarPlay-Maps-VC-Integration für MU1367/AID 791
- [chrzanowy/mhi2-wireless-carplay](https://github.com/chrzanowy/mhi2-wireless-carplay) – GPL-3.0-Open-Wireless-CarPlay-Empfänger (`wlcpd`/`airplayd`), den der EV-Wireless-Patch erweitert
- [octacon84/carplay-vc-dongle](https://github.com/octacon84/carplay-vc-dongle) – GPL-3.0-V851SE-SmartDongle-AID-Second-Screen-Shim (`native111.so`); `smartdongle/` hängt sich dahinter und leitet Launcher/Upload-Helfer davon ab
- [luka-dev/qnx65-armv7-toolchain](https://github.com/luka-dev/qnx65-armv7-toolchain) – QNX-6.5-Cross-Toolchain
- [jilleb/mib2-toolbox](https://github.com/jilleb/mib2-toolbox) – Green Engineering Menu / Toolbox

## Lizenz

[GNU General Public License v3.0 oder später](LICENSE) für den eigenen Code dieses Projekts.
