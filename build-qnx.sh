#!/bin/sh
# Cross-build libev_mu1367.so, the mm-ipod launcher and evsoc_verify for QNX 6.5 ARMv7.
# Needs Docker with the QNX toolchain image qnx65-armv7-toolchain:8.5
# (https://github.com/luka-dev/qnx65-armv7-toolchain, `qnx-run.sh build 8.5`).
# Builds twice and compares the hashes.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
IMAGE="${QNX_IMAGE:-qnx65-armv7-toolchain:8.5}"

if ! command -v docker >/dev/null 2>&1; then
    echo "docker not found. Install Docker/Colima first (see README)." >&2
    exit 1
fi
if ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
    echo "Missing Docker image $IMAGE." >&2
    echo "Build it from https://github.com/luka-dev/qnx65-armv7-toolchain :" >&2
    echo "  ./host-scripts/qnx-run.sh build 8.5" >&2
    exit 1
fi

rm -rf "$HERE/out/qnx"
for n in 1 2; do
    OUT="$HERE/out/qnx/build$n"
    mkdir -p "$OUT"
    docker run --rm --platform=linux/amd64 \
        -v "$HERE":/w:ro -v "$OUT":/out -w /w "$IMAGE" bash -c '
        set -eu
        export PATH=/opt/qnx650/host/linux/x86/usr/bin:$PATH
        export QNX_HOST=/opt/qnx650/host/linux/x86
        export QNX_TARGET=/opt/qnx650/target/qnx6
        C=arm-unknown-nto-qnx6.5.0eabi-gcc
        $C --version | head -1
        $C -std=c99 -O2 -Wall -Wextra -Werror -fPIC -shared -Isrc \
            src/evsoc_core.c src/evsoc_engine.c src/evsoc_live.c src/sha256.c src/evsoc_hook.c \
            -o /out/libev_mu1367.so -lc
        $C -std=c99 -O2 -Wall -Wextra -Werror -Isrc \
            src/evsoc_launcher.c src/sha256.c -o /out/mm-ipod
        $C -std=c99 -O2 -Wall -Wextra -Werror -Isrc \
            src/evsoc_verify.c src/sha256.c -o /out/evsoc_verify
        for f in libev_mu1367.so mm-ipod evsoc_verify; do
            echo "== $f"
            arm-unknown-nto-qnx6.5.0eabi-readelf -h /out/$f | grep -E "Class:|Machine:|Type:"
            arm-unknown-nto-qnx6.5.0eabi-readelf -d /out/$f | grep NEEDED || true
        done
    '
done

for f in libev_mu1367.so mm-ipod evsoc_verify; do
    if cmp -s "out/qnx/build1/$f" "out/qnx/build2/$f"; then
        echo "REPRODUCIBLE $f"
    else
        echo "NON-REPRODUCIBLE $f" >&2
        exit 1
    fi
done

cp out/qnx/build1/libev_mu1367.so out/qnx/build1/mm-ipod out/qnx/build1/evsoc_verify out/qnx/
( cd "$HERE" && shasum -a 256 out/qnx/libev_mu1367.so out/qnx/mm-ipod out/qnx/evsoc_verify | tee out/qnx/sha256.txt )
