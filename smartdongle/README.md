# SmartDongle EV Identify overlay (`evident.so`)

Optional GPL-3.0-or-later overlay for the SmartDongle/V851SE path. It complements
the MIB2 EV hook in the repository root: with a SmartDongle the live `0xA101`
SoC/range feed already reaches the iPhone, but the dongle terminates and
rebuilds the phone-facing iAP2 session and its default Identify omits the EV
connector/status metadata. This overlay adds exactly that metadata to the
phone-facing Identify and leaves the live feed untouched.

## Requirements / compatibility

- SmartDongle V851SE, system version `202508121739CA` (`qiming`, protocol
  `20250410143955`).
- `libSdCarplay.so` MD5 `28a49180b19fcc71eddd01b895314a5b` (pinned; other
  builds fail closed / are rejected by the launcher and installer).
- The AID second-screen shim from
  [octacon84/carplay-vc-dongle](https://github.com/octacon84/carplay-vc-dongle)
  already installed: `/etc/hook/native111.so` MD5
  `8f5583aa807046025f39c2e85df02429`, `/etc/hook/native_start.sh` original MD5
  `215ff3c2b18d630f91223cb41fe13766`, and the root `shell.cgi` channel.
- The MIB2 EV hook from the repository root is installed and active (it provides
  the live `/dev/shmem/evsoc.live` feed and `0xA101` updates).

No firmware is flashed and no vendor library or init script is modified.

## How it works

- `payload/evident.so` (6 748 B, MD5 `68ee30780b72c563ee9dbf551c3f3836`) is
  chained as a second `LD_PRELOAD` module after `native111.so` by the patched
  launcher.
- Its constructor locates `libSdCarplay.so`, validates the GOT slot
  `0x6e2e4` against the real `iAP2LinkQueueSendData` symbol, then hooks only
  that slot. If validation fails it logs `GOT mismatch` and does nothing.
- Every outgoing phone-facing IdentificationInformation (`0x1D01`) is rewritten
  in a temporary buffer:
  - parameter 6 (`MessagesSentByAccessory`): add `0xA101`
  - parameter 7 (`MessagesReceivedFromDevice`): add `0xA100`, `0xA102`
  - parameter 20: `VehicleInformationComponent` for the e-Golf
    (`EngineType=2` electric, connectors `CCS2=1` 40 kW and `Type 2=4` 7.2 kW,
    component ID `0x0F20`, name/display name `e-Golf`)
  - parameter 21: `VehicleStatusComponent` (component ID `0x0F21`, range /
    warning / electric-range / `ElectricChargeInfo` / max-range flags)
- All other Identify parameters pass through byte-for-byte. Rewriting is
  idempotent and fails open to the original message on any parse/format error.
- Live SoC/range/energy from the MIB2 hook (`0xA101`) is **not** synthesised or
  changed; only the protocol-required static vehicle metadata is added.
- Tested in the car with the existing MIB2 EV hook: Apple Maps shows the e-Golf
  with live SoC/range and CCS2/Mennekes connectors; the AID second-screen stream
  continues to work.

## Install / status / remove

From this directory on a computer that can reach the dongle at
`192.168.1.101` (override with `DEV=<ip>`):

```sh
./install.sh install   # uploads payload/evident.so + patched launcher, backs up original
./install.sh status    # read-only files/hashes/logs
./install.sh remove    # restores original native_start.sh, removes evident.so
```

Replug/power-cycle the dongle after `install` or `remove`; a running `sdDongle`
session is not killed automatically. The installer checks the firmware/library
hashes, the existing `native111.so`, the original launcher, and the combined
`LD_PRELOAD` probe before reporting success.

On the dongle the overlay adds/uses:

- `/etc/hook/evident.so` (payload build, MD5 `68ee30780b72c563ee9dbf551c3f3836`)
- `/etc/hook/native_start.sh` (MD5 `b43139690eef15536193eab44de55c61`)
- `/etc/hook/native_start.sh.pre-evident` (untouched original, MD5 `215ff3c2…`)
- `/mnt/UDISK/hook/evident.log` (diagnostics; rotates to `.1` at 128 KiB)

If the combined preload fails the loader probe, the launcher falls back to
`native111.so` only (AID second-screen stays available). Kill switches:

- `/etc/hook/native111.off` — whole preload chain off, stock `sdDongle`
- `/mnt/UDISK/hook/evident.off` or `EVIDENT=0` — EV Identify rewrite off only

Logs are persistent across reboots and can be read over Wi-Fi with the existing
root CGI:

```sh
curl -s -G --data-urlencode 'cmd=tail -c 4000 /mnt/UDISK/hook/evident.log' \
  http://192.168.1.101/cgi-bin/shell.cgi
```

Expected after a phone/CarPlay connection: `GOT hook installed …` from the
constructor and one `identify rewritten #… in=… out=…` line per Identify.

## Build and test

The tested ARM build is shipped in `payload/evident.so`; `payload/evident.so`
is the exact build listed above. To rebuild (for review only; update
`MD5_EVIDENT` in `install.sh` after a new device test):

```sh
PYTHON=/path/to/python-with-ziglang ./build.sh
```

`build.sh` compiles `src/` with `python -m ziglang cc` for
`arm-linux-musleabihf`, runs the host tests in `tests/test_evident_core.c`
(rewrite, idempotence, missing lists, no duplicates, fail-closed), and rejects
any `time64` import. Build artifacts go to `out/` (git-ignored).

## Safety / credits / license

- No change to `/usr/lib/*`, `/etc/init.d/*`, `native111.so`, MIB2, SD card or
  firmware; overlay files are removable with `./install.sh remove`.
- Requires exact firmware/launcher hashes; any mismatch aborts before changes.
- `assets/native_start.sh.orig` and `payload/native_start.sh.evident` are
  derived from `octacon84/carplay-vc-dongle` (GPL-3.0-or-later). See
  [`NOTICE.md`](NOTICE.md). This directory's own code is GPL-3.0-or-later under
  the repository root [`../LICENSE`](../LICENSE).
- Not affiliated with or endorsed by Volkswagen, Harman, Apple, octacon84 or the
  SmartDongle vendor. Use at your own risk.

---

# Deutsch

Optionales GPL-3.0-or-later-Overlay für den SmartDongle/V851SE-Weg. Es ergänzt
den MIB2-EV-Hook aus dem Hauptprojekt: Beim SmartDongle kommt der Live-Feed
(`0xA101` SoC/Reichweite) zwar am iPhone an, aber der Dongle beendet und baut die
iPhone-seitige iAP2-Sitzung neu auf; sein Standard-Identify enthält die
EV-Stecker- und Status-Metadaten nicht. Das Overlay ergänzt genau diese
Metadaten im phone-seitigen Identify und lässt den Live-Pfad unverändert.

## Voraussetzungen / Kompatibilität

- SmartDongle V851SE, Systemversion `202508121739CA` (`qiming`, Protokoll
  `20250410143955`).
- `libSdCarplay.so` MD5 `28a49180b19fcc71eddd01b895314a5b` (gepinnt; andere
  Builds werden vom Launcher/Installer abgelehnt).
- Der AID-Second-Screen-Shim aus
  [octacon84/carplay-vc-dongle](https://github.com/octacon84/carplay-vc-dongle)
  ist bereits installiert: `/etc/hook/native111.so` MD5
  `8f5583aa807046025f39c2e85df02429`, `/etc/hook/native_start.sh` Original-MD5
  `215ff3c2b18d630f91223cb41fe13766`, root-`shell.cgi`-Kanal vorhanden.
- Der MIB2-EV-Hook aus dem Hauptprojekt ist installiert und aktiv (liefert den
  Live-Feed `/dev/shmem/evsoc.live` und `0xA101`).

Es wird keine Firmware geflasht und keine Vendor-Bibliothek/Init-Skript
verändert.

## Funktionsweise

- `payload/evident.so` (6.748 B, MD5 `68ee30780b72c563ee9dbf551c3f3836`) wird
  vom gepatchten Launcher als zweites `LD_PRELOAD`-Modul hinter `native111.so`
  gehängt.
- Der Konstruktor findet `libSdCarplay.so`, prüft den GOT-Slot `0x6e2e4` gegen
  das echte Symbol `iAP2LinkQueueSendData` und hookt nur diesen Slot. Schlägt
  die Prüfung fehl, wird `GOT mismatch` geloggt und nichts verändert.
- Jedes ausgehende phone-seitige IdentificationInformation (`0x1D01`) wird in
  einem temporären Puffer umgeschrieben:
  - Parameter 6 (`MessagesSentByAccessory`): `0xA101` ergänzt
  - Parameter 7 (`MessagesReceivedFromDevice`): `0xA100`, `0xA102` ergänzt
  - Parameter 20: e-Golf-`VehicleInformationComponent` (`EngineType=2`
    electric, Stecker `CCS2=1` 40 kW und `Type 2=4` 7,2 kW, Komponenten-ID
    `0x0F20`, Name/Anzeigename `e-Golf`)
  - Parameter 21: `VehicleStatusComponent` (Komponenten-ID `0x0F21`, Range /
    Warning / Electric-Range / `ElectricChargeInfo` / Max-Range)
- Alle anderen Identify-Parameter bleiben bytegleich. Das Umschreiben ist
  idempotent und fällt bei Parse-/Formatfehlern auf die Originalnachricht
  zurück (fail-open).
- Der Live-SoC/Reichweite/Energie-Pfad (`0xA101`) vom MIB2-Hook wird **nicht**
  synthetisch erzeugt oder verändert; nur die statischen Fahrzeug-Metadaten
  werden ergänzt.
- Im Auto mit dem vorhandenen MIB2-EV-Hook getestet: Apple Maps zeigt den
  e-Golf mit Live-SoC/Reichweite und CCS2/Mennekes-Steckern; der
  AID-Second-Screen-Stream läuft weiter.

## Installation / Status / Entfernen

In diesem Ordner auf einem Rechner mit Zugriff auf den Dongle unter
`192.168.1.101` (mit `DEV=<ip>` überschreibbar):

```sh
./install.sh install   # lädt payload/evident.so + gepatchten Launcher hoch, sichert Original
./install.sh status    # read-only Dateien/Hashes/Logs
./install.sh remove    # stellt Original-native_start.sh wieder her, entfernt evident.so
```

Nach `install` oder `remove` den Dongle neu einstecken/stromversorgen; eine
laufende `sdDongle`-Sitzung wird nicht automatisch beendet. Der Installer prüft
Firmware-/Bibliotheks-Hashes, vorhandenes `native111.so`, Original-Launcher und
den kombinierten `LD_PRELOAD`-Test, bevor er Erfolg meldet.

Auf dem Dongle legt/verwendet das Overlay an:

- `/etc/hook/evident.so` (Payload-Build, MD5 `68ee30780b72c563ee9dbf551c3f3836`)
- `/etc/hook/native_start.sh` (MD5 `b43139690eef15536193eab44de55c61`)
- `/etc/hook/native_start.sh.pre-evident` (unverändertes Original, MD5 `215ff3c2…`)
- `/mnt/UDISK/hook/evident.log` (Diagnose; Rotation nach `.1` bei 128 KiB)

Scheitert der kombinierte Preload-Test, startet der Launcher nur mit
`native111.so` (AID-Second-Screen bleibt verfügbar). Kill-Switches:

- `/etc/hook/native111.off` — gesamte Preload-Kette aus, Stock-`sdDongle`
- `/mnt/UDISK/hook/evident.off` oder `EVIDENT=0` — nur EV-Identify-Rewrite aus

Logs bleiben über Reboots erhalten und können über den vorhandenen Root-CGI
gelesen werden:

```sh
curl -s -G --data-urlencode 'cmd=tail -c 4000 /mnt/UDISK/hook/evident.log' \
  http://192.168.1.101/cgi-bin/shell.cgi
```

Erwartet nach einer Phone-/CarPlay-Verbindung: `GOT hook installed …` vom
Konstruktor und eine Zeile `identify rewritten #… in=… out=…` pro Identify.

## Build und Tests

Der getestete ARM-Build liegt in `payload/evident.so`; `payload/evident.so` ist
exakt der oben genannte Build. Für einen Neubau (nur zur Prüfung; nach neuem
Gerätetest `MD5_EVIDENT` in `install.sh` aktualisieren):

```sh
PYTHON=/path/to/python-with-ziglang ./build.sh
```

`build.sh` kompiliert `src/` mit `python -m ziglang cc` für
`arm-linux-musleabihf`, führt die Host-Tests in `tests/test_evident_core.c` aus
(Rewrite, Idempotenz, fehlende Listen, keine Duplikate, fail-closed) und lehnt
jeden `time64`-Import ab. Build-Artefakte landen in `out/` (git-ignoriert).

## Sicherheit / Danksagung / Lizenz

- Keine Änderung an `/usr/lib/*`, `/etc/init.d/*`, `native111.so`, MIB2,
  SD-Karte oder Firmware; die Overlay-Dateien lassen sich mit
  `./install.sh remove` entfernen.
- Benötigt exakte Firmware-/Launcher-Hashes; jede Abweichung bricht vor
  Änderungen ab.
- `assets/native_start.sh.orig` und `payload/native_start.sh.evident` sind von
  `octacon84/carplay-vc-dongle` (GPL-3.0-or-later) abgeleitet; siehe
  [`NOTICE.md`](NOTICE.md). Der eigene Code dieses Ordners ist
  GPL-3.0-or-later gemäß [`../LICENSE`](../LICENSE).
- Nicht mit Volkswagen, Harman, Apple, octacon84 oder dem SmartDongle-Hersteller
  verbunden oder von ihnen unterstützt. Nutzung auf eigenes Risiko.
