#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")/.."
export WOPLAY_NATIVE_BUILD="$PWD/build/wo-sdk"
cmake -G Ninja -S woplay-sdk/tools/cores/native -B "$WOPLAY_NATIVE_BUILD" -DWOPLAY_SIMPLE_VULKAN=ON -DWOPLAY_NX_HOST_MENU=ON -DCMAKE_BUILD_TYPE=Release -DCMAKE_TOOLCHAIN_FILE=/opt/devkitpro/cmake/Switch.cmake
cmake --build "$WOPLAY_NATIVE_BUILD" --target woplay_tico woplay_vulkan_menu_bundle
bash build_mupen64plus_nro.sh
