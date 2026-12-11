#!/usr/bin/env bash
# Emu68 Imager - Linux launcher (the Windows version starts from Emu68Imager.cmd).
#
# Run it as your normal desktop user:   ./emu68imager.sh
# Writing to an SD card needs root: the launcher asks for your sudo password once and keeps
# the sudo session alive while the imager runs; only HST Imager runs as root.
set -euo pipefail

cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
ROOT="$(pwd)"

red()   { printf '\033[31m%s\033[0m\n' "$*" >&2; }
green() { printf '\033[32m%s\033[0m\n' "$*"; }
need()  { command -v "$1" >/dev/null 2>&1; }

if [[ "$(id -u)" == 0 && -z "${EMU68IMAGER_ALLOW_ROOT:-}" ]]; then
    red "Please start Emu68 Imager as your normal user, not with sudo."
    red "It asks for the sudo password itself when it needs to write to a disk."
    red "(Set EMU68IMAGER_ALLOW_ROOT=1 to run everything as root anyway.)"
    exit 1
fi

# PowerShell: the one in the release archive, else the system one.
PWSH=""
if [[ -x Programs/Linux/pwsh/pwsh ]]; then PWSH="$ROOT/Programs/Linux/pwsh/pwsh"
elif need pwsh; then PWSH="pwsh"; fi

missing=()
[[ -n "$PWSH" ]] || missing+=("PowerShell 7 (pwsh) - https://learn.microsoft.com/powershell/scripting/install/installing-powershell-on-linux")
need lsblk || missing+=("lsblk (util-linux)")
[[ -x Programs/Linux/7zip/7zz ]] || need 7z || need 7zz || need 7za || missing+=("7-Zip (Debian/Ubuntu: 7zip, Fedora: p7zip p7zip-plugins, Arch: 7zip)")
need unadf || [[ -x Programs/Linux/unadf/unadf ]] || missing+=("unadf (Debian/Ubuntu: unadf, Arch: adflib)")
need sudo  || [[ "$(id -u)" == 0 ]] || missing+=("sudo")
if ! need unar && ! need unlzx; then
    red "Note: 'unar' is not installed; packages distributed as .lzx archives cannot be extracted."
    red "      Install it if the imager reports an LZX error (Debian/Ubuntu/Fedora/Arch: unar)."
fi
if ((${#missing[@]})); then
    red "Emu68 Imager needs these programs, which were not found:"
    for m in "${missing[@]}"; do red "  - $m"; done
    exit 1
fi

pwsh_version="$("$PWSH" -NoProfile -NoLogo -Command '$PSVersionTable.PSVersion.ToString()')"
if [[ "$(printf '%s\n7.4\n' "$pwsh_version" | sort -V | head -n1)" != "7.4" ]]; then
    red "PowerShell $pwsh_version found; Emu68 Imager needs 7.4 or newer."
    exit 1
fi

# Avalonia UI files: included in Linux release archives, built here when running from git.
if [[ ! -f Programs/Avalonia/Emu68Imager.AvaloniaHost.dll ]]; then
    if ! need dotnet; then
        red "The UI files are not built yet and the .NET 8 SDK is missing."
        red "Install it (Debian/Ubuntu: sudo apt install dotnet-sdk-8.0) or download a Linux release archive."
        exit 1
    fi
    green "Building the Emu68 Imager UI files (first start only)..."
    bash Linux/build-avalonia.sh
fi

# sudo for HST Imager: ask once now, keep it fresh in the background.
KEEPALIVE_PID=""
if [[ "$(id -u)" != 0 ]]; then
    green "Writing to SD cards needs administrator rights. Enter your password for sudo if asked."
    if sudo -v; then
        ( while true; do sudo -n true 2>/dev/null || exit; sleep 50; done ) &
        KEEPALIVE_PID=$!
    else
        red "No sudo rights: you can still create image files, but not write to SD cards."
    fi
fi
cleanup() { [[ -n "$KEEPALIVE_PID" ]] && kill "$KEEPALIVE_PID" 2>/dev/null || true; }
trap cleanup EXIT

export DOTNET_CLI_TELEMETRY_OPTOUT=1
export POWERSHELL_TELEMETRY_OPTOUT=1
"$PWSH" -NoProfile -ExecutionPolicy Bypass -File "$ROOT/Script/Main.ps1" "$@"
