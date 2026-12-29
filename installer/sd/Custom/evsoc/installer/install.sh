#!/bin/sh
# MU1367 EV-status installer (cable + CarPlay Maps v1.7.3 wireless path, fail-closed).
# Installs a preload hook + launcher wrapper over /mnt/app/armle/usr/sbin/mm-ipod
# and, when the exact CarPlay Maps v1.7.3 stock wlcpd is present, the EV-enabled
# wlcpd for native wireless CarPlay. Does NOT modify ipod-drvr-iap2.so or
# /mnt/system/etc/mm/iap2.cfg or CarPlay Maps files other than the backed-up wlcpd.
#
# Run on the unit (Green Menu/SSH) or from SD:
#   /bin/ksh /path/to/installer/install.sh
#
# Host mock test hooks (ignored unless EVSOC_TEST_ROOT is set):
#   EVSOC_TEST_ROOT, EVSOC_TEST_FW_SHA, EVSOC_TEST_DRIVER_SHA, EVSOC_TEST_CFG_SHA,
#   EVSOC_TEST_STOCK_SHA, EVSOC_TEST_STOCK_SIZE, EVSOC_VERIFY_BIN
set -u
# GEM / `on -f mmx` can start scripts with a minimal PATH (no /usr/bin); set the
# QNX standard paths explicitly so date, tr, wc, dirname, mount, ... are found.
PATH="/proc/boot:/bin:/usr/bin:/sbin:/usr/sbin:/mnt/app/armle/bin:/mnt/app/armle/usr/bin:/mnt/app/armle/sbin:/mnt/app/armle/usr/sbin:${PATH:-}"
export PATH

case "$0" in
    */*) SCRIPT_DIR=$(cd "${0%/*}" && pwd) ;;
    *)   SCRIPT_DIR=$(pwd) ;;
esac
PAYLOAD="${EVSOC_PAYLOAD:-$SCRIPT_DIR/payload}"
R="${EVSOC_TEST_ROOT:-}"
TEST=0
if [ -n "$R" ]; then TEST=1; fi

FW_SHA=09167f1d0ae5340e992821bf92a56bcc5d45965b1dc24af3e4cc9d096a07507a
DRIVER_SHA=0ca39135a9f2326d9781ae7b010b96ad0355a97562d133d6dec8a1633921ee85
CFG_SHA=0d41293494fbac1ec4aa73dce0082e5ffcb656f4164aef8f0afbda48f25f8713
STOCK_SHA=de99a7f4dd941589c6d5173b7601856275c4ea615229058ec84b8e3efa748d27
STOCK_SIZE=40297
WLCPD_STOCK_SHA=62153a275a9fa1f818883f11470b6f33f6d896804e5a5b630e2a60d6940d3dbb
WLCPD_STOCK_SIZE=187108
if [ "$TEST" = 1 ]; then
    FW_SHA="${EVSOC_TEST_FW_SHA:-$FW_SHA}"
    DRIVER_SHA="${EVSOC_TEST_DRIVER_SHA:-$DRIVER_SHA}"
    CFG_SHA="${EVSOC_TEST_CFG_SHA:-$CFG_SHA}"
    STOCK_SHA="${EVSOC_TEST_STOCK_SHA:-$STOCK_SHA}"
    STOCK_SIZE="${EVSOC_TEST_STOCK_SIZE:-$STOCK_SIZE}"
    WLCPD_STOCK_SHA="${EVSOC_TEST_WLCPD_STOCK_SHA:-$WLCPD_STOCK_SHA}"
    WLCPD_STOCK_SIZE="${EVSOC_TEST_WLCPD_STOCK_SIZE:-$WLCPD_STOCK_SIZE}"
fi

APP="$R/mnt/app"
SYS="$R/mnt/system/etc/mm"
IFS_JXE="$R/ifs/lsd.jxe"
MMIPOD="$APP/armle/usr/sbin/mm-ipod"
DRIVER="$APP/armle/lib/dll/ipod-drvr-iap2.so"
SYS_CFG="$SYS/iap2.cfg"
BASE="$APP/evsoc"
BACKUP="$BASE/backup/mm-ipod.stock"
LSD="$APP/eso/hmi/lsd/lsd.sh"
LSD_BACKUP="$BASE/backup/lsd.sh.orig"
WLCPD="$APP/wlcp/bt/wlcpd"
WLCPD_BACKUP="$BASE/backup/wlcpd.stock"
WLCPD_PRE="$BASE/backup/wlcpd.pre-install"
WLCPD_MARKER="$BASE/wlcpd.ev"
LIVE_JAR_TOKEN="/mnt/app/evsoc/EvSocFeed.jar:"
VERIFY="${EVSOC_VERIFY_BIN:-$PAYLOAD/evsoc_verify}"

BASE_EXISTED=0
[ -d "$BASE" ] && BASE_EXISTED=1
TOUCHED=0
TOUCHED_LSD=0
TOUCHED_WLCPD=0
WLCPD_MODE=skip
LSD_PRE="$BASE/backup/lsd.sh.pre-install"

# SD volume for an additional off-device backup of the stock mm-ipod.
SDVOL="${EVSOC_SD_VOL:-}"
if [ -z "$SDVOL" ]; then
    case "$SCRIPT_DIR" in
        */Custom/evsoc/installer) SDVOL="${SCRIPT_DIR%/Custom/evsoc/installer}" ;;
    esac
fi
SD_BACKUP=""
SD_WLCPD_BACKUP=""
[ -n "$SDVOL" ] && SD_BACKUP="$SDVOL/Log/evsoc/mm-ipod.stock.backup"
[ -n "$SDVOL" ] && SD_WLCPD_BACKUP="$SDVOL/Log/evsoc/wlcpd.stock.backup"

verify_file() {
    [ -f "$1" ] || return 1
    "$VERIFY" sha256 "$1" "$2" >/dev/null 2>&1
}

valid_wlcpd_stock() {
    verify_file "$1" "$WLCPD_STOCK_SHA" && [ "$(size_of "$1")" = "$WLCPD_STOCK_SIZE" ]
}

# Active wlcpd is our EV build: either the current payload or the build recorded in wlcpd.ev (upgrade).
active_wlcpd_is_ev() {
    verify_file "$WLCPD" "$WLCPD_PAYLOAD_SHA" && return 0
    [ -s "$WLCPD_MARKER" ] || return 1
    verify_file "$WLCPD" "$(cat "$WLCPD_MARKER" 2>/dev/null)"
}

# Size via `ls -ln` + shell positional parameters (same method as MIB2
# scripts; avoids wc/tr which are not present in the unit's minimal rootfs).
size_of() {
    [ -e "$1" ] || { echo ""; return; }
    set -- $(ls -ln "$1" 2>/dev/null)
    echo "$5"
}

payload_sum() {
    if [ ! -f "$PAYLOAD/SHA256SUMS" ]; then
        echo MISSING
        return
    fi
    while read sum name; do
        if [ "$name" = "$1" ]; then
            echo "$sum"
            return
        fi
    done < "$PAYLOAD/SHA256SUMS"
    echo MISSING
}

lsd_layout_ok() {
    [ -f "$1" ] || return 1
    awk '
        /^BOOTCLASSPATH="\$BOOTCLASSPATH -Xbootclasspath\/p:/ { bcp++; bcpnr=NR; if (index($0, "/mnt/app/evsoc/EvSocFeed.jar:") > 0) tok++ }
        /^\$J9 .*\$BOOTCLASSPATH .*-jxe/ { launch=NR }
        END { exit !(bcp == 1 && launch > 0 && bcpnr < launch && tok <= 1) }
    ' "$1"
}

rollback() {
    rm -f "$LSD.evsoc-new" "$LSD.evsoc-rollback" 2>/dev/null || true
    if [ "$TOUCHED_LSD" = 1 ] && [ -f "$LSD_PRE" ] && [ -f "$LSD" ]; then
        if cp "$LSD_PRE" "$LSD.evsoc-rollback" &&
           chmod 755 "$LSD.evsoc-rollback" &&
           mv "$LSD.evsoc-rollback" "$LSD"; then
            echo "EVSOC_LSD_ROLLBACK_OK"
        else
            echo "EVSOC_LSD_ROLLBACK_FAILED_USE=$LSD_PRE"
        fi
    fi
    rm -f "$LSD_PRE" "$LSD_PRE.evsoc-new" 2>/dev/null || true
    if [ "$TOUCHED_WLCPD" = 1 ] && [ -f "$WLCPD_PRE" ] && [ -f "$WLCPD" ]; then
        if cp "$WLCPD_PRE" "$WLCPD.evsoc-rollback" &&
           chmod 755 "$WLCPD.evsoc-rollback" &&
           mv "$WLCPD.evsoc-rollback" "$WLCPD"; then
            echo "EVSOC_WLCPD_ROLLBACK_OK"
        else
            echo "EVSOC_WLCPD_ROLLBACK_FAILED_USE=$WLCPD_PRE"
        fi
    fi
    rm -f "$WLCPD_PRE" "$WLCPD_PRE.evsoc-new" "$WLCPD.evsoc-rollback" 2>/dev/null || true
    if [ "$TOUCHED" = 1 ] && [ -f "$BACKUP" ]; then
        if cp "$BACKUP" "$MMIPOD.evsoc-rollback" &&
           chmod 755 "$MMIPOD.evsoc-rollback" &&
           verify_file "$MMIPOD.evsoc-rollback" "$STOCK_SHA" &&
           mv "$MMIPOD.evsoc-rollback" "$MMIPOD"; then
            echo "EVSOC_ROLLBACK_OK"
        else
            echo "EVSOC_ROLLBACK_FAILED_USE_BACKUP=$BACKUP"
        fi
    fi
    if [ "$BASE_EXISTED" = 0 ] && [ -d "$BASE" ]; then
        rm -rf "$BASE"
    fi
}

fail() {
    echo "EVSOC_INSTALL_FAIL=$1"
    rollback
    exit 1
}

# ---- preflight -----------------------------------------------------------
[ -d "$PAYLOAD" ] || fail PAYLOAD_MISSING
[ -f "$PAYLOAD/SHA256SUMS" ] || fail PAYLOAD_MANIFEST_MISSING
[ "$(payload_sum evsoc_verify)" != "MISSING" ] || fail PAYLOAD_MANIFEST_INCOMPLETE
if [ "$TEST" != 1 ]; then
    # The payload verifier is executed before anything else; require the manifest
    # entry and verify its digest with itself is impossible, so record it in output.
    echo "evsoc_verify manifest sha256=$(payload_sum evsoc_verify)"
fi
for f in libev_mu1367.so mm-ipod evsoc_verify EvSocFeed.jar iap2.cfg ev.conf wlcpd; do
    sum=$(payload_sum "$f")
    [ "$sum" != "MISSING" ] || fail "PAYLOAD_NOT_IN_MANIFEST_$f"
    verify_file "$PAYLOAD/$f" "$sum" || fail "PAYLOAD_HASH_MISMATCH_$f"
done

verify_file "$IFS_JXE" "$FW_SHA" || fail EXACT_MU1367_FIRMWARE_REQUIRED
verify_file "$DRIVER" "$DRIVER_SHA" || fail CARPLAY_MAPS_DRIVER_0CA39135_REQUIRED
verify_file "$SYS_CFG" "$CFG_SHA" || fail CARPLAY_MAPS_IAP2_CFG_0D412934_REQUIRED
lsd_layout_ok "$LSD" || fail LSD_SH_LAYOUT_UNSUPPORTED

WLCPD_PAYLOAD_SHA=$(payload_sum wlcpd)
if [ -e "$WLCPD" ]; then
    if valid_wlcpd_stock "$WLCPD"; then
        if [ -f "$WLCPD_BACKUP" ] && ! valid_wlcpd_stock "$WLCPD_BACKUP"; then
            fail EXISTING_WLCPD_BACKUP_HASH_MISMATCH
        fi
        WLCPD_MODE=replace
        echo "wireless path: CarPlay Maps v1.7.3 stock wlcpd detected (EV wireless support enabled)"
    elif active_wlcpd_is_ev; then
        if [ -f "$WLCPD_BACKUP" ]; then
            valid_wlcpd_stock "$WLCPD_BACKUP" || fail EXISTING_WLCPD_BACKUP_HASH_MISMATCH
        elif [ -z "$SD_WLCPD_BACKUP" ] || ! valid_wlcpd_stock "$SD_WLCPD_BACKUP"; then
            fail EXISTING_WLCPD_BACKUP_MISSING
        fi
        WLCPD_MODE=replace
        echo "wireless path: EV wlcpd already active (update)"
    else
        echo "WARN: /mnt/app/wlcp/bt/wlcpd differs from supported v1.7.3 stock hash; wireless EV support skipped (cable-only)"
        WLCPD_MODE=skip
    fi
else
    echo "wireless path: no CarPlay Maps wireless layer wlcpd found (cable-only)"
fi
echo "wlcpd payload sha256=$WLCPD_PAYLOAD_SHA"

if [ -f "$BACKUP" ]; then
    # Update/reinstall over an existing EV-status installation: the saved stock
    # binary must still be the verified original.
    verify_file "$BACKUP" "$STOCK_SHA" || fail EXISTING_BACKUP_HASH_MISMATCH
    [ "$(size_of "$BACKUP")" = "$STOCK_SIZE" ] || fail EXISTING_BACKUP_SIZE_MISMATCH
    echo "install mode: update (backup verified)"
else
    verify_file "$MMIPOD" "$STOCK_SHA" || fail STOCK_MM_IPOD_HASH_MISMATCH
    [ "$(size_of "$MMIPOD")" = "$STOCK_SIZE" ] || fail STOCK_MM_IPOD_SIZE_MISMATCH
    echo "install mode: fresh (stock mm-ipod verified)"
fi

# ---- mount / prep --------------------------------------------------------
if [ "$TEST" != 1 ]; then
    mount -uw /mnt/app || fail MOUNT_APP_RW
fi
mkdir -p "$BASE/backup" || fail BASE_MKDIR
TOUCHED=1

# Back up stock mm-ipod once, verified.
if [ ! -f "$BACKUP" ]; then
    cp "$MMIPOD" "$BACKUP.evsoc-new" || fail BACKUP_COPY
    # The launcher execs this backup copy, so it must stay executable.
    chmod 755 "$BACKUP.evsoc-new" || fail BACKUP_CHMOD
    verify_file "$BACKUP.evsoc-new" "$STOCK_SHA" || fail BACKUP_VERIFY
    mv "$BACKUP.evsoc-new" "$BACKUP" || fail BACKUP_ACTIVATE
fi
verify_file "$BACKUP" "$STOCK_SHA" || fail BACKUP_FINAL_VERIFY

# Extra safety: copy the verified stock mm-ipod backup to the SD card (off-device).
# Failure to write the SD copy is reported but does not abort the install.
if [ -n "$SDVOL" ] && [ -d "$SDVOL" ]; then
    SD_BDIR="$SDVOL/Log/evsoc"
    if mkdir -p "$SD_BDIR" 2>/dev/null &&
       cp "$BACKUP" "$SD_BDIR/.mm-ipod.stock.backup.evsoc-new" &&
       verify_file "$SD_BDIR/.mm-ipod.stock.backup.evsoc-new" "$STOCK_SHA" &&
       mv "$SD_BDIR/.mm-ipod.stock.backup.evsoc-new" "$SD_BDIR/mm-ipod.stock.backup"; then
        echo "off-device backup: $SD_BDIR/mm-ipod.stock.backup"
    else
        rm -f "$SD_BDIR/.mm-ipod.stock.backup.evsoc-new" 2>/dev/null || true
        echo "WARN: could not write off-device backup to $SD_BDIR (continuing)"
    fi
fi

# Wireless path: prepare the verified stock wlcpd backup (in-car first, SD rescue).
if [ "$WLCPD_MODE" = replace ]; then
    if ! valid_wlcpd_stock "$WLCPD_BACKUP" 2>/dev/null; then
        if [ -f "$WLCPD_BACKUP" ]; then
            fail WLCPD_BACKUP_HASH_MISMATCH
        fi
        if [ -n "$SD_WLCPD_BACKUP" ] && valid_wlcpd_stock "$SD_WLCPD_BACKUP"; then
            cp "$SD_WLCPD_BACKUP" "$WLCPD_BACKUP.evsoc-new" || fail WLCPD_BACKUP_RESCUE_COPY
            chmod 755 "$WLCPD_BACKUP.evsoc-new" || fail WLCPD_BACKUP_RESCUE_CHMOD
            valid_wlcpd_stock "$WLCPD_BACKUP.evsoc-new" || fail WLCPD_BACKUP_RESCUE_VERIFY
            mv "$WLCPD_BACKUP.evsoc-new" "$WLCPD_BACKUP" || fail WLCPD_BACKUP_RESCUE_ACTIVATE
            echo "using off-device SD backup for stock wlcpd: $SD_WLCPD_BACKUP"
        else
            valid_wlcpd_stock "$WLCPD" || fail WLCPD_STOCK_REQUIRED_FOR_BACKUP
            cp "$WLCPD" "$WLCPD_BACKUP.evsoc-new" || fail WLCPD_BACKUP_COPY
            chmod 755 "$WLCPD_BACKUP.evsoc-new" || fail WLCPD_BACKUP_CHMOD
            valid_wlcpd_stock "$WLCPD_BACKUP.evsoc-new" || fail WLCPD_BACKUP_VERIFY
            mv "$WLCPD_BACKUP.evsoc-new" "$WLCPD_BACKUP" || fail WLCPD_BACKUP_ACTIVATE
        fi
    fi
    valid_wlcpd_stock "$WLCPD_BACKUP" || fail WLCPD_BACKUP_FINAL_VERIFY
    if [ -n "$SDVOL" ] && [ -d "$SDVOL" ]; then
        SD_BDIR="$SDVOL/Log/evsoc"
        if mkdir -p "$SD_BDIR" 2>/dev/null &&
           cp "$WLCPD_BACKUP" "$SD_BDIR/.wlcpd.stock.backup.evsoc-new" &&
           valid_wlcpd_stock "$SD_BDIR/.wlcpd.stock.backup.evsoc-new" &&
           mv "$SD_BDIR/.wlcpd.stock.backup.evsoc-new" "$SD_BDIR/wlcpd.stock.backup"; then
            echo "off-device backup: $SD_BDIR/wlcpd.stock.backup"
        else
            rm -f "$SD_BDIR/.wlcpd.stock.backup.evsoc-new" 2>/dev/null || true
            echo "WARN: could not write off-device wlcpd backup to $SD_BDIR (continuing)"
        fi
    fi
fi

# Install payload files into /mnt/app/evsoc with temp + verify + rename.
for f in libev_mu1367.so mm-ipod evsoc_verify EvSocFeed.jar iap2.cfg ev.conf wlcpd; do
    sum=$(payload_sum "$f")
    cp "$PAYLOAD/$f" "$BASE/$f.evsoc-new" || fail "COPY_$f"
    case "$f" in
        libev_mu1367.so|mm-ipod|evsoc_verify|wlcpd) chmod 755 "$BASE/$f.evsoc-new" || fail "CHMOD_$f" ;;
        *) chmod 644 "$BASE/$f.evsoc-new" || fail "CHMOD_$f" ;;
    esac
    verify_file "$BASE/$f.evsoc-new" "$sum" || fail "INSTALLED_HASH_$f"
    mv "$BASE/$f.evsoc-new" "$BASE/$f" || fail "ACTIVATE_$f"
done
cp "$PAYLOAD/SHA256SUMS" "$BASE/SHA256SUMS.evsoc-new" || fail COPY_MANIFEST
mv "$BASE/SHA256SUMS.evsoc-new" "$BASE/SHA256SUMS" || fail ACTIVATE_MANIFEST

# Wireless path: snapshot the current active wlcpd and activate the EV build.
if [ "$WLCPD_MODE" = replace ]; then
    cp "$WLCPD" "$WLCPD_PRE.evsoc-new" || fail WLCPD_SNAPSHOT_COPY
    chmod 755 "$WLCPD_PRE.evsoc-new" || fail WLCPD_SNAPSHOT_CHMOD
    mv "$WLCPD_PRE.evsoc-new" "$WLCPD_PRE" || fail WLCPD_SNAPSHOT_ACTIVATE
    cp "$BASE/wlcpd" "$WLCPD.evsoc-new" || fail WLCPD_COPY
    chmod 755 "$WLCPD.evsoc-new" || fail WLCPD_CHMOD
    verify_file "$WLCPD.evsoc-new" "$WLCPD_PAYLOAD_SHA" || fail WLCPD_HASH
    mv "$WLCPD.evsoc-new" "$WLCPD" || fail WLCPD_ACTIVATE
    verify_file "$WLCPD" "$WLCPD_PAYLOAD_SHA" || fail WLCPD_FINAL_VERIFY
    TOUCHED_WLCPD=1
    echo "$WLCPD_PAYLOAD_SHA" > "$WLCPD_MARKER" || fail WLCPD_MARKER_WRITE
    echo "wireless EV: installed $WLCPD (stock backup: $WLCPD_BACKUP)"
else
    rm -f "$WLCPD_MARKER" 2>/dev/null || true
fi

# Live feed: add EvSocFeed.jar to the HMI boot classpath prepend list in lsd.sh.
# Back up the current (tokenless) lsd.sh, patch only the single BOOTCLASSPATH
# prepend line, verify layout and ksh syntax before activating. If lsd.sh
# already carries the token (reinstall/update), neither lsd.sh nor the backup is
# rewritten. A CarPlay Maps update replaces lsd.sh; running install/update again
# refreshes lsd.sh.orig to that new version before patching. Rollback restores
# the exact pre-install lsd.sh snapshot of this run (never a stale backup).
HAS_TOKEN=$(awk 'index($0, "/mnt/app/evsoc/EvSocFeed.jar:") > 0 { n++ } END { print n + 0 }' "$LSD")
if [ "$HAS_TOKEN" = 0 ]; then
    cp "$LSD" "$LSD_BACKUP.evsoc-new" || fail LSD_BACKUP_COPY
    chmod 644 "$LSD_BACKUP.evsoc-new" || fail LSD_BACKUP_CHMOD
    mv "$LSD_BACKUP.evsoc-new" "$LSD_BACKUP" || fail LSD_BACKUP_ACTIVATE
    cp "$LSD" "$LSD_PRE.evsoc-new" || fail LSD_SNAPSHOT_COPY
    chmod 644 "$LSD_PRE.evsoc-new" || fail LSD_SNAPSHOT_CHMOD
    mv "$LSD_PRE.evsoc-new" "$LSD_PRE" || fail LSD_SNAPSHOT_ACTIVATE
    awk '
        /^BOOTCLASSPATH="\$BOOTCLASSPATH -Xbootclasspath\/p:/ && !done {
            sub(/-Xbootclasspath\/p:/, "-Xbootclasspath/p:/mnt/app/evsoc/EvSocFeed.jar:");
            done = 1;
        }
        { print }
        END { if (!done) exit 1 }
    ' "$LSD" > "$LSD.evsoc-new" || { rm -f "$LSD.evsoc-new"; fail LSD_PATCH; }
    chmod 755 "$LSD.evsoc-new" || { rm -f "$LSD.evsoc-new"; fail LSD_CHMOD; }
    awk '
        /^BOOTCLASSPATH="\$BOOTCLASSPATH -Xbootclasspath\/p:/ { bcp++; if (index($0, "/mnt/app/evsoc/EvSocFeed.jar:") > 0) tok++ }
        /^\$J9 .*\$BOOTCLASSPATH .*-jxe/ { launch=NR }
        END { exit !(bcp == 1 && launch > 0 && tok == 1) }
    ' "$LSD.evsoc-new" || { rm -f "$LSD.evsoc-new"; fail LSD_PATCH_VERIFY; }
    if [ -x /bin/ksh ]; then
        /bin/ksh -n "$LSD.evsoc-new" || { rm -f "$LSD.evsoc-new"; fail LSD_SYNTAX; }
    else
        sh -n "$LSD.evsoc-new" || { rm -f "$LSD.evsoc-new"; fail LSD_SYNTAX; }
    fi
    mv "$LSD.evsoc-new" "$LSD" || fail LSD_ACTIVATE
    TOUCHED_LSD=1
elif [ "$HAS_TOKEN" = 1 ]; then
    awk '
        /^BOOTCLASSPATH="\$BOOTCLASSPATH -Xbootclasspath\/p:/ { bcp++; if (index($0, "/mnt/app/evsoc/EvSocFeed.jar:") > 0) tok++ }
        /^\$J9 .*\$BOOTCLASSPATH .*-jxe/ { launch=NR }
        END { exit !(bcp == 1 && launch > 0 && tok == 1) }
    ' "$LSD" || fail LSD_PATCH_VERIFY
else
    fail LSD_TOKEN_COUNT_UNEXPECTED
fi

# Install our launcher as the active mm-ipod (same filesystem /mnt/app).
LAUNCHER_TMP="$APP/armle/usr/sbin/.mm-ipod.evsoc-new"
cp "$PAYLOAD/mm-ipod" "$LAUNCHER_TMP" || fail LAUNCHER_COPY
chmod 755 "$LAUNCHER_TMP" || fail LAUNCHER_CHMOD
verify_file "$LAUNCHER_TMP" "$(payload_sum mm-ipod)" || fail LAUNCHER_VERIFY
mv "$LAUNCHER_TMP" "$MMIPOD" || fail LAUNCHER_ACTIVATE

echo "installed" > "$BASE/state" || fail STATE_WRITE
verify_file "$MMIPOD" "$(payload_sum mm-ipod)" || fail ACTIVE_LAUNCHER_FINAL_VERIFY
verify_file "$SYS_CFG" "$CFG_SHA" || fail SYSTEM_CFG_UNEXPECTEDLY_CHANGED
verify_file "$DRIVER" "$DRIVER_SHA" || fail DRIVER_UNEXPECTEDLY_CHANGED
lsd_layout_ok "$LSD" || fail LSD_FINAL_VERIFY
if [ "$WLCPD_MODE" = replace ]; then
    verify_file "$WLCPD" "$WLCPD_PAYLOAD_SHA" || fail WLCPD_FINAL_VERIFY
    valid_wlcpd_stock "$WLCPD_BACKUP" || fail WLCPD_BACKUP_FINAL_VERIFY
fi
rm -f "$LSD_PRE" "$LSD_PRE.evsoc-new" "$WLCPD_PRE" "$WLCPD_PRE.evsoc-new" 2>/dev/null || true

if [ "$TEST" != 1 ]; then
    sync
    mount -ur /mnt/app >/dev/null 2>&1 || true
fi

echo "EVSOC_INSTALL_OK"
echo "  hook:      $BASE/libev_mu1367.so"
echo "  launcher:  $MMIPOD (backup: $BACKUP)"
echo "  live feed: $BASE/EvSocFeed.jar (lsd.sh prepend; backup: $LSD_BACKUP)"
echo "  config:    $BASE/iap2.cfg (system cfg untouched)"
echo "  values:    $BASE/ev.conf"
if [ "$WLCPD_MODE" = replace ]; then
    echo "  wireless:  $WLCPD (EV wlcpd; stock backup: $WLCPD_BACKUP)"
else
    echo "  wireless:  unchanged (cable/SmartDongle EV status only)"
fi
echo "  log:       /dev/shmem/evsoc.log"
echo "  disable:   touch $BASE/disable"
echo "  NEXT: reboot, connect iPhone via USB cable or CarPlay SmartDongle"
exit 0
