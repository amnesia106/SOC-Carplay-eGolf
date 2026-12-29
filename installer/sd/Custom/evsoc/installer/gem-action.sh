#!/bin/sh
# Runs on MMX (invoked by the GEM wrapper via `on -f mmx`).
# Finds the EV-status package on /fs/sda0 or /fs/sdb0, runs install|uninstall|status|detach|dump,
# writes the output to $SD/Log/evsoc/<action>-<timestamp>.log and prints it.
set -u
PATH="/proc/boot:/bin:/usr/bin:/sbin:/usr/sbin:/mnt/app/armle/bin:/mnt/app/armle/usr/bin:/mnt/app/armle/sbin:/mnt/app/armle/usr/sbin:${PATH:-}"
export PATH
ACTION="${1:-status}"
case "$ACTION" in
    install|uninstall|status|detach|dump) ;;
    *) echo "EVSOC_BAD_ACTION=$ACTION"; exit 2 ;;
esac

P=""
SDVOL=""
for V in /fs/sda0 /fs/sdb0; do
    if [ -s "$V/Custom/evsoc/installer/install.sh" ]; then
        P="$V/Custom/evsoc/installer"
        SDVOL="$V"
        break
    fi
done
if [ -z "$P" ]; then
    echo "EVSOC_SD_NOT_FOUND_ON_MMX"
    exit 1
fi

mount -uw "$SDVOL" >/dev/null 2>&1 || true
LOGDIR="$SDVOL/Log/evsoc"
mkdir -p "$LOGDIR" 2>/dev/null || LOGDIR=""
STAMP=$(date +%Y%m%d-%H%M%S 2>/dev/null) || STAMP=""
[ -n "$STAMP" ] || STAMP="nodate-$$"
LOG=""
[ -n "$LOGDIR" ] && LOG="$LOGDIR/${ACTION}-${STAMP}.log"

if [ -n "$LOG" ]; then
    EVSOC_SD_VOL="$SDVOL" /bin/ksh "$P/${ACTION}.sh" > "$LOG" 2>&1
    rc=$?
    cat "$LOG"
    cp "$LOG" "$LOGDIR/latest-${ACTION}.log" 2>/dev/null || true
    sync
else
    EVSOC_SD_VOL="$SDVOL" /bin/ksh "$P/${ACTION}.sh"
    rc=$?
fi
echo "EVSOC_GEM_ACTION=$ACTION EXIT=$rc LOG=${LOG:-none}"
exit $rc
