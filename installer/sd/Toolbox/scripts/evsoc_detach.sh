#!/bin/ksh
# MIB High Toolbox GEM entry: EV-status detach EvSocFeed from lsd.sh for a CarPlay Maps update (runs on RCC or MMX).
set -u
PATH="/proc/boot:/bin:/usr/bin:/sbin:/usr/sbin:${PATH:-}"
export PATH
ACTION=detach
if [ ! -s /ifs/lsd.jxe ]; then
    command -v on >/dev/null 2>&1 || { echo EVSOC_MISSING_on_RUN_FROM_MMX; exit 1; }
    for V in /fs/sda0 /fs/sdb0; do
        if [ -s "/net/mmx$V/Custom/evsoc/installer/gem-action.sh" ]; then
            exec on -f mmx /bin/ksh "$V/Custom/evsoc/installer/gem-action.sh" "$ACTION"
        fi
    done
    echo EVSOC_SD_NOT_FOUND
    exit 1
fi
for V in /fs/sda0 /fs/sdb0; do
    if [ -s "$V/Custom/evsoc/installer/gem-action.sh" ]; then
        exec /bin/ksh "$V/Custom/evsoc/installer/gem-action.sh" "$ACTION"
    fi
done
echo EVSOC_SD_NOT_FOUND
exit 1
