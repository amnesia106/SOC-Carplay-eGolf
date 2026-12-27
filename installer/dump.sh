#!/bin/sh
# Diagnostic action: copy read-only unit files to the SD card for offline analysis:
#   /ifs/lsd.jxe (if not already on SD), /mnt/app/eso/hmi/lsd/lsd.sh,
#   /dev/shmem/evsoc* files and directory listings.
set -u
PATH="/proc/boot:/bin:/usr/bin:/sbin:/usr/sbin:/mnt/app/armle/bin:/mnt/app/armle/usr/bin:/mnt/app/armle/sbin:/mnt/app/armle/usr/sbin:${PATH:-}"
export PATH

case "$0" in
    */*) SCRIPT_DIR=$(cd "${0%/*}" && pwd) ;;
    *)   SCRIPT_DIR=$(pwd) ;;
esac
SDVOL="${EVSOC_SD_VOL:-}"
if [ -z "$SDVOL" ]; then
    case "$SCRIPT_DIR" in
        */Custom/evsoc/installer) SDVOL="${SCRIPT_DIR%/Custom/evsoc/installer}" ;;
    esac
fi

if [ -z "$SDVOL" ] || [ ! -d "$SDVOL" ]; then
    echo "EVSOC_DUMP_FAIL=SD_NOT_FOUND"
    exit 1
fi
SRC="/ifs/lsd.jxe"
if [ ! -s "$SRC" ]; then
    echo "EVSOC_DUMP_FAIL=IFS_LSD_JXE_MISSING"
    exit 1
fi
DSTDIR="$SDVOL/Log/evsoc"
mkdir -p "$DSTDIR" || { echo "EVSOC_DUMP_FAIL=SD_MKDIR"; exit 1; }

# Boot JXE: only copy once (55.8 MB).
if [ ! -s "$DSTDIR/lsd.jxe" ]; then
    cp "$SRC" "$DSTDIR/lsd.jxe.evsoc-new" || { echo "EVSOC_DUMP_FAIL=SD_COPY"; exit 1; }
    mv "$DSTDIR/lsd.jxe.evsoc-new" "$DSTDIR/lsd.jxe" || { echo "EVSOC_DUMP_FAIL=SD_ACTIVATE"; exit 1; }
fi

# Small diagnostics.
LSD="/mnt/app/eso/hmi/lsd/lsd.sh"
if [ -f "$LSD" ]; then
    cp "$LSD" "$DSTDIR/lsd.sh.txt" 2>/dev/null && echo "copied: $LSD -> $DSTDIR/lsd.sh.txt"
else
    echo "missing: $LSD"
fi
for F in /dev/shmem/evsoc.live /dev/shmem/evsoc.live.tmp /dev/shmem/evsoc.log /dev/shmem/evsoc-feed.log; do
    if [ -f "$F" ]; then
        B=${F##*/}
        cp "$F" "$DSTDIR/$B.txt" 2>/dev/null && echo "copied: $F -> $DSTDIR/$B.txt"
    else
        echo "missing: $F"
    fi
done
ls -ln /dev/shmem > "$DSTDIR/shmem-list.txt" 2>&1 || true
ls -ln /mnt/app/evsoc > "$DSTDIR/evsoc-dir.txt" 2>&1 || true
sync

set -- $(ls -ln "$SRC" 2>/dev/null)
echo "source: /ifs/lsd.jxe size=$5"
set -- $(ls -ln "$DSTDIR/lsd.jxe" 2>/dev/null)
echo "copy:   $DSTDIR/lsd.jxe size=$5"
echo "EVSOC_DUMP_OK"
exit 0
