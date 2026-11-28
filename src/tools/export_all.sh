#!/usr/bin/env bash
# Local export of Web + Windows (Linux / macOS / Git-Bash).
# Needs Godot 4.7.x with the matching export templates installed
# (Editor -> Manage Export Templates). Usage:  GODOT=/path/to/godot tools/export_all.sh
set -euo pipefail
cd "$(dirname "$0")/.."
GODOT="${GODOT:-godot}"
"$GODOT" --headless --import || true
"$GODOT" --headless --import
mkdir -p build/web build/windows
"$GODOT" --headless --export-release "Web" build/web/index.html
"$GODOT" --headless --export-release "Windows Desktop" build/windows/CrazyCattle3D.exe
echo
echo "Web build:     build/web/index.html   (serve over HTTPS, e.g. itch.io / GitHub Pages)"
echo "Windows build: build/windows/         (ship the WHOLE folder: exe + pck + dll)"
