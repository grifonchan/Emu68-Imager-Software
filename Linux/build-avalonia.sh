#!/usr/bin/env bash
# Builds the Avalonia UI helper (Linux/AvaloniaHost) into Programs/Avalonia.
# Needs the .NET 8 SDK (Debian/Ubuntu: sudo apt install dotnet-sdk-8.0).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$ROOT/Programs/Avalonia"

case "$(uname -m)" in
    x86_64)  RID=linux-x64 ;;
    aarch64) RID=linux-arm64 ;;
    *) echo "Unsupported CPU: $(uname -m)" >&2; exit 1 ;;
esac
RID="${EMU68IMAGER_RID:-$RID}"

rm -rf "$OUT"
dotnet publish "$ROOT/Linux/AvaloniaHost/Emu68Imager.AvaloniaHost.csproj" \
    -c Release -r "$RID" --self-contained false -nologo -o "$OUT"
echo "Avalonia UI built in $OUT ($RID)"
