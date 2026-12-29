#!/bin/sh
# MU1367 EV-status: detach EV boot/files before a CarPlay Maps update.
#
# CarPlay Maps updates (e.g. v1.7.0-e -> v1.7.3) remove their old wireless layer
# first and verify lsd.sh and /mnt/app/wlcp/bt/wlcpd against that layer's
# installed receipts. Our -Xbootclasspath/p:/mnt/app/evsoc/EvSocFeed.jar: token
# in lsd.sh and our EV wlcpd break those checks, so this restores both while
# keeping /mnt/app/evsoc, the mm-ipod launcher, backups and all other files.
# After the CarPlay Maps update run EV-Status install/update (install.sh) again,
# then reboot.
#
# Host mock test hooks: EVSOC_TEST_ROOT, EVSOC_VERIFY_BIN, EVSOC_SD_VOL,
# EVSOC_TEST_WLCPD_STOCK_SHA, EVSOC_TEST_WLCPD_STOCK_SIZE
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

WLCPD_STOCK_SHA=62153a275a9fa1f818883f11470b6f33f6d896804e5a5b630e2a60d6940d3dbb
WLCPD_STOCK_SIZE=187108
if [ "$TEST" = 1 ]; then
    WLCPD_STOCK_SHA="${EVSOC_TEST_WLCPD_STOCK_SHA:-$WLCPD_STOCK_SHA}"
    WLCPD_STOCK_SIZE="${EVSOC_TEST_WLCPD_STOCK_SIZE:-$WLCPD_STOCK_SIZE}"
fi

APP="$R/mnt/app"
LSD="$APP/eso/hmi/lsd/lsd.sh"
WLCPD="$APP/wlcp/bt/wlcpd"
BASE="$APP/evsoc"
OWR="$APP/carplay-mu1367-openwl-s2"
VERIFY="${EVSOC_VERIFY_BIN:-$BASE/evsoc_verify}"
if [ ! -x "$VERIFY" ]; then
    VERIFY="$SCRIPT_DIR/payload/evsoc_verify"
fi

verify_file() {
    [ -f "$1" ] || return 1
    "$VERIFY" sha256 "$1" "$2" >/dev/null 2>&1
}

size_of() {
    [ -e "$1" ] || { echo ""; return; }
    set -- $(ls -ln "$1" 2>/dev/null)
    echo "$5"
}

valid_wlcpd_stock() {
    verify_file "$1" "$WLCPD_STOCK_SHA" && [ "$(size_of "$1")" = "$WLCPD_STOCK_SIZE" ]
}

# Key and recorded hash of one target path in the installed openwl layer receipt.
# $1 = path suffix below /mnt/app, e.g. /eso/hmi/lsd/lsd.sh (control.sh stores
# target lines as echo "$M/mnt/app/...").
receipt_key() {
    [ -f "$OWR/control.sh" ] || return 1
    awk -v suffix="$1" -F'"' '
        /^ k[0-9][0-9]*\) echo "\$M\// && $3 == ";;" {
            if ($2 == "$M/mnt/app" suffix) {
                k = substr($1, 2); sub(/\).*/, "", k); print k; exit
            }
        }
    ' "$OWR/control.sh"
}

receipt_hash() {
    [ -n "$1" ] && [ -f "$OWR/installed.index" ] || return 1
    awk -v k="$1" '$1 == k { print $2; exit }' "$OWR/installed.index" 2>/dev/null
}

MOUNTED_RW=0
fail() {
    rm -f "$LSD.evsoc-new" "$WLCPD.evsoc-new" 2>/dev/null || true
    if [ "$MOUNTED_RW" = 1 ] && [ "$TEST" != 1 ]; then
        mount -ur /mnt/app >/dev/null 2>&1 || true
    fi
    echo "EVSOC_DETACH_FAIL=$1"
    exit 1
}

[ -f "$LSD" ] || fail LSD_MISSING

# Same fail-closed layout check as the installer: exactly one BOOTCLASSPATH
# prepend line, before the J9 launch line, with at most one EV token line.
awk '
    /^BOOTCLASSPATH="\$BOOTCLASSPATH -Xbootclasspath\/p:/ { bcp++; bcpnr=NR; if (index($0, "/mnt/app/evsoc/EvSocFeed.jar:") > 0) tok++ }
    /^\$J9 .*\$BOOTCLASSPATH .*-jxe/ { launch=NR }
    END { exit !(bcp == 1 && launch > 0 && bcpnr < launch && tok <= 1) }
' "$LSD" || fail LSD_SH_LAYOUT_UNSUPPORTED

TOKCNT=$(awk 'index($0, "/mnt/app/evsoc/EvSocFeed.jar:") > 0 { n++ } END { print n + 0 }' "$LSD")
[ "$TOKCNT" = 0 ] || [ "$TOKCNT" = 1 ] || fail LSD_TOKEN_COUNT_UNEXPECTED
LSD_NEED_PATCH=$TOKCNT

# Wireless path: restore the stock wlcpd if our EV daemon is active. Only when
# the installation has a wlcpd entry in its manifest (newer EV plugin); older
# installs never touched wlcpd.
EV_WLCPD_SHA=$(awk '$2 == "wlcpd" { print $1; exit }' "$BASE/SHA256SUMS" 2>/dev/null)
WLCPD_NEED_RESTORE=0
WSRC=""
WLCPD_RECEIPT_RESTORE=""
if [ -f "$BASE/wlcpd.ev" ] && [ -f "$WLCPD" ] && [ -n "$EV_WLCPD_SHA" ]; then
    if valid_wlcpd_stock "$WLCPD"; then
        WLCPD_STATE=stock
    elif verify_file "$WLCPD" "$EV_WLCPD_SHA"; then
        WLCPD_STATE=ev
        WSRC="$BASE/backup/wlcpd.stock"
        [ -f "$WSRC" ] || fail WLCPD_BACKUP_MISSING
        valid_wlcpd_stock "$WSRC" || fail WLCPD_BACKUP_HASH_MISMATCH
        WLCPD_NEED_RESTORE=1
    else
        fail WLCPD_CHANGED_PRESERVE_AND_INSPECT
    fi
else
    WLCPD_STATE=none
fi

# Prepare the detached lsd.sh and verify it against the CarPlay Maps receipt.
LSD_RECEIPT_HASH=""
if [ "$LSD_NEED_PATCH" = 1 ]; then
    awk '
        /^BOOTCLASSPATH="\$BOOTCLASSPATH -Xbootclasspath\/p:/ && index($0, "/mnt/app/evsoc/EvSocFeed.jar:") > 0 {
            gsub(/\/mnt\/app\/evsoc\/EvSocFeed\.jar:/, "");
            done = 1;
        }
        { print }
        END { if (!done) exit 1 }
    ' "$LSD" > "$LSD.evsoc-new" || fail LSD_UNPATCH
    LEFT=$(awk 'index($0, "/mnt/app/evsoc/EvSocFeed.jar:") > 0 { n++ } END { print n + 0 }' "$LSD.evsoc-new")
    [ "$LEFT" = 0 ] || fail LSD_UNPATCH_VERIFY
    if [ -x /bin/ksh ]; then
        /bin/ksh -n "$LSD.evsoc-new" || fail LSD_SYNTAX
    else
        sh -n "$LSD.evsoc-new" || fail LSD_SYNTAX
    fi
fi

if [ -f "$OWR/installed.index" ]; then
    [ -f "$OWR/control.sh" ] || fail CARPLAY_RECEIPT_UNREADABLE
    if [ "$LSD_NEED_PATCH" = 1 ]; then
        K=$(receipt_key /eso/hmi/lsd/lsd.sh)
        [ -n "$K" ] || fail CARPLAY_RECEIPT_UNREADABLE
        LSD_RECEIPT_HASH=$(receipt_hash "$K")
        [ -n "$LSD_RECEIPT_HASH" ] || fail CARPLAY_RECEIPT_UNREADABLE
        verify_file "$LSD.evsoc-new" "$LSD_RECEIPT_HASH" || fail CARPLAY_RECEIPT_MISMATCH
    fi
    if [ "$WLCPD_STATE" != none ]; then
        KW=$(receipt_key /wlcp/bt/wlcpd)
        [ -n "$KW" ] || fail CARPLAY_RECEIPT_UNREADABLE
        IH=$(receipt_hash "$KW")
        [ -n "$IH" ] || fail CARPLAY_RECEIPT_UNREADABLE
        if [ "$WLCPD_NEED_RESTORE" = 1 ]; then
            verify_file "$WSRC" "$IH" || fail WLCPD_RECEIPT_MISMATCH
            WLCPD_RECEIPT_RESTORE="$KW $IH"
        else
            verify_file "$WLCPD" "$IH" || fail WLCPD_RECEIPT_MISMATCH
        fi
    fi
fi

if [ "$LSD_NEED_PATCH" = 0 ] && [ "$WLCPD_NEED_RESTORE" = 0 ]; then
    echo "EVSOC_DETACH_NOTHING_TO_DO"
    echo "  lsd.sh has no EvSocFeed.jar entry and wireless wlcpd is already stock"
    exit 0
fi

# /mnt/app is mounted read-only at boot; remount writable before staging files.
if [ "$TEST" != 1 ]; then
    mount -uw /mnt/app || fail MOUNT_APP_RW
    MOUNTED_RW=1
fi

# Restore the stock wlcpd first (if the EV wireless daemon is active).
if [ "$WLCPD_NEED_RESTORE" = 1 ]; then
    cp "$WSRC" "$WLCPD.evsoc-new" || fail WLCPD_RESTORE_COPY
    chmod 755 "$WLCPD.evsoc-new" || fail WLCPD_RESTORE_CHMOD
    valid_wlcpd_stock "$WLCPD.evsoc-new" || fail WLCPD_RESTORE_VERIFY
    mv "$WLCPD.evsoc-new" "$WLCPD" || fail WLCPD_RESTORE_ACTIVATE
    valid_wlcpd_stock "$WLCPD" || fail WLCPD_RESTORE_FINAL_VERIFY
    if [ -n "$WLCPD_RECEIPT_RESTORE" ]; then
        echo "receipt check: restored wlcpd matches CarPlay Maps installed receipt ($WLCPD_RECEIPT_RESTORE)"
    fi
    echo "wireless: stock wlcpd restored ($WLCPD)"
fi

if [ "$LSD_NEED_PATCH" = 1 ]; then
    chmod 755 "$LSD.evsoc-new" || { rm -f "$LSD.evsoc-new"; fail LSD_CHMOD; }
    mv "$LSD.evsoc-new" "$LSD" || { rm -f "$LSD.evsoc-new"; fail LSD_ACTIVATE; }
    if [ -n "$LSD_RECEIPT_HASH" ]; then
        echo "receipt check: detached lsd.sh matches CarPlay Maps installed receipt ($LSD_RECEIPT_HASH)"
    elif [ ! -f "$OWR/installed.index" ]; then
        echo "receipt check: no CarPlay Maps wireless layer receipt found (skipped)"
    fi
fi

if [ "$TEST" != 1 ]; then
    sync
    mount -ur /mnt/app >/dev/null 2>&1 || true
    MOUNTED_RW=0
fi

echo "EVSOC_DETACH_OK"
if [ "$LSD_NEED_PATCH" = 1 ]; then
    echo "  EvSocFeed.jar entry removed from lsd.sh"
fi
if [ "$WLCPD_NEED_RESTORE" = 1 ]; then
    echo "  EV wlcpd removed; stock CarPlay Maps wlcpd restored"
fi
echo "  EV-status files, mm-ipod launcher and backups kept"
echo "  NEXT: run CarPlay Maps update, then EV-Status install/update and reboot"
exit 0
