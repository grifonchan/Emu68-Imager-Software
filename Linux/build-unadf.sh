#!/usr/bin/env bash
# Builds unadf from mja65's ADFlib fork (the version the Windows Emu68 Imager uses) into
# Programs/Linux/unadf. Needs git, cmake and a C compiler.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REF="${ADFLIB_REF:-master}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
git clone --quiet --depth 1 --branch "$REF" https://github.com/mja65/ADFlib.git "$WORK/src" 2>/dev/null \
    || git clone --quiet --depth 1 https://github.com/mja65/ADFlib.git "$WORK/src"
cmake -S "$WORK/src" -B "$WORK/build" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
      -DADFLIB_ENABLE_TESTS=OFF >/dev/null
cmake --build "$WORK/build" --parallel >"$WORK/build.log" 2>&1 || { cat "$WORK/build.log"; exit 1; }
BIN="$(find "$WORK/build" -type f -name unadf -perm -u+x | head -n1)"
[[ -n "$BIN" ]] || { echo "unadf was not built" >&2; exit 1; }
mkdir -p "$ROOT/Programs/Linux/unadf"
cp "$BIN" "$ROOT/Programs/Linux/unadf/unadf"
echo "unadf built in $ROOT/Programs/Linux/unadf"
