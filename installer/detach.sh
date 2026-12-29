#!/bin/sh
# MU1367 EV-status: detach EvSocFeed.jar from lsd.sh before a CarPlay Maps update.
#
# CarPlay Maps updates (e.g. v1.7.0-e -> v1.7.3) remove their old wireless layer
# first and verify lsd.sh against that layer's installed receipt. Our
# -Xbootclasspath/p:/mnt/app/evsoc/EvSocFeed.jar: token makes that check fail,
# so it is removed here. /mnt/app/evsoc, the mm-ipod launcher, backups and all
# other files stay untouched. After the CarPlay Maps update run EV-Status
# install/update (install.sh) again to re-add the token, then reboot.
#
# Host mock test hooks: EVSOC_TEST_ROOT, EVSOC_VERIFY_BIN, EVSOC_SD_VOL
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

APP="$R/mnt/app"
LSD="$APP/eso/hmi/lsd/lsd.sh"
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

MOUNTED_RW=0
fail() {
    rm -f "$LSD.evsoc-new" 2>/dev/null || true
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
if [ "$TOKCNT" = 0 ]; then
    echo "EVSOC_DETACH_NOTHING_TO_DO"
    echo "  lsd.sh has no EvSocFeed.jar entry"
    exit 0
fi
[ "$TOKCNT" = 1 ] || fail LSD_TOKEN_COUNT_UNEXPECTED

# /mnt/app is mounted read-only at boot; remount writable before staging lsd.sh.
if [ "$TEST" != 1 ]; then
    mount -uw /mnt/app || fail MOUNT_APP_RW
    MOUNTED_RW=1
fi

# Remove only our token from the single BOOTCLASSPATH prepend line.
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

# Strong check for CarPlay Maps updates: the detached file must equal the lsd.sh
# recorded in the installed wireless layer's receipt, otherwise the layer's
# uninstall/recover would still refuse it. Fail closed and change nothing.
if [ -f "$OWR/installed.index" ]; then
    [ -f "$OWR/control.sh" ] || fail CARPLAY_RECEIPT_UNREADABLE
    K=$(awk -F'"' '
        /^ k[0-9][0-9]*\) echo "\$M\// && $3 == ";;" && $2 == "$M/mnt/app/eso/hmi/lsd/lsd.sh" {
            k = substr($1, 2); sub(/\).*/, "", k); print k; exit
        }
    ' "$OWR/control.sh")
    [ -n "$K" ] || fail CARPLAY_RECEIPT_UNREADABLE
    IH=$(awk -v k="$K" '$1 == k { print $2; exit }' "$OWR/installed.index" 2>/dev/null)
    [ -n "$IH" ] || fail CARPLAY_RECEIPT_UNREADABLE
    verify_file "$LSD.evsoc-new" "$IH" || fail CARPLAY_RECEIPT_MISMATCH
    echo "receipt check: detached lsd.sh matches CarPlay Maps installed receipt ($K $IH)"
else
    echo "receipt check: no CarPlay Maps wireless layer receipt found (skipped)"
fi

chmod 755 "$LSD.evsoc-new" || { rm -f "$LSD.evsoc-new"; fail LSD_CHMOD; }
mv "$LSD.evsoc-new" "$LSD" || { rm -f "$LSD.evsoc-new"; fail LSD_ACTIVATE; }
if [ "$TEST" != 1 ]; then
    sync
    mount -ur /mnt/app >/dev/null 2>&1 || true
    MOUNTED_RW=0
fi

echo "EVSOC_DETACH_OK"
echo "  EvSocFeed.jar entry removed from lsd.sh; EV-status files and mm-ipod launcher kept"
echo "  NEXT: run CarPlay Maps update, then EV-Status install/update and reboot"
exit 0
