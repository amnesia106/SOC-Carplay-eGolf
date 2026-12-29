# Wireless EV status for `wlcpd` (CarPlay Maps v1.7.3)

CarPlay Maps v1.7.3 native wireless CarPlay runs its own iAP2 stack in
`wlcpd`, outside `mm-ipod`/`ipod-drvr-iap2.so` where the cable-path EV hook
lives. This directory contains the GPL-3.0-or-later source patch that adds
the e-Golf EV status to `wlcpd`:

- `VehicleInformationComponent` (0x14) and `VehicleStatusComponent` (0x15)
  in the identification of the wireless iAP2 session link (CCS2 + Type 2,
  e-Golf, EV status flags 3/6/11/15/21/30),
- `0xA101` in the sent-message list and `0xA100`/`0xA102` in the received list,
- handling of `StartVehicleStatusUpdates` (0xA100) / `StopVehicleStatusUpdates`
  (0xA102) and periodic `VehicleStatusUpdate` (0xA101) every `interval_s`
  seconds,
- the same `/mnt/app/evsoc/ev.conf` and `/dev/shmem/evsoc.live` feed as the
  cable hook, including the derived `max_range_electric` and fallback values,
- `/mnt/app/evsoc/disable` also disables the wireless EV status.

If the phone rejects an identification carrying the EV components, `wlcpd`
sends it again without them so wireless CarPlay keeps working.

The prebuilt binary is `installer/payload/wlcpd` (SHA-256
`ee0945894b6e3bf0bd1d25ba4739114ada5a9fb96e84553e97f4e401368a1b03`, 206 016
bytes). The installer only replaces the exact CarPlay Maps v1.7.3 stock
`wlcpd` (`62153a275a9fa1f818883f11470b6f33f6d896804e5a5b630e2a60d6940d3dbb`,
187 108 bytes), backs it up in `/mnt/app/evsoc/backup/wlcpd.stock` and on the
SD under `Log/evsoc/wlcpd.stock.backup`, and restores it on detach/uninstall.
Other `wlcpd` versions are left untouched (cable/SmartDongle only).

## Base source

The base is the `wlcpd/` directory of CarPlay Maps v1.7.3 (GPL-3.0-or-later,
open wireless CarPlay receiver by chrzanowy, based on
`chrzanowy/mhi2-wireless-carplay` commit
`96de83c79ff017144b0a636f91414d81474140b4` with the MU1367 port patch
`Custom/carplay_mu1367_openwl/source/mu1367-port.patch` from the v1.7.3
package, plus the v1.7.3 changes from the same patch).

## Build

1. Copy the v1.7.3 `wlcpd/` base directory to a writable location, e.g.
   `work/wlcpd/`.
2. Apply this patch from the directory that contains `wlcpd/`:

   ```sh
   patch -p1 < wireless/wlcpd-ev.patch
   ```

3. Build with the QNX 6.5 ARMv7 toolchain image
   `qnx65-armv7-toolchain:8.5`:

   ```sh
   cd wlcpd
   docker run --rm --platform=linux/amd64 -v "$PWD":/w:ro -v "$PWD/out":/out -w /w \
     qnx65-armv7-toolchain:8.5 bash -c '
       export PATH=/opt/qnx650/host/linux/x86/usr/bin:$PATH \
              QNX_HOST=/opt/qnx650/host/linux/x86 QNX_TARGET=/opt/qnx650/target/qnx6
       P=arm-unknown-nto-qnx6.5.0eabi
       $P-gcc -O2 -std=gnu99 -Wall -Wextra -Werror -Wno-unused-parameter -I. \
         wlcpd_main.c wlcpd_core.c wlcp_app.c wlcp_rg.c wlcp_np.c wcp_media.c wlcp_loc.c \
         wlcp_phase.c wlcp_wifi_rt.c wlcp_conf.c wlcp_log.c wlcp_btphone.c mfi_signer.c \
         mfi_i2c_qnx.c iap2_link.c iap2_msg.c iap2_auth.c iap2_ident.c iap2_carplay.c \
         evsoc_core.c evsoc_live.c evsoc_engine.c evsoc_wl.c -lsocket -o /out/wlcpd
       $P-strip --strip-debug /out/wlcpd
     '
   ```

Host tests (macOS/Linux `cc`):

```sh
make test_evsoc && ./test_evsoc   # EV builder/wl tests
make test                          # full wlcpd host test suite
```

The patch is licensed GPL-3.0-or-later like the base project (see the
upstream `LICENSE`/`NOTICE` in the CarPlay Maps v1.7.3 wireless source).
