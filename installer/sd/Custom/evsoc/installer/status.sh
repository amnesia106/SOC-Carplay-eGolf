#!/bin/sh
# MU1367 EV-status status helper (read-only).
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
DRIVER_SHA=0ca39135a9f2326d9781ae7b010b96ad0355a97562d133d6dec8a1633921ee85
CFG_SHA=0d41293494fbac1ec4aa73dce0082e5ffcb656f4164aef8f0afbda48f25f8713
WLCPD_STOCK_SHA=62153a275a9fa1f818883f11470b6f33f6d896804e5a5b630e2a60d6940d3dbb
if [ "$TEST" = 1 ]; then
    STOCK_SHA="${EVSOC_TEST_STOCK_SHA:-$STOCK_SHA}"
    DRIVER_SHA="${EVSOC_TEST_DRIVER_SHA:-$DRIVER_SHA}"
    CFG_SHA="${EVSOC_TEST_CFG_SHA:-$CFG_SHA}"
    WLCPD_STOCK_SHA="${EVSOC_TEST_WLCPD_STOCK_SHA:-$WLCPD_STOCK_SHA}"
fi

APP="$R/mnt/app"
MMIPOD="$APP/armle/usr/sbin/mm-ipod"
DRIVER="$APP/armle/lib/dll/ipod-drvr-iap2.so"
SYS_CFG="$R/mnt/system/etc/mm/iap2.cfg"
LSD="$APP/eso/hmi/lsd/lsd.sh"
WLCPD="$APP/wlcp/bt/wlcpd"
BASE="$APP/evsoc"
BACKUP="$BASE/backup/mm-ipod.stock"
VERIFY="${EVSOC_VERIFY_BIN:-$BASE/evsoc_verify}"
if [ ! -x "$VERIFY" ]; then
    VERIFY="$SCRIPT_DIR/payload/evsoc_verify"
fi

sha_of() {
    if [ -f "$1" ]; then
        if [ -x "$VERIFY" ]; then
            # verify prints only on mismatch; compute via a deliberately wrong expected value.
            # Parse without sed (GEM PATH may lack /usr/bin tools):
            # "verify: <file> sha256=<hex> expected=<hex>"
            out=$("$VERIFY" sha256 "$1" 0000000000000000000000000000000000000000000000000000000000000000 2>&1)
            case "$out" in
                *sha256=*)
                    got=${out#*sha256=}
                    got=${got%% *}
                    case "$got" in
                        ""|*[!0-9a-f]*) echo "no-verify-tool" ;;
                        *) echo "$got" ;;
                    esac
                    ;;
                *) echo "no-verify-tool" ;;
            esac
        else
            echo "no-verify-tool"
        fi
    else
        echo "missing"
    fi
}

show() {
    label="$1"; file="$2"; want="$3"
    got=$(sha_of "$file")
    if [ "$got" = "$want" ]; then state="OK"; elif [ "$got" = "missing" ]; then state="MISSING"; else state="DIFF"; fi
    echo "$label: $state $got"
}

echo "EVSOC status:"
[ -f "$BASE/state" ] && echo "state: $(cat "$BASE/state")" || echo "state: not installed"
show "active mm-ipod" "$MMIPOD" "$STOCK_SHA"
show "backup mm-ipod" "$BACKUP" "$STOCK_SHA"
show "carplay driver" "$DRIVER" "$DRIVER_SHA"
show "system iap2.cfg" "$SYS_CFG" "$CFG_SHA"
if [ -f "$LSD" ]; then
    TOKCNT=$(awk 'index($0, "/mnt/app/evsoc/EvSocFeed.jar:") > 0 { n++ } END { print n + 0 }' "$LSD")
    if [ "$TOKCNT" = 1 ]; then
        echo "lsd.sh live feed: ACTIVE (EvSocFeed.jar token present)"
    elif [ "$TOKCNT" = 0 ]; then
        echo "lsd.sh live feed: DETACHED (run EV-Status install/update after CarPlay Maps update)"
    else
        echo "lsd.sh live feed: UNEXPECTED token lines=$TOKCNT"
    fi
else
    echo "lsd.sh live feed: MISSING"
fi
if [ -f "$WLCPD" ]; then
    WLGOT=$(sha_of "$WLCPD")
    EVSH=$(awk '$2 == "wlcpd" { print $1; exit }' "$BASE/SHA256SUMS" 2>/dev/null)
    if [ "$WLGOT" = "$WLCPD_STOCK_SHA" ]; then
        echo "wireless wlcpd: STOCK (EV wireless inactive)"
    elif [ -n "$EVSH" ] && [ "$WLGOT" = "$EVSH" ]; then
        echo "wireless wlcpd: EV-PATCHED $WLGOT"
    else
        echo "wireless wlcpd: DIFF $WLGOT"
    fi
    show "backup wlcpd" "$BASE/backup/wlcpd.stock" "$WLCPD_STOCK_SHA"
else
    echo "wireless wlcpd: absent"
fi
if [ -f "$BASE/libev_mu1367.so" ]; then
    echo "hook: $(sha_of "$BASE/libev_mu1367.so")"
    echo "launcher: $(sha_of "$BASE/mm-ipod")"
fi
[ -e "$BASE/disable" ] && echo "disable switch: PRESENT (hook passive)" || echo "disable switch: absent"
[ -f "$R/dev/shmem/evsoc.live" ] && { echo "--- evsoc.live ---"; cat "$R/dev/shmem/evsoc.live"; } || echo "evsoc.live: MISSING (live feed not active or HMI has not written yet)"
[ -f "$R/dev/shmem/evsoc.log" ] && { echo "--- evsoc.log ---"; cat "$R/dev/shmem/evsoc.log"; }
exit 0
