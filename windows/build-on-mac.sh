#!/bin/zsh
# Builds windows/build/Purrsuit.exe on a Mac. Needs Zig: brew install zig
# The compiled shaders come from the shaders folder. After changing Cat.hlsl, run
# build.bat on Windows once to compile them again.
set -euo pipefail
cd "${0:A:h}"
mkdir -p build
zig rc /:auto-includes gnu /fo build/Purrsuit.res Purrsuit.rc
zig c++ -target x86_64-windows-gnu -std=c++17 -O2 -s -static -Wl,--subsystem,windows -municode \
  -DUNICODE -DNOMINMAX -DWIN32_LEAN_AND_MEAN main.cpp build/Purrsuit.res -o build/Purrsuit.exe \
  -ld3d11 -ldxgi -ldwmapi -lshell32 -lshcore -ladvapi32 -lgdi32 -luser32 -lcomctl32 -lole32
echo "Built windows/build/Purrsuit.exe"
