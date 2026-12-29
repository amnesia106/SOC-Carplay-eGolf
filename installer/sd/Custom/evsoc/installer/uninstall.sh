#!/bin/sh
# MU1367 EV-status uninstaller (fail-closed).
# Restores the verified stock mm-ipod from /mnt/app/evsoc/backup/mm-ipod.stock
# (or from the off-device SD backup Log/evsoc/mm-ipod.stock.backup if the
# in-car backup is missing/corrupt) and removes /mnt/app/evsoc.
# Removes only our EvSocFeed.jar token from lsd.sh; leaves the rest of lsd.sh,
# driver and iap2.cfg untouched. Also restores the verified stock wlcpd if our
# EV wireless wlcpd is active.
#
# Host mock test hooks: EVSOC_TEST_ROOT, EVSOC_TEST_STOCK_SHA, EVSOC_TEST_STOCK_SIZE,
# EVSOC_TEST_WLCPD_STOCK_SHA, EVSOC_TEST_WLCPD_STOCK_SIZE, EVSOC_VERIFY_BIN, EVSOC_SD_VOL
set -u
PATH="/proc/boot:/bin:/usr/bin:/sbin:/usr/sbin:/mnt/app/armle/bin:/mnt/app/armle/usr/bin:/mnt/app/armle/sbin:/mnt/app/armle/usr/sbin:${PATH:-}"
export PATH

case "$0" in
    */*) SCRIPT_DIR=$(cd "${0%/*}" && pwd) ;;
    *)   SCRIPT_DIR=$(pwd) ;;
esac
R="${EVSOC_TEST_ROOT:-}"
TEST=0
if [ -n "$R" ]; then TEST=1; fi

STOCK_SHA=de99a7f4dd941589c6d5173b7601856275c4ea615229058ec84b8e3efa748d27
STOCK_SIZE=40297
WLCPD_STOCK_SHA=62153a275a9fa1f818883f11470b6f33f6d896804e5a5b630e2a60d6940d3dbb
WLCPD_STOCK_SIZE=187108
if [ "$TEST" = 1 ]; then
    STOCK_SHA="${EVSOC_TEST_STOCK_SHA:-$STOCK_SHA}"
    STOCK_SIZE="${EVSOC_TEST_STOCK_SIZE:-$STOCK_SIZE}"
    WLCPD_STOCK_SHA="${EVSOC_TEST_WLCPD_STOCK_SHA:-$WLCPD_STOCK_SHA}"
    WLCPD_STOCK_SIZE="${EVSOC_TEST_WLCPD_STOCK_SIZE:-$WLCPD_STOCK_SIZE}"
fi

APP="$R/mnt/app"
MMIPOD="$APP/armle/usr/sbin/mm-ipod"
BASE="$APP/evsoc"
BACKUP="$BASE/backup/mm-ipod.stock"
WLCPD="$APP/wlcp/bt/wlcpd"
WLCPD_BACKUP="$BASE/backup/wlcpd.stock"
VERIFY="${EVSOC_VERIFY_BIN:-$BASE/evsoc_verify}"
if [ ! -x "$VERIFY" ]; then
    VERIFY="$SCRIPT_DIR/payload/evsoc_verify"
fi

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

size_of() {
    [ -e "$1" ] || { echo ""; return; }
    set -- $(ls -ln "$1" 2>/dev/null)
    echo "$5"
}

valid_backup() {
    verify_file "$1" "$STOCK_SHA" && [ "$(size_of "$1")" = "$STOCK_SIZE" ]
}

is_stock() {
    valid_backup "$MMIPOD"
}

valid_wlcpd_stock() {
    verify_file "$1" "$WLCPD_STOCK_SHA" && [ "$(size_of "$1")" = "$WLCPD_STOCK_SIZE" ]
}

fail() {
    echo "EVSOC_UNINSTALL_FAIL=$1"
    exit 1
}

# Nothing installed at all?
if [ ! -d "$BASE" ] && is_stock; then
    echo "EVSOC_UNINSTALL_NOTHING_TO_DO"
    exit 0
fi

# Pick the restore source: in-car backup first, then off-device SD backup.
SRC=""
if [ -f "$BACKUP" ]; then
    if valid_backup "$BACKUP"; then
        SRC="$BACKUP"
    else
        echo "WARN: in-car backup invalid: $BACKUP"
    fi
fi
if [ -z "$SRC" ] && [ -n "$SD_BACKUP" ] && [ -f "$SD_BACKUP" ]; then
    if valid_backup "$SD_BACKUP"; then
        SRC="$SD_BACKUP"
        echo "using off-device SD backup: $SD_BACKUP"
    else
        echo "WARN: off-device SD backup invalid: $SD_BACKUP"
    fi
fi

if [ -z "$SRC" ]; then
    if is_stock; then
        echo "no valid backup present; active mm-ipod is stock; removing $BASE only"
    else
        if [ -f "$BACKUP" ]; then
            fail BACKUP_HASH_MISMATCH
        fi
        fail NO_BACKUP_AND_ACTIVE_MM_IPOD_NOT_STOCK
    fi
elif is_stock; then
    echo "active mm-ipod already stock; removing $BASE only"
else
    if [ "$TEST" != 1 ]; then
        mount -uw /mnt/app || fail MOUNT_APP_RW
    fi
    TMP="$APP/armle/usr/sbin/.mm-ipod.evsoc-restore"
    cp "$SRC" "$TMP" || fail RESTORE_COPY
    chmod 755 "$TMP" || fail RESTORE_CHMOD
    verify_file "$TMP" "$STOCK_SHA" || fail RESTORE_VERIFY
    mv "$TMP" "$MMIPOD" || fail RESTORE_ACTIVATE
    is_stock || fail RESTORE_FINAL_VERIFY
fi

if [ "$TEST" != 1 ]; then
    mount -uw /mnt/app || fail MOUNT_APP_RW
fi

# Remove the EvSocFeed.jar entry from the HMI boot classpath in lsd.sh (if present).
LSD="$APP/eso/hmi/lsd/lsd.sh"
if [ -f "$LSD" ]; then
    TOKCNT=$(awk 'index($0, "/mnt/app/evsoc/EvSocFeed.jar:") > 0 { n++ } END { print n + 0 }' "$LSD")
    if [ "$TOKCNT" = 1 ]; then
        awk '
            /^BOOTCLASSPATH="\$BOOTCLASSPATH -Xbootclasspath\/p:/ && index($0, "/mnt/app/evsoc/EvSocFeed.jar:") > 0 {
                gsub(/\/mnt\/app\/evsoc\/EvSocFeed.jar:/, "");
                done = 1;
            }
            { print }
            END { if (!done) exit 1 }
        ' "$LSD" > "$LSD.evsoc-new" || { rm -f "$LSD.evsoc-new"; fail LSD_UNPATCH; }
        if [ -x /bin/ksh ]; then
            /bin/ksh -n "$LSD.evsoc-new" || { rm -f "$LSD.evsoc-new"; fail LSD_SYNTAX; }
        else
            sh -n "$LSD.evsoc-new" || { rm -f "$LSD.evsoc-new"; fail LSD_SYNTAX; }
        fi
        chmod 755 "$LSD.evsoc-new" || { rm -f "$LSD.evsoc-new"; fail LSD_CHMOD; }
        mv "$LSD.evsoc-new" "$LSD" || fail LSD_UNPATCH_ACTIVATE
        LEFT=$(awk 'index($0, "/mnt/app/evsoc/EvSocFeed.jar:") > 0 { n++ } END { print n + 0 }' "$LSD")
        [ "$LEFT" = 0 ] || fail LSD_UNPATCH_VERIFY
    elif [ "$TOKCNT" != 0 ]; then
        fail LSD_TOKEN_COUNT_UNEXPECTED
    fi
fi

# Restore the verified stock wlcpd when our EV wireless daemon is active.
EV_WLCPD_SHA=$(awk '$2 == "wlcpd" { print $1; exit }' "$BASE/SHA256SUMS" 2>/dev/null)
if [ -f "$BASE/wlcpd.ev" ] && [ -f "$WLCPD" ] && [ -n "$EV_WLCPD_SHA" ]; then
    if valid_wlcpd_stock "$WLCPD"; then
        echo "wireless wlcpd already stock"
    elif verify_file "$WLCPD" "$EV_WLCPD_SHA"; then
        WSRC=""
        if [ -f "$WLCPD_BACKUP" ]; then
            if valid_wlcpd_stock "$WLCPD_BACKUP"; then
                WSRC="$WLCPD_BACKUP"
            else
                echo "WARN: in-car wlcpd backup invalid: $WLCPD_BACKUP"
            fi
        fi
        if [ -z "$WSRC" ] && [ -n "$SD_WLCPD_BACKUP" ] && [ -f "$SD_WLCPD_BACKUP" ]; then
            if valid_wlcpd_stock "$SD_WLCPD_BACKUP"; then
                WSRC="$SD_WLCPD_BACKUP"
                echo "using off-device SD backup: $SD_WLCPD_BACKUP"
            else
                echo "WARN: off-device SD wlcpd backup invalid: $SD_WLCPD_BACKUP"
            fi
        fi
        if [ -z "$WSRC" ]; then
            if [ -f "$WLCPD_BACKUP" ]; then
                fail WLCPD_BACKUP_HASH_MISMATCH
            fi
            fail NO_WLCPD_BACKUP_AND_ACTIVE_WLCPD_NOT_STOCK
        fi
        TMP="$APP/wlcp/bt/.wlcpd.evsoc-restore"
        cp "$WSRC" "$TMP" || fail WLCPD_RESTORE_COPY
        chmod 755 "$TMP" || fail WLCPD_RESTORE_CHMOD
        valid_wlcpd_stock "$TMP" || fail WLCPD_RESTORE_VERIFY
        mv "$TMP" "$WLCPD" || fail WLCPD_RESTORE_ACTIVATE
        valid_wlcpd_stock "$WLCPD" || fail WLCPD_RESTORE_FINAL_VERIFY
        echo "wireless wlcpd restored to stock"
    else
        fail WLCPD_CHANGED_PRESERVE_AND_INSPECT
    fi
fi

rm -rf "$BASE" || fail REMOVE_BASE
if [ "$TEST" != 1 ]; then
    sync
    mount -ur /mnt/app >/dev/null 2>&1 || true
fi
echo "EVSOC_UNINSTALL_OK reboot required"
exit 0
