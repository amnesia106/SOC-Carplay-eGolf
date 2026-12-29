#!/bin/sh
# Stage the complete SD-card tree for the EV-status package in installer/sd/.
# Optional: copy it to a mounted MIB SD card (only adds files, refuses overwrites).
# Usage: prepare-sd.sh [--to /Volumes/SD]
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
HOOK=$(cd "$HERE/.." && pwd)
OUT="$HERE/sd"

for f in payload/install.sh; do :; done
for f in payload/libev_mu1367.so payload/mm-ipod payload/evsoc_verify payload/wlcpd payload/EvSocFeed.jar payload/iap2.cfg payload/ev.conf payload/SHA256SUMS; do
    [ -f "$HERE/$f" ] || { echo "missing $HERE/$f - run ./build-qnx.sh and ./installer/stage.sh first" >&2; exit 1; }
done

rm -rf "$OUT"
mkdir -p "$OUT/Custom/evsoc/installer/payload" "$OUT/Toolbox/GEM" "$OUT/Toolbox/scripts"

cp "$HERE/install.sh" "$HERE/uninstall.sh" "$HERE/detach.sh" "$HERE/status.sh" "$HERE/dump.sh" "$HERE/gem-action.sh" "$OUT/Custom/evsoc/installer/"
chmod 755 "$OUT/Custom/evsoc/installer/install.sh" "$OUT/Custom/evsoc/installer/uninstall.sh" "$OUT/Custom/evsoc/installer/detach.sh" \
          "$OUT/Custom/evsoc/installer/status.sh" "$OUT/Custom/evsoc/installer/dump.sh" "$OUT/Custom/evsoc/installer/gem-action.sh"
cp "$HERE/payload/libev_mu1367.so" "$HERE/payload/mm-ipod" "$HERE/payload/evsoc_verify" "$HERE/payload/wlcpd" \
   "$HERE/payload/EvSocFeed.jar" "$HERE/payload/iap2.cfg" "$HERE/payload/ev.conf" "$HERE/payload/SHA256SUMS" \
   "$OUT/Custom/evsoc/installer/payload/"

cp "$HERE/gem/evsoc.esd" "$OUT/Toolbox/GEM/"
cp "$HERE/gem/evsoc_install.sh" "$HERE/gem/evsoc_uninstall.sh" "$HERE/gem/evsoc_detach.sh" "$HERE/gem/evsoc_status.sh" "$HERE/gem/evsoc_dump.sh" "$OUT/Toolbox/scripts/"
chmod 755 "$OUT/Toolbox/scripts/evsoc_install.sh" "$OUT/Toolbox/scripts/evsoc_uninstall.sh" "$OUT/Toolbox/scripts/evsoc_detach.sh" "$OUT/Toolbox/scripts/evsoc_status.sh" "$OUT/Toolbox/scripts/evsoc_dump.sh"

if [ "${1:-}" = "--to" ]; then
    SD="${2:-}"
    if [ -z "$SD" ] || [ ! -d "$SD/Custom" ] || [ ! -d "$SD/Toolbox" ]; then
        echo "not a MIB SD card root: '$SD'" >&2
        exit 1
    fi
    # The staged tree contains only EV-status files (Custom/evsoc/*, Toolbox/GEM/evsoc.esd,
    # Toolbox/scripts/evsoc_*.sh). They are ours and may be updated in place; nothing
    # from CarPlay Maps or other Toolbox files is touched.
    ( cd "$OUT" && find . -type f | sed 's|^\./||' ) | while IFS= read -r rel; do
        mkdir -p "$SD/$(dirname "$rel")"
        cp "$OUT/$rel" "$SD/$rel"
    done
    echo "copied EV-status SD tree to $SD"
fi

echo "staged $OUT:"
( cd "$OUT" && find . -type f | sort )
