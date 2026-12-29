#!/bin/sh
# Host mock test for the MU1367 EV-status installer/uninstaller.
# Uses a fake root under out/installer-test; touches nothing outside this folder.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
HOOK=$(cd "$HERE/.." && pwd)
VERIFY="$HOOK/out/evsoc_verify"
WORK="$HOOK/out/installer-test"
rm -rf "$WORK"
mkdir -p "$WORK"

CHECKS=0
FAILS=0
pass() { CHECKS=$((CHECKS + 1)); echo "PASS $1"; }
fail() { CHECKS=$((CHECKS + 1)); FAILS=$((FAILS + 1)); echo "FAIL $1"; }
check() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1 (got '$2', want '$3')"; fi; }

[ -x "$VERIFY" ] || { echo "missing $VERIFY - run make test first" >&2; exit 1; }
[ -f "$HERE/payload/iap2.cfg" ] || { echo "missing installer/payload/iap2.cfg" >&2; exit 1; }

sha() { shasum -a 256 "$1" | awk '{print $1}'; }
size() { wc -c < "$1" | tr -d ' '; }

# ---- fixture payload -----------------------------------------------------
PAYLOAD="$WORK/payload"
mkdir -p "$PAYLOAD"
cp "$VERIFY" "$PAYLOAD/evsoc_verify"
printf 'dummy-hook-library-for-host-test\n' > "$PAYLOAD/libev_mu1367.so"
printf 'dummy-launcher-binary-for-host-test\n' > "$PAYLOAD/mm-ipod"
printf 'dummy-livefeed-jar-for-host-test\n' > "$PAYLOAD/EvSocFeed.jar"
printf 'dummy-ev-wireless-wlcpd-binary-for-host-test\n' > "$PAYLOAD/wlcpd"
cp "$HERE/payload/iap2.cfg" "$PAYLOAD/iap2.cfg"
cp "$HOOK/config/ev.conf.example" "$PAYLOAD/ev.conf"
chmod 755 "$PAYLOAD/evsoc_verify" "$PAYLOAD/libev_mu1367.so" "$PAYLOAD/mm-ipod" "$PAYLOAD/wlcpd"
chmod 644 "$PAYLOAD/EvSocFeed.jar"
( cd "$PAYLOAD" && shasum -a 256 libev_mu1367.so mm-ipod evsoc_verify wlcpd EvSocFeed.jar iap2.cfg ev.conf > SHA256SUMS ) || exit 1

# fixture stock wlcpd for the optional wireless path tests
printf 'fake-stock-wlcpd-v1.7.3-for-host-test\n' > "$WORK/wlcpd.stock.orig"
WLCPD_STOCK_SHA=$(sha "$WORK/wlcpd.stock.orig")
WLCPD_STOCK_SIZE=$(size "$WORK/wlcpd.stock.orig")
WLCPD_PAYLOAD_SHA=$(sha "$PAYLOAD/wlcpd")

# ---- fixture root --------------------------------------------------------
make_root() {
    root="$1"
    mkdir -p "$root/ifs" "$root/mnt/app/armle/usr/sbin" "$root/mnt/app/armle/lib/dll" "$root/mnt/system/etc/mm" "$root/mnt/app/eso/hmi/lsd"
    printf 'fake-mu1367-lsd-jxe\n' > "$root/ifs/lsd.jxe"
    printf '#!/bin/ksh\nBASE_DIR=/mnt/app/eso/hmi/lsd\nBOOTCLASSPATH="$BOOTCLASSPATH -Xbootclasspath/p:$BASE_DIR/lsd/jars/VCMenu.jar:/eso/hmi/lsd/jars/CarPlayMU1367Guidance.jar"\n$J9 -Xjcl:jcl.jar $BOOTCLASSPATH -jxe:lsd.jxe -foo\n' > "$root/mnt/app/eso/hmi/lsd/lsd.sh"
    printf 'fake-stock-mm-ipod-binary-40297-placeholder\n' > "$root/mnt/app/armle/usr/sbin/mm-ipod"
    printf 'fake-patcher-driver-0ca39135\n' > "$root/mnt/app/armle/lib/dll/ipod-drvr-iap2.so"
    printf 'fake-carplaymaps-iap2-cfg-0d412934\n' > "$root/mnt/system/etc/mm/iap2.cfg"
    FW_SHA=$(sha "$root/ifs/lsd.jxe")
    DRIVER_SHA=$(sha "$root/mnt/app/armle/lib/dll/ipod-drvr-iap2.so")
    CFG_SHA=$(sha "$root/mnt/system/etc/mm/iap2.cfg")
    STOCK_SHA=$(sha "$root/mnt/app/armle/usr/sbin/mm-ipod")
    STOCK_SIZE=$(size "$root/mnt/app/armle/usr/sbin/mm-ipod")
}

FAKE_SD="$WORK/sd"
run_install() {
    EVSOC_PAYLOAD="${2:-$PAYLOAD}" EVSOC_TEST_ROOT="$1" EVSOC_SD_VOL="${3-$FAKE_SD}" \
    EVSOC_TEST_FW_SHA="$FW_SHA" EVSOC_TEST_DRIVER_SHA="$DRIVER_SHA" \
    EVSOC_TEST_CFG_SHA="$CFG_SHA" EVSOC_TEST_STOCK_SHA="$STOCK_SHA" \
    EVSOC_TEST_STOCK_SIZE="$STOCK_SIZE" EVSOC_VERIFY_BIN="$VERIFY" \
    EVSOC_TEST_WLCPD_STOCK_SHA="$WLCPD_STOCK_SHA" EVSOC_TEST_WLCPD_STOCK_SIZE="$WLCPD_STOCK_SIZE" \
    sh "$HERE/install.sh" 2>&1
}

run_uninstall() {
    EVSOC_TEST_ROOT="$1" EVSOC_SD_VOL="${2-$FAKE_SD}" EVSOC_TEST_STOCK_SHA="$STOCK_SHA" \
    EVSOC_TEST_STOCK_SIZE="$STOCK_SIZE" EVSOC_VERIFY_BIN="$VERIFY" \
    EVSOC_TEST_WLCPD_STOCK_SHA="$WLCPD_STOCK_SHA" EVSOC_TEST_WLCPD_STOCK_SIZE="$WLCPD_STOCK_SIZE" \
    sh "$HERE/uninstall.sh" 2>&1
}

run_status() {
    EVSOC_TEST_ROOT="$1" EVSOC_TEST_STOCK_SHA="$STOCK_SHA" \
    EVSOC_TEST_DRIVER_SHA="$DRIVER_SHA" EVSOC_TEST_CFG_SHA="$CFG_SHA" \
    EVSOC_TEST_WLCPD_STOCK_SHA="$WLCPD_STOCK_SHA" \
    EVSOC_VERIFY_BIN="$VERIFY" sh "$HERE/status.sh" 2>&1
}

run_detach() {
    EVSOC_TEST_ROOT="$1" EVSOC_TEST_STOCK_SHA="$STOCK_SHA" \
    EVSOC_TEST_DRIVER_SHA="$DRIVER_SHA" EVSOC_TEST_CFG_SHA="$CFG_SHA" \
    EVSOC_TEST_WLCPD_STOCK_SHA="$WLCPD_STOCK_SHA" EVSOC_TEST_WLCPD_STOCK_SIZE="$WLCPD_STOCK_SIZE" \
    EVSOC_VERIFY_BIN="$VERIFY" sh "$HERE/detach.sh" 2>&1
}

# ==== test 1: fresh install, reinstall/update, status, uninstall ==========
R1="$WORK/root1"
SD1="$WORK/sd1"
mkdir -p "$SD1"
make_root "$R1"
cp "$R1/mnt/app/armle/usr/sbin/mm-ipod" "$WORK/stock.orig"
cp "$R1/mnt/system/etc/mm/iap2.cfg" "$WORK/syscfg.orig"
cp "$R1/mnt/app/armle/lib/dll/ipod-drvr-iap2.so" "$WORK/driver.orig"
cp "$R1/mnt/app/eso/hmi/lsd/lsd.sh" "$WORK/lsd.orig"
BASE1="$R1/mnt/app/evsoc"
LSD1="$R1/mnt/app/eso/hmi/lsd/lsd.sh"
MM1="$R1/mnt/app/armle/usr/sbin/mm-ipod"

out=$(run_install "$R1" "$PAYLOAD" "$SD1"); rc=$?
check "fresh install exit 0" "$rc" "0"
echo "$out" | grep -q 'EVSOC_INSTALL_OK' && pass "fresh install reports EVSOC_INSTALL_OK" || fail "fresh install output: $out"
echo "$out" | grep -q 'install mode: fresh' && pass "fresh install detected stock mm-ipod" || fail "fresh mode line missing"
check "active mm-ipod is launcher" "$(sha "$MM1")" "$(sha "$PAYLOAD/mm-ipod")"
check "backup is original stock" "$(sha "$BASE1/backup/mm-ipod.stock")" "$(sha "$WORK/stock.orig")"
[ -x "$BASE1/backup/mm-ipod.stock" ] && pass "backup mm-ipod is executable (launcher can exec it)" || fail "backup mm-ipod is not executable"
[ -x "$MM1" ] && pass "installed launcher is executable" || fail "installed launcher is not executable"
[ -x "$BASE1/evsoc_verify" ] && pass "installed evsoc_verify is executable" || fail "installed evsoc_verify is not executable"
echo "$out" | grep -q 'off-device backup:' && pass "install reports off-device SD backup" || fail "SD backup line missing: $out"
check "off-device SD backup is original stock" "$(sha "$SD1/Log/evsoc/mm-ipod.stock.backup" 2>/dev/null)" "$(sha "$WORK/stock.orig")"
check "installed hook matches payload" "$(sha "$BASE1/libev_mu1367.so")" "$(sha "$PAYLOAD/libev_mu1367.so")"
check "installed iap2.cfg matches payload" "$(sha "$BASE1/iap2.cfg")" "$(sha "$PAYLOAD/iap2.cfg")"
check "installed ev.conf matches payload" "$(sha "$BASE1/ev.conf")" "$(sha "$PAYLOAD/ev.conf")"
check "installed EvSocFeed.jar matches payload" "$(sha "$BASE1/EvSocFeed.jar")" "$(sha "$PAYLOAD/EvSocFeed.jar")"
check "lsd.sh backup is original" "$(sha "$BASE1/backup/lsd.sh.orig")" "$(sha "$WORK/lsd.orig")"
check "lsd.sh token count is 1" "$(awk 'index($0,"/mnt/app/evsoc/EvSocFeed.jar:")>0{n++} END{print n+0}' "$LSD1")" "1"
awk '/^BOOTCLASSPATH="/ && index($0, "-Xbootclasspath/p:/mnt/app/evsoc/EvSocFeed.jar:") > 0 {ok=1} END{exit !ok}' "$LSD1" && pass "lsd.sh token inside BOOTCLASSPATH prepend line" || fail "lsd.sh token in wrong line"
sh -n "$LSD1" && pass "patched lsd.sh syntax OK" || fail "patched lsd.sh syntax error"
check "lsd.sh still has launch line" "$(awk '/^\$J9 .*\$BOOTCLASSPATH .*-jxe/{n++} END{print n+0}' "$LSD1")" "1"
check "system iap2.cfg untouched" "$(sha "$R1/mnt/system/etc/mm/iap2.cfg")" "$(sha "$WORK/syscfg.orig")"
check "driver untouched" "$(sha "$R1/mnt/app/armle/lib/dll/ipod-drvr-iap2.so")" "$(sha "$WORK/driver.orig")"
check "state=installed" "$(cat "$BASE1/state" 2>/dev/null)" "installed"
[ -e "$BASE1/libev_mu1367.so.evsoc-new" ] && fail "leftover staging file" || pass "no staging leftovers"
[ -e "$R1/mnt/app/armle/usr/sbin/.mm-ipod.evsoc-new" ] && fail "leftover launcher staging" || pass "no launcher staging leftover"

out=$(run_install "$R1" "$PAYLOAD" "$SD1"); rc=$?
check "reinstall/update exit 0" "$rc" "0"
echo "$out" | grep -q 'install mode: update' && pass "update path uses verified backup" || fail "update mode line missing: $out"
check "backup unchanged after update" "$(sha "$BASE1/backup/mm-ipod.stock")" "$(sha "$WORK/stock.orig")"
check "lsd.sh token still 1 after reinstall" "$(awk 'index($0,"/mnt/app/evsoc/EvSocFeed.jar:")>0{n++} END{print n+0}' "$LSD1")" "1"
check "lsd.sh backup unchanged after reinstall" "$(sha "$BASE1/backup/lsd.sh.orig")" "$(sha "$WORK/lsd.orig")"

out=$(run_status "$R1"); rc=$?
check "status exit 0" "$rc" "0"
echo "$out" | grep -q 'backup mm-ipod: OK' && pass "status: backup OK" || fail "status backup line: $out"
echo "$out" | grep -q 'carplay driver: OK' && pass "status: driver OK" || fail "status driver line: $out"
echo "$out" | grep -q 'system iap2.cfg: OK' && pass "status: system cfg OK" || fail "status cfg line: $out"

out=$(run_uninstall "$R1" "$SD1"); rc=$?
check "uninstall exit 0" "$rc" "0"
echo "$out" | grep -q 'EVSOC_UNINSTALL_OK' && pass "uninstall reports EVSOC_UNINSTALL_OK" || fail "uninstall output: $out"
check "stock mm-ipod restored" "$(sha "$MM1")" "$(sha "$WORK/stock.orig")"
check "lsd.sh restored to original" "$(sha "$LSD1")" "$(sha "$WORK/lsd.orig")"
check "lsd.sh token removed" "$(awk 'index($0,"/mnt/app/evsoc/EvSocFeed.jar:")>0{n++} END{print n+0}' "$LSD1")" "0"
[ -d "$BASE1" ] && fail "evsoc dir still present" || pass "evsoc dir removed"
check "system iap2.cfg still untouched" "$(sha "$R1/mnt/system/etc/mm/iap2.cfg")" "$(sha "$WORK/syscfg.orig")"
out=$(run_uninstall "$R1" "$SD1"); rc=$?
check "second uninstall exit 0" "$rc" "0"
echo "$out" | grep -q 'EVSOC_UNINSTALL_NOTHING_TO_DO' && pass "second uninstall is a no-op" || fail "second uninstall: $out"

# ==== test 2: wrong driver is refused before any change ===================
R2="$WORK/root2"
make_root "$R2"
printf 'other-driver\n' > "$R2/mnt/app/armle/lib/dll/ipod-drvr-iap2.so"
cp "$R2/mnt/app/armle/usr/sbin/mm-ipod" "$WORK/stock2.orig"
out=$(run_install "$R2"); rc=$?
check "wrong driver refused" "$rc" "1"
echo "$out" | grep -q 'CARPLAY_MAPS_DRIVER_0CA39135_REQUIRED' && pass "wrong driver reason reported" || fail "wrong driver output: $out"
check "wrong driver: mm-ipod untouched" "$(sha "$R2/mnt/app/armle/usr/sbin/mm-ipod")" "$(sha "$WORK/stock2.orig")"
[ -e "$R2/mnt/app/evsoc" ] && fail "wrong driver: evsoc created" || pass "wrong driver: nothing installed"

# ==== test 3: non-stock mm-ipod is refused ================================
R3="$WORK/root3"
make_root "$R3"
printf 'some-other-mm-ipod-mod\n' > "$R3/mnt/app/armle/usr/sbin/mm-ipod"
cp "$R3/mnt/app/armle/usr/sbin/mm-ipod" "$WORK/other-mmipod.orig"
out=$(run_install "$R3"); rc=$?
check "non-stock mm-ipod refused" "$rc" "1"
echo "$out" | grep -q 'STOCK_MM_IPOD_HASH_MISMATCH' && pass "non-stock mm-ipod reason reported" || fail "non-stock output: $out"
check "non-stock mm-ipod untouched" "$(sha "$R3/mnt/app/armle/usr/sbin/mm-ipod")" "$(sha "$WORK/other-mmipod.orig")"
[ -e "$R3/mnt/app/evsoc" ] && fail "non-stock: evsoc created" || pass "non-stock: nothing installed"

# ==== test 4: tampered payload is refused =================================
R4="$WORK/root4"
make_root "$R4"
PAYLOAD2="$WORK/payload-tampered"
cp -R "$PAYLOAD" "$PAYLOAD2"
printf 'tampered=1\n' >> "$PAYLOAD2/ev.conf"
out=$(run_install "$R4" "$PAYLOAD2"); rc=$?
check "tampered payload refused" "$rc" "1"
echo "$out" | grep -q 'PAYLOAD_HASH_MISMATCH_ev.conf' && pass "tampered payload reason reported" || fail "tampered payload output: $out"
[ -e "$R4/mnt/app/evsoc" ] && fail "tampered: evsoc created" || pass "tampered: nothing installed"

# ==== test 5: uninstall refuses corrupted backup, SD backup rescues =======
R5="$WORK/root5"
SD5="$WORK/sd5"
mkdir -p "$SD5"
make_root "$R5"
out=$(run_install "$R5" "$PAYLOAD" "$SD5"); rc=$?
check "root5 install ok" "$rc" "0"
check "root5 off-device backup written" "$(sha "$SD5/Log/evsoc/mm-ipod.stock.backup" 2>/dev/null)" "$(sha "$WORK/stock.orig")"
printf 'corrupted-backup\n' > "$R5/mnt/app/evsoc/backup/mm-ipod.stock"
out=$(run_uninstall "$R5" ""); rc=$?
check "corrupted backup without SD backup refused" "$rc" "1"
echo "$out" | grep -q 'BACKUP_HASH_MISMATCH' && pass "corrupted backup reason reported" || fail "corrupted backup output: $out"
check "corrupted backup: active launcher still in place" "$(sha "$R5/mnt/app/armle/usr/sbin/mm-ipod")" "$(sha "$PAYLOAD/mm-ipod")"
[ -d "$R5/mnt/app/evsoc" ] && pass "corrupted backup: evsoc dir kept for recovery" || fail "corrupted backup: evsoc removed"
out=$(run_uninstall "$R5" "$SD5"); rc=$?
check "corrupted backup rescued via SD backup" "$rc" "0"
echo "$out" | grep -q 'using off-device SD backup' && pass "SD backup fallback reported" || fail "SD fallback output: $out"
check "SD backup restored stock mm-ipod" "$(sha "$R5/mnt/app/armle/usr/sbin/mm-ipod")" "$(sha "$WORK/stock.orig")"
[ -d "$R5/mnt/app/evsoc" ] && fail "SD fallback: evsoc dir still present" || pass "SD fallback: evsoc dir removed"

# ==== test 6: failed update preflight leaves existing install intact ======
R6="$WORK/root6"
make_root "$R6"
out=$(run_install "$R6"); rc=$?
check "root6 install ok" "$rc" "0"
printf 'other-driver-after-install\n' > "$R6/mnt/app/armle/lib/dll/ipod-drvr-iap2.so"
out=$(run_install "$R6"); rc=$?
check "update with changed driver refused" "$rc" "1"
echo "$out" | grep -q 'CARPLAY_MAPS_DRIVER_0CA39135_REQUIRED' && pass "update refusal reason reported" || fail "update refusal output: $out"
check "existing evsoc dir kept after preflight failure" "$(cat "$R6/mnt/app/evsoc/state" 2>/dev/null)" "installed"
check "existing launcher kept after preflight failure" "$(sha "$R6/mnt/app/armle/usr/sbin/mm-ipod")" "$(sha "$PAYLOAD/mm-ipod")"
check "existing backup kept after preflight failure" "$(sha "$R6/mnt/app/evsoc/backup/mm-ipod.stock")" "$(sha "$WORK/stock.orig")"

# ==== test 7: unsupported lsd.sh layout is refused before changes =========
R7="$WORK/root7"
make_root "$R7"
printf '#!/bin/ksh\n# no BOOTCLASSPATH prepend line here\n$J9 -jxe:lsd.jxe\n' > "$R7/mnt/app/eso/hmi/lsd/lsd.sh"
cp "$R7/mnt/app/armle/usr/sbin/mm-ipod" "$WORK/stock7.orig"
cp "$R7/mnt/app/eso/hmi/lsd/lsd.sh" "$WORK/lsd7.orig"
out=$(run_install "$R7"); rc=$?
check "unsupported lsd.sh layout refused" "$rc" "1"
echo "$out" | grep -q 'LSD_SH_LAYOUT_UNSUPPORTED' && pass "lsd layout reason reported" || fail "lsd layout output: $out"
check "bad lsd layout: lsd.sh untouched" "$(sha "$R7/mnt/app/eso/hmi/lsd/lsd.sh")" "$(sha "$WORK/lsd7.orig")"
check "bad lsd layout: mm-ipod untouched" "$(sha "$R7/mnt/app/armle/usr/sbin/mm-ipod")" "$(sha "$WORK/stock7.orig")"
[ -e "$R7/mnt/app/evsoc" ] && fail "bad lsd layout: evsoc created" || pass "bad lsd layout: nothing installed"

# ==== test 8: detach before CarPlay Maps update, reattach afterwards =======
R8="$WORK/root8"
make_root "$R8"
cp "$R8/mnt/app/eso/hmi/lsd/lsd.sh" "$WORK/lsd8.orig"
BASE8="$R8/mnt/app/evsoc"
LSD8="$R8/mnt/app/eso/hmi/lsd/lsd.sh"
MM8="$R8/mnt/app/armle/usr/sbin/mm-ipod"
OWR8="$R8/mnt/app/carplay-mu1367-openwl-s2"
out=$(run_install "$R8"); rc=$?
check "root8 install ok" "$rc" "0"
mkdir -p "$OWR8"
cat > "$OWR8/control.sh" <<'EOS'
#!/bin/ksh
 k19) echo "$M/mnt/app/eso/hmi/lsd/lsd.sh";;
EOS
printf 'k19 %s\n' "$(sha "$WORK/lsd8.orig")" > "$OWR8/installed.index"
out=$(run_detach "$R8"); rc=$?
check "detach exit 0" "$rc" "0"
echo "$out" | grep -q 'EVSOC_DETACH_OK' && pass "detach reports EVSOC_DETACH_OK" || fail "detach output: $out"
echo "$out" | grep -q 'receipt check: detached lsd.sh matches' && pass "detach verifies CarPlay Maps installed receipt" || fail "detach receipt line missing: $out"
check "detach removes EvSocFeed token" "$(awk 'index($0,"/mnt/app/evsoc/EvSocFeed.jar:")>0{n++} END{print n+0}' "$LSD8")" "0"
check "detached lsd.sh equals pre-update originals" "$(sha "$LSD8")" "$(sha "$WORK/lsd8.orig")"
check "detach keeps mm-ipod launcher" "$(sha "$MM8")" "$(sha "$PAYLOAD/mm-ipod")"
check "detach keeps evsoc install" "$(cat "$BASE8/state" 2>/dev/null)" "installed"
[ -e "$LSD8.evsoc-new" ] && fail "detach leftover staging" || pass "no detach staging leftover"
out=$(run_detach "$R8"); rc=$?
check "second detach exit 0" "$rc" "0"
echo "$out" | grep -q 'EVSOC_DETACH_NOTHING_TO_DO' && pass "second detach is a no-op" || fail "second detach output: $out"
out=$(run_status "$R8"); rc=$?
echo "$out" | grep -q 'lsd.sh live feed: DETACHED' && pass "status reports DETACHED" || fail "status detached line missing: $out"

# simulate the CarPlay Maps v1.7.3 update replacing lsd.sh (tokenless OPENWL layout)
cat > "$WORK/lsd8.v173base" <<'EOF'
#!/bin/ksh
BASE_DIR=/mnt/app/eso/hmi/lsd
# OPENWL_BEGIN wireless CarPlay HMI package, every start while the layer is on (ENABLED); removed by its uninstall
OPENWL=
OWP=/mnt/persist/wlcp
OWJ=$BASE_DIR/lsd/jars/pmcp-wl-f5ae0688.jar
OWG=$BASE_DIR/lsd/jars/CarPlayMU1367Guidance-53674a91.jar
OWA=$BASE_DIR/lsd/jars/CarPlayMU1367Audio-a01467e3.jar
OWT=$BASE_DIR/lsd/jars/UITuningWireless-3671a0d9.jar
if [ "${RUN_MODE:-}" != "swdl" ] && [ -e $OWP/ENABLED ] && [ -r "$OWJ" ] && [ -r "$OWG" ] && [ -r "$OWA" ] && [ -r "$OWT" ]; then
 OPENWL="$OWJ:$OWG:$OWA:$OWT:"
fi
( echo "hmi=${OPENWL:-off}" > /ramdisk/openwl-hmi ) 2>/dev/null
BOOTCLASSPATH="$BOOTCLASSPATH -Xbootclasspath/p:${OPENWL}$BASE_DIR/lsd/jars/CarPlayMU1367Guidance.jar:$BASE_DIR/lsd/jars/CarPlayMU1367Audio.jar:$BASE_DIR/lsd/jars/CarPlayMU1367NavIgnore.jar"
# OPENWL_END
$J9 $VMOPTIONS $BOOTCLASSPATH -jxe $HMI_JXE &
EOF
cp "$WORK/lsd8.v173base" "$LSD8"
out=$(run_install "$R8"); rc=$?
check "reattach after CarPlay update exit 0" "$rc" "0"
echo "$out" | grep -q 'install mode: update' && pass "reattach uses update path" || fail "reattach mode missing: $out"
check "reattach adds EvSocFeed token" "$(awk 'index($0,"/mnt/app/evsoc/EvSocFeed.jar:")>0{n++} END{print n+0}' "$LSD8")" "1"
awk '/^BOOTCLASSPATH="/ && index($0, "-Xbootclasspath/p:/mnt/app/evsoc/EvSocFeed.jar:${OPENWL}") > 0 {ok=1} END{exit !ok}' "$LSD8" && pass "reattach places token before OPENWL in prepend line" || fail "reattach token placement wrong"
check "lsd.sh backup refreshed to new CarPlay version" "$(sha "$BASE8/backup/lsd.sh.orig")" "$(sha "$WORK/lsd8.v173base")"
check "mm-ipod backup still stock after reattach" "$(sha "$BASE8/backup/mm-ipod.stock")" "$(sha "$WORK/stock.orig")"
[ -e "$BASE8/backup/lsd.sh.pre-install" ] && fail "pre-install snapshot leftover" || pass "no pre-install lsd.sh snapshot leftover"
out=$(run_status "$R8"); rc=$?
echo "$out" | grep -q 'lsd.sh live feed: ACTIVE' && pass "status reports ACTIVE after reattach" || fail "status active line missing: $out"
printf 'k19 %s\n' "$(sha "$WORK/lsd8.v173base")" > "$OWR8/installed.index"
out=$(run_detach "$R8"); rc=$?
check "detach against new v1.7.3 receipt exit 0" "$rc" "0"
check "detached lsd.sh equals new CarPlay base" "$(sha "$LSD8")" "$(sha "$WORK/lsd8.v173base")"

# ==== test 9: detach refuses a mismatching CarPlay receipt, unchanged ====
R9="$WORK/root9"
make_root "$R9"
out=$(run_install "$R9"); rc=$?
check "root9 install ok" "$rc" "0"
LSD9="$R9/mnt/app/eso/hmi/lsd/lsd.sh"
MM9="$R9/mnt/app/armle/usr/sbin/mm-ipod"
OWR9="$R9/mnt/app/carplay-mu1367-openwl-s2"
mkdir -p "$OWR9"
cp "$OWR8/control.sh" "$OWR9/control.sh"
printf 'k19 %s\n' "$(printf 'wrong-lsd-receipt\n' | shasum -a 256 | awk '{print $1}')" > "$OWR9/installed.index"
cp "$LSD9" "$WORK/lsd9.before"
out=$(run_detach "$R9"); rc=$?
check "detach with wrong receipt refused" "$rc" "1"
echo "$out" | grep -q 'EVSOC_DETACH_FAIL=CARPLAY_RECEIPT_MISMATCH' && pass "detach mismatch reason reported" || fail "detach mismatch output: $out"
check "detach mismatch: lsd.sh untouched" "$(sha "$LSD9")" "$(sha "$WORK/lsd9.before")"
check "detach mismatch: mm-ipod launcher kept" "$(sha "$MM9")" "$(sha "$PAYLOAD/mm-ipod")"
[ -e "$LSD9.evsoc-new" ] && fail "detach mismatch leftover staging" || pass "detach mismatch: no staging leftover"

# ==== test 10: detach refuses broken lsd.sh layout =========================
R10="$WORK/root10"
make_root "$R10"
out=$(run_install "$R10"); rc=$?
check "root10 install ok" "$rc" "0"
LSD10="$R10/mnt/app/eso/hmi/lsd/lsd.sh"
printf '#!/bin/ksh\n# no BOOTCLASSPATH prepend line\n$J9 -jxe:lsd.jxe &\n' > "$LSD10"
cp "$LSD10" "$WORK/lsd10.before"
out=$(run_detach "$R10"); rc=$?
check "detach broken lsd.sh refused" "$rc" "1"
echo "$out" | grep -q 'EVSOC_DETACH_FAIL=LSD_SH_LAYOUT_UNSUPPORTED' && pass "detach broken layout reason reported" || fail "detach broken layout output: $out"
check "detach broken layout: lsd.sh untouched" "$(sha "$LSD10")" "$(sha "$WORK/lsd10.before")"

# ==== test 11: wireless wlcpd install, detach, reattach, uninstall ========
R11="$WORK/root11"
SD11="$WORK/sd11"
mkdir -p "$SD11"
make_root "$R11"
mkdir -p "$R11/mnt/app/wlcp/bt"
cp "$WORK/wlcpd.stock.orig" "$R11/mnt/app/wlcp/bt/wlcpd"
cp "$R11/mnt/app/eso/hmi/lsd/lsd.sh" "$WORK/lsd11.orig"
cp "$R11/mnt/app/armle/usr/sbin/mm-ipod" "$WORK/stock11.orig"
BASE11="$R11/mnt/app/evsoc"
LSD11="$R11/mnt/app/eso/hmi/lsd/lsd.sh"
WL11="$R11/mnt/app/wlcp/bt/wlcpd"
MM11="$R11/mnt/app/armle/usr/sbin/mm-ipod"
OWR11="$R11/mnt/app/carplay-mu1367-openwl-s2"
mkdir -p "$OWR11"
cat > "$OWR11/control.sh" <<'EOS'
#!/bin/ksh
 k08) echo "$M/mnt/app/wlcp/bt/wlcpd";;
 k19) echo "$M/mnt/app/eso/hmi/lsd/lsd.sh";;
EOS
{
    printf 'k08 %s\n' "$WLCPD_STOCK_SHA"
    printf 'k19 %s\n' "$(sha "$WORK/lsd11.orig")"
} > "$OWR11/installed.index"
out=$(run_install "$R11" "$PAYLOAD" "$SD11"); rc=$?
check "root11 wireless install exit 0" "$rc" "0"
echo "$out" | grep -q 'wireless path: CarPlay Maps v1.7.3 stock wlcpd detected' && pass "wireless stock wlcpd detected" || fail "wireless detect output: $out"
echo "$out" | grep -q 'wireless EV: installed' && pass "wireless EV wlcpd installed" || fail "wireless install line missing: $out"
check "active wlcpd is EV payload" "$(sha "$WL11")" "$WLCPD_PAYLOAD_SHA"
check "in-car wlcpd backup is stock" "$(sha "$BASE11/backup/wlcpd.stock")" "$WLCPD_STOCK_SHA"
check "SD wlcpd backup is stock" "$(sha "$SD11/Log/evsoc/wlcpd.stock.backup" 2>/dev/null)" "$WLCPD_STOCK_SHA"
check "wireless install lsd token 1" "$(awk 'index($0,"/mnt/app/evsoc/EvSocFeed.jar:")>0{n++} END{print n+0}' "$LSD11")" "1"
out=$(run_status "$R11"); rc=$?
echo "$out" | grep -q 'wireless wlcpd: EV-PATCHED' && pass "status: wireless wlcpd EV-PATCHED" || fail "status wlcpd line missing: $out"
echo "$out" | grep -q 'backup wlcpd: OK' && pass "status: wlcpd backup OK" || fail "status wlcpd backup missing: $out"
# simulate an update from an older EV wlcpd build (marker records the old hash)
printf 'older-ev-wlcpd-build\n' > "$WL11"
printf '%s\n' "$(sha "$WL11")" > "$BASE11/wlcpd.ev"
out=$(run_install "$R11" "$PAYLOAD" "$SD11"); rc=$?
check "EV wlcpd upgrade exit 0" "$rc" "0"
echo "$out" | grep -q 'EV wlcpd already active (update)' && pass "older EV wlcpd detected via marker" || fail "EV wlcpd upgrade output: $out"
check "EV wlcpd upgrade replaces binary" "$(sha "$WL11")" "$WLCPD_PAYLOAD_SHA"
check "EV wlcpd upgrade updates marker" "$(cat "$BASE11/wlcpd.ev" 2>/dev/null)" "$WLCPD_PAYLOAD_SHA"
check "EV wlcpd upgrade keeps stock backup" "$(sha "$BASE11/backup/wlcpd.stock")" "$WLCPD_STOCK_SHA"
out=$(run_detach "$R11"); rc=$?
check "wireless detach exit 0" "$rc" "0"
echo "$out" | grep -q 'wireless: stock wlcpd restored' && pass "detach restores stock wlcpd" || fail "detach wlcpd output: $out"
echo "$out" | grep -q 'receipt check: restored wlcpd matches' && pass "detach checks wlcpd receipt" || fail "detach wlcpd receipt line missing: $out"
check "detached active wlcpd is stock" "$(sha "$WL11")" "$WLCPD_STOCK_SHA"
check "detached lsd equals orig" "$(sha "$LSD11")" "$(sha "$WORK/lsd11.orig")"
check "detach keeps evsoc state" "$(cat "$BASE11/state" 2>/dev/null)" "installed"
out=$(run_detach "$R11"); rc=$?
check "second wireless detach exit 0" "$rc" "0"
echo "$out" | grep -q 'EVSOC_DETACH_NOTHING_TO_DO' && pass "second wireless detach is a no-op" || fail "second detach output: $out"
# simulate CarPlay Maps v1.7.3 update replacing lsd.sh, then reattach
cp "$WORK/lsd8.v173base" "$LSD11"
out=$(run_install "$R11" "$PAYLOAD" "$SD11"); rc=$?
check "wireless reattach exit 0" "$rc" "0"
echo "$out" | grep -q 'wireless EV: installed' && pass "reattach reinstalls EV wlcpd" || fail "reattach wlcpd line missing: $out"
check "reattach active wlcpd is EV payload" "$(sha "$WL11")" "$WLCPD_PAYLOAD_SHA"
check "reattach keeps stock wlcpd backup" "$(sha "$BASE11/backup/wlcpd.stock")" "$WLCPD_STOCK_SHA"
out=$(run_uninstall "$R11" "$SD11"); rc=$?
check "wireless uninstall exit 0" "$rc" "0"
echo "$out" | grep -q 'wireless wlcpd restored to stock' && pass "uninstall restores stock wlcpd" || fail "uninstall wlcpd output: $out"
check "uninstall active wlcpd is stock" "$(sha "$WL11")" "$WLCPD_STOCK_SHA"
check "uninstall stock mm-ipod restored (wireless)" "$(sha "$MM11")" "$(sha "$WORK/stock11.orig")"
[ -d "$BASE11" ] && fail "wireless uninstall: evsoc dir still present" || pass "wireless uninstall removes evsoc dir"

# ==== test 12: unknown wlcpd is preserved and wireless support skipped =====
R12="$WORK/root12"
make_root "$R12"
mkdir -p "$R12/mnt/app/wlcp/bt"
printf 'some-other-wlcpd-version\n' > "$R12/mnt/app/wlcp/bt/wlcpd"
cp "$R12/mnt/app/wlcp/bt/wlcpd" "$WORK/wlcpd12.orig"
LSD12="$R12/mnt/app/eso/hmi/lsd/lsd.sh"
out=$(run_install "$R12"); rc=$?
check "unknown wlcpd install exit 0" "$rc" "0"
echo "$out" | grep -q 'wireless EV support skipped' && pass "unknown wlcpd skipped with warning" || fail "unknown wlcpd output: $out"
check "unknown wlcpd left untouched" "$(sha "$R12/mnt/app/wlcp/bt/wlcpd")" "$(sha "$WORK/wlcpd12.orig")"
check "unknown wlcpd still installs cable hook" "$(awk 'index($0,"/mnt/app/evsoc/EvSocFeed.jar:")>0{n++} END{print n+0}' "$LSD12")" "1"
out=$(run_uninstall "$R12"); rc=$?
check "unknown wlcpd uninstall exit 0" "$rc" "0"
check "unknown wlcpd untouched after uninstall" "$(sha "$R12/mnt/app/wlcp/bt/wlcpd")" "$(sha "$WORK/wlcpd12.orig")"

grep -q 'mount -uw /mnt/app' "$HERE/detach.sh" && pass "detach remounts /mnt/app writable" || fail "detach misses mount -uw /mnt/app"
grep -q 'mount -ur /mnt/app' "$HERE/detach.sh" && pass "detach remounts /mnt/app read-only again" || fail "detach misses mount -ur /mnt/app"

echo "=== installer host test: $CHECKS checks, $FAILS failed ==="
if [ "$FAILS" = 0 ]; then echo "RESULT: PASS"; exit 0; else echo "RESULT: FAIL"; exit 1; fi
