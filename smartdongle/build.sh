#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Build evident.so + host tests. Needs a Python with the `ziglang` package
# (python -m ziglang cc), e.g. PYTHON=/path/to/venv/bin/python ./build.sh
# The tested ARM build is shipped in payload/evident.so; rebuilds may differ
# with another Zig version, so update MD5_EVIDENT in install.sh only after a
# reviewed car/device test.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
PY=${PYTHON:-python3}
cd "$HERE"
mkdir -p out

echo "== host tests"
cc -std=c99 -O2 -Wall -Wextra -Werror -o out/test_evident_core \
   tests/test_evident_core.c src/evident_core.c
./out/test_evident_core

echo "== ARM build"
"$PY" -m ziglang cc -target arm-linux-musleabihf -shared -fPIC -O2 \
    -Wall -Wextra -Wl,-Bsymbolic -fvisibility=hidden -s \
    -o out/evident.so src/evident.c src/evident_core.c
if xcrun llvm-nm -D --undefined-only out/evident.so 2>/dev/null | grep -q time64; then
    echo "ERROR: time64 import found" >&2; exit 1
fi
ls -l out/evident.so
md5 -q out/evident.so 2>/dev/null || md5sum out/evident.so
shasum -a 256 out/evident.so
