#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# SmartDongle EV Identify overlay installer (local only; no firmware flash).
#   ./install.sh install   upload evident.so + chained native_start.sh
#   ./install.sh status    read-only status/log check
#   ./install.sh remove    restore original native_start.sh, remove evident.so
# Requires the existing native111.so / root CGI (shell.cgi) from the AID
# second-screen installation. It never touches native111.so or the init script.
# The downfile.cgi upload helper is adapted from install.sh in
# octacon84/carplay-vc-dongle (GPL-3.0-or-later); original launcher is kept in
# assets/native_start.sh.orig with attribution in NOTICE.md.
set -u
export LC_ALL=C

DEV=${DEV:-192.168.1.101}
BASE="http://$DEV"
HERE=$(cd "$(dirname "$0")" && pwd)
CGI="$BASE/cgi-bin/shell.cgi"
UP="$BASE/cgi-bin/downfile.cgi"
TRAV="../../../../etc/shttpd"

SRC_SO="$HERE/payload/evident.so"
SRC_LAUNCHER="$HERE/payload/native_start.sh.evident"
ORIG_LAUNCHER="$HERE/assets/native_start.sh.orig"

MD5_SD=28a49180b19fcc71eddd01b895314a5b
MD5_N111=8f5583aa807046025f39c2e85df02429
MD5_LAUNCH_ORIG=215ff3c2b18d630f91223cb41fe13766
MD5_LAUNCH_EV=b43139690eef15536193eab44de55c61
MD5_EVIDENT=68ee30780b72c563ee9dbf551c3f3836

note() { echo "$*"; }
die() { echo "ERROR: $*" >&2; exit 1; }
md5_file() { md5 -q "$1" 2>/dev/null || md5sum "$1" | awk '{print $1}'; }

alive() {
    [ "$(curl -s -m 6 -o /dev/null -w '%{http_code}' "$BASE/cgi-bin/getversion.cgi" 2>/dev/null)" = "200" ]
}
root_ok() { curl -s -m 8 "$CGI" 2>/dev/null | grep -q 'Uid:'; }
dcmd() { curl -s -m 60 -G --data-urlencode "cmd=$1" "$CGI" 2>/dev/null | tr -d '\r'; }

send_chunk() {
    local resp
    resp=$(curl -sS -m 60 -F "chunk=@$1;filename=$2" "$UP" 2>&1 | tr -d '\r')
    case "$resp" in
        *"write data"*) return 0 ;;
        *) return 1 ;;
    esac
}

upload_to() {
    local f=$1 remote=$2 tmp n i part suf empty
    tmp=$(mktemp -d)
    split -b 10240 -d -a 3 "$f" "$tmp/c" || { rm -rf "$tmp"; return 1; }
    n=$(ls "$tmp" | wc -l | tr -d ' ')
    i=0
    for part in "$tmp"/c*; do
        if [ "$i" -eq $((n - 1)) ] && [ "$n" -gt 1 ]; then
            suf=":$(md5_file "$f").2"
        else
            suf=".1"
        fi
        send_chunk "$part" "$remote$suf" || { rm -rf "$tmp"; return 1; }
        i=$((i + 1))
    done
    if [ "$n" -eq 1 ]; then
        empty="$tmp/e"; : >"$empty"
        send_chunk "$empty" "$remote:$(md5_file "$f").2" || { rm -rf "$tmp"; return 1; }
    fi
    rm -rf "$tmp"
    return 0
}

push() {
    local f=$1 name=$2 want got try
    [ -f "$f" ] || die "missing $f"
    want=$(md5_file "$f")
    for try in 1 2 3 4 5 6; do
        dcmd "rm -f /etc/shttpd/$name" >/dev/null
        if upload_to "$f" "$TRAV/$name"; then
            got=$(dcmd "md5sum /etc/shttpd/$name" | awk '{print $1}')
            if [ "$got" = "$want" ]; then
                note "   $name  $(wc -c <"$f" | tr -d ' ') B  md5 $want"
                return 0
            fi
            note "   $name: device has '$got' (try $try)"
        else
            note "   $name: upload not confirmed (try $try)"
        fi
        sleep 1
    done
    return 1
}

check_pins() {
    local got
    got=$(dcmd "md5sum /usr/lib/libSdCarplay.so | sed 's/ .*//'")
    [ "$got" = "$MD5_SD" ] || die "libSdCarplay.so md5 '$got' != $MD5_SD"
    got=$(dcmd "md5sum /etc/hook/native111.so | sed 's/ .*//'")
    [ "$got" = "$MD5_N111" ] || die "native111.so md5 '$got' != $MD5_N111"
    got=$(dcmd "md5sum /etc/hook/native_start.sh | sed 's/ .*//'")
    case "$got" in
        "$MD5_LAUNCH_ORIG"|"$MD5_LAUNCH_EV") ;;
        *) die "native_start.sh unexpected md5 '$got'; refusing to touch it" ;;
    esac
}

do_install() {
    alive || die "dongle not reachable at $BASE"
    root_ok || die "no root shell.cgi channel (install native111.shim first)"
    [ -f "$SRC_SO" ] || die "missing $SRC_SO"
    [ -f "$SRC_LAUNCHER" ] || die "missing $SRC_LAUNCHER"
    [ -f "$ORIG_LAUNCHER" ] || die "missing $ORIG_LAUNCHER"
    [ "$(md5_file "$SRC_SO")" = "$MD5_EVIDENT" ] || die "evident.so md5 is not the reviewed build"
    [ "$(md5_file "$SRC_LAUNCHER")" = "$MD5_LAUNCH_EV" ] || die "patched launcher md5 mismatch"
    [ "$(md5_file "$ORIG_LAUNCHER")" = "$MD5_LAUNCH_ORIG" ] || die "original launcher md5 mismatch"
    check_pins
    note "== uploading"
    push "$SRC_SO" ev_evident.so || die "could not upload evident.so"
    push "$SRC_LAUNCHER" ev_native_start.sh || die "could not upload native_start.sh"

    note "== installing backup + files"
    # Backup the untouched original only once; verify it after copy.
    dcmd "if [ ! -f /etc/hook/native_start.sh.pre-evident ]; then cp /etc/hook/native_start.sh /etc/hook/native_start.sh.pre-evident; fi; chmod 644 /etc/hook/native_start.sh.pre-evident; md5sum /etc/hook/native_start.sh.pre-evident" >/dev/null
    got=$(dcmd "md5sum /etc/hook/native_start.sh.pre-evident | sed 's/ .*//'")
    [ "$got" = "$MD5_LAUNCH_ORIG" ] || die "backup launcher md5 '$got' != original"

    dcmd "cp /etc/shttpd/ev_evident.so /etc/hook/evident.so && chmod 755 /etc/hook/evident.so" >/dev/null
    got=$(dcmd "md5sum /etc/hook/evident.so | sed 's/ .*//'")
    [ "$got" = "$MD5_EVIDENT" ] || die "evident.so on device md5 '$got' != $MD5_EVIDENT"

    dcmd "cp /etc/shttpd/ev_native_start.sh /etc/hook/native_start.sh && chmod 755 /etc/hook/native_start.sh" >/dev/null
    got=$(dcmd "md5sum /etc/hook/native_start.sh | sed 's/ .*//'")
    [ "$got" = "$MD5_LAUNCH_EV" ] || die "native_start.sh on device md5 '$got' != $MD5_LAUNCH_EV"

    # Verify the combined preload loads into a throwaway shell (constructor is a
    # no-op without libSdCarplay.so), then clean temporary docroot files.
    out=$(dcmd "LD_PRELOAD=/etc/hook/native111.so:/etc/hook/evident.so /bin/sh -c 'exit 0'; echo rc=\$?")
    case "$out" in *"rc=0"*) ;; *) die "combined LD_PRELOAD probe failed: $out" ;; esac
    dcmd "rm -f /etc/shttpd/ev_evident.so /etc/shttpd/ev_native_start.sh" >/dev/null
    note "OK: installed. Replug/power-cycle the dongle to load the new launcher."
    note "Rollback: $HERE/install.sh remove  (then replug)"
}

do_status() {
    alive || die "dongle not reachable at $BASE"
    if root_ok; then
        dcmd 'echo "== hook files"; ls -la /etc/hook 2>&1; echo "== hashes"; md5sum /etc/hook/evident.so /etc/hook/native111.so /etc/hook/native_start.sh /etc/hook/native_start.sh.pre-evident 2>&1; echo "== launcher marker"; grep -n "EVSO\|PRELOAD" /etc/hook/native_start.sh 2>&1; echo "== process"; pidof sdDongle; echo "== evident.log"; tail -c 3000 /mnt/UDISK/hook/evident.log 2>&1; echo; echo "== native111.log tail"; tail -c 1200 /mnt/UDISK/hook/native111.log 2>&1'
    else
        note "no root shell.cgi channel"
    fi
}

do_remove() {
    alive || die "dongle not reachable at $BASE"
    root_ok || die "no root shell.cgi channel"
    got=$(dcmd "md5sum /etc/hook/native_start.sh.pre-evident | sed 's/ .*//'")
    [ "$got" = "$MD5_LAUNCH_ORIG" ] || die "backup launcher missing/changed ('$got'); not touching launcher"
    dcmd "cp /etc/hook/native_start.sh.pre-evident /etc/hook/native_start.sh && chmod 755 /etc/hook/native_start.sh" >/dev/null
    got=$(dcmd "md5sum /etc/hook/native_start.sh | sed 's/ .*//'")
    [ "$got" = "$MD5_LAUNCH_ORIG" ] || die "restored launcher md5 '$got' != original"
    dcmd "rm -f /etc/hook/evident.so /etc/hook/evident.log /etc/hook/evident.log.1 /etc/hook/evident.off /etc/hook/native_start.sh.pre-evident /etc/shttpd/ev_evident.so /etc/shttpd/ev_native_start.sh" >/dev/null
    note "OK: removed evident overlay and restored original native_start.sh (native111 untouched)."
    note "Replug/power-cycle the dongle for stock launcher to take effect."
}

case "${1:-install}" in
    install) do_install ;;
    status)  do_status ;;
    remove)  do_remove ;;
    *) sed -n '2,12p' "$0"; exit 2 ;;
esac
