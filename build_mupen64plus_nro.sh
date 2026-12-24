#!/bin/bash
# Builds tico-mupen64plus.nro and tico-mupen64plus-module.zip (the module tico
# installs into sdmc:/tico/modules/). Uses a local devkitPro install when there
# is one, otherwise the switch-dev-legacy Docker image: Mesa 20.1, OpenGL
# through nvc0 only.
#
# With a Mesa that has NVK (the switch-dev image, or MESA_SDK_DIR) the NRO
# also carries Vulkan: paraLLEl-RDP, Zink and the slang shaders. Without it,
# GLideN64 on nvc0 is the only renderer.
#
#   SWITCH_DEV_IMAGE    the image to build in; ghcr.io/autorunhq/switch-dev for NVK
#   MESA_SDK_DIR        a Horizon Mesa SDK (lib/ and include/) to link instead of
#                       portlibs. mesa-switch's unified configuration (NVK, plus
#                       EGL with nouveau and zink) installs one under
#                       mesa-unified-install*/opt/devkitpro/portlibs/switch
#   TICO_ENABLE_LOGGING 0 to build without sdmc:/tico/debug/mupen64plus.txt
#   BUILD_JOBS          parallel jobs (default: all cores)

SWITCH_DEV_IMAGE="${SWITCH_DEV_IMAGE:-ghcr.io/danfromtico/switch-dev-legacy:2026.10.05.1}"
ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
if [ ! -d /opt/devkitpro/devkitA64 ]; then
    MOUNTS=(-v "$ROOT_DIR:$ROOT_DIR")
    [ -n "$MESA_SDK_DIR" ] && MOUNTS+=(-v "$MESA_SDK_DIR:$MESA_SDK_DIR:ro")
    exec docker run --rm "${MOUNTS[@]}" -w "$ROOT_DIR" \
        -e SWITCH_DEV_IMAGE -e MESA_SDK_DIR -e TICO_ENABLE_LOGGING -e BUILD_JOBS \
        "$SWITCH_DEV_IMAGE" bash "$ROOT_DIR/build_mupen64plus_nro.sh" "$@"
fi

set -e

export DEVKITPRO=/opt/devkitpro
export DEVKITA64=$DEVKITPRO/devkitA64
source $DEVKITPRO/devkitA64/base_tools 2>/dev/null || true

PORTLIBS=$DEVKITPRO/portlibs/switch
LIBNX=$DEVKITPRO/libnx
MESA_SDK="${MESA_SDK_DIR:-$PORTLIBS}"
BUILD_DIR="$ROOT_DIR/build_tico"
TICO_DIR="$ROOT_DIR/tico"
JOBS="${BUILD_JOBS:-$(nproc 2>/dev/null || echo 4)}"

# NACP version, and the version RetroAchievements sees in the User-Agent
APP_VERSION="3.0.2"

# Vulkan when the Mesa has NVK's loaderless libvulkan.a.
NVK_SRC="$MESA_SDK/lib/libvulkan.a"
if [ -f "$NVK_SRC" ]; then VULKAN=1; else VULKAN=0; fi
if [ -n "${WOPLAY_NATIVE_BUILD:-}" ] && [ "$VULKAN" = 0 ]; then
    echo "WoPlay requires Mesa NVK: $NVK_SRC" >&2
    exit 1
fi

if [ -n "${WOPLAY_NATIVE_BUILD:-}" ]; then
    echo "=== Building WoPlay Mupen64Plus (Vulkan) ==="
else
    echo "=== Building tico-mupen64plus $APP_VERSION ($([ $VULKAN -eq 1 ] && echo "Vulkan + OpenGL" || echo "OpenGL only")) ==="
fi

#------------------------------------------------------------------------------
# Step 1: mupen64plus, its plugins and tico/m64p
#------------------------------------------------------------------------------
echo "--- Step 1: libmupen64plus_tico.a ---"
cd "$ROOT_DIR"
# The objects sit beside their sources; rebuild them all when Vulkan comes or goes.
if [ "$(cat .tico_vulkan 2>/dev/null)" != "$VULKAN" ]; then
    make clean VULKAN=1 > /dev/null
    echo "$VULKAN" > .tico_vulkan
fi
CORE_LIB="$ROOT_DIR/libmupen64plus_tico.a"
if [ -n "${WOPLAY_NATIVE_BUILD:-}" ]; then
    mkdir -p "$ROOT_DIR/build/wo-switch"
    CORE_LIB="$ROOT_DIR/build/wo-switch/libmupen64plus_vk.a"
fi
make -j"$JOBS" VULKAN=$VULKAN

#------------------------------------------------------------------------------
# Step 2: glslang (compiles slang shaders to SPIR-V at runtime)
#------------------------------------------------------------------------------
# Kept outside build_tico, which is wiped every run: glslang only needs
# rebuilding when the submodule moves. Don't pass CMAKE_CXX_FLAGS here: it
# replaces the toolchain's -mtp=soft, and glslang's thread_locals then read a
# null thread pointer and crash on the first shader compile.
GLSLANG_LIBS=()
if [ $VULKAN -eq 1 ]; then
echo "--- Step 2: glslang ---"
if [ ! -f "$TICO_DIR/deps/glslang/CMakeLists.txt" ]; then
    git -C "$ROOT_DIR" submodule update --init tico/deps/glslang tico/deps/SPIRV-Reflect
fi
GLSLANG_BUILD="$ROOT_DIR/build_glslang_nx"
cmake -S "$TICO_DIR/deps/glslang" -B "$GLSLANG_BUILD" -G Ninja \
    -DCMAKE_TOOLCHAIN_FILE="$DEVKITPRO/cmake/Switch.cmake" -DCMAKE_BUILD_TYPE=Release \
    -DENABLE_OPT=OFF -DENABLE_HLSL=OFF -DENABLE_GLSLANG_BINARIES=OFF -DGLSLANG_TESTS=OFF \
    -DBUILD_EXTERNAL=OFF -DENABLE_SPVREMAPPER=OFF -DBUILD_SHARED_LIBS=OFF \
    -DGLSLANG_ENABLE_INSTALL=OFF > /dev/null
cmake --build "$GLSLANG_BUILD"
GLSLANG_LIBS=(
    "$GLSLANG_BUILD/glslang/libglslang.a"
    "$GLSLANG_BUILD/glslang/libglslang-default-resource-limits.a"
)
fi

#------------------------------------------------------------------------------
# Step 3: NVK
#------------------------------------------------------------------------------
# NVK's loaderless libvulkan.a exports the vk* entry points as functions,
# which collide with volk's function pointers (paraLLEl-RDP and the frontend
# load through volk). Localize them; only vk_icd* is called from outside.
NVK_ARCHIVE=
if [ $VULKAN -eq 1 ]; then
echo "--- Step 3: NVK ---"
# one localized copy per SDK, so switching SDKs never reuses another's
NVK_CACHE="$ROOT_DIR/build_nvk/$(echo "$NVK_SRC" | md5sum | cut -c1-8)"
mkdir -p "$NVK_CACHE"
NVK_ARCHIVE="$NVK_CACHE/libvulkan_nvk.a"
if [ ! -f "$NVK_ARCHIVE" ] || [ "$NVK_SRC" -nt "$NVK_ARCHIVE" ]; then
    aarch64-none-elf-nm -g --defined-only "$NVK_SRC" 2>/dev/null \
        | awk '$3 ~ /^vk[A-Z]/ {print $3}' | sort -u > "$NVK_CACHE/libvulkan_nvk.syms"
    # llvm-objcopy can rewrite unified archives with duplicate member names on MSYS2.
    objcopy=$(command -v llvm-objcopy || command -v aarch64-none-elf-objcopy)
    "$objcopy" --localize-symbols="$NVK_CACHE/libvulkan_nvk.syms" "$NVK_SRC" "$NVK_ARCHIVE.tmp"
    # Mesa merges NVK's archives with the host ar, which leaves the Rust
    # members out of the symbol index; rebuild it with the devkitA64 archiver.
    aarch64-none-elf-ranlib "$NVK_ARCHIVE.tmp"
    mv -f "$NVK_ARCHIVE.tmp" "$NVK_ARCHIVE"
fi
fi

#------------------------------------------------------------------------------
# Step 4: the frontend
#------------------------------------------------------------------------------
echo "--- Step 4: frontend ---"
if [ -n "${WOPLAY_NATIVE_BUILD:-}" ]; then
    BUILD_DIR="$ROOT_DIR/build/wo-switch"
    APP_VERSION=1.0.3
    APP_NAME="WoPlay Mupen64Plus"
else
    rm -rf "$BUILD_DIR"
fi
mkdir -p "$BUILD_DIR"

CC="$DEVKITA64/bin/aarch64-none-elf-gcc"
CXX="$DEVKITA64/bin/aarch64-none-elf-g++"
PARALLEL_RDP="$ROOT_DIR/mupen64plus-video-paraLLEl/parallel-rdp"

COMMON_FLAGS="-march=armv8-a+crc+crypto -mtune=cortex-a57 -mtp=soft -fPIE -O2 -g -fno-omit-frame-pointer"
COMMON_FLAGS="$COMMON_FLAGS -ffunction-sections -fdata-sections -D__SWITCH__ -DHAVE_LIBNX"
# __FILE__ (asserts, library messages) and debug info name sources relative to
# the checkout, not the build machine's paths
COMMON_FLAGS="$COMMON_FLAGS -ffile-prefix-map=$ROOT_DIR/="
COMMON_FLAGS="$COMMON_FLAGS -DLIBARCHIVE_STATIC -DVK_USE_PLATFORM_VI_NN -DVK_NO_PROTOTYPES -DTICO_APP_VERSION=\"$APP_VERSION\""
[ $VULKAN -eq 1 ] && COMMON_FLAGS="$COMMON_FLAGS -DTICO_HAVE_VULKAN"
COMMON_FLAGS="$COMMON_FLAGS -DIMGUI_IMPL_VULKAN_NO_PROTOTYPES -DIMGUI_DISABLE_DEFAULT_SHELL_FUNCTIONS -DTICO_STB_IMAGE_WRITE_EXTERNAL"
if [ "${TICO_ENABLE_LOGGING:-1}" -eq 0 ]; then
    COMMON_FLAGS="$COMMON_FLAGS -DDISABLE_LOGGING"
fi
COMMON_FLAGS="$COMMON_FLAGS -I$MESA_SDK/include -I$LIBNX/include -I$PORTLIBS/include -I$PORTLIBS/include/SDL2"
COMMON_FLAGS="$COMMON_FLAGS -I$TICO_DIR -I$TICO_DIR/deps -I$TICO_DIR/deps/imgui -I$TICO_DIR/deps/imgui/backends"
COMMON_FLAGS="$COMMON_FLAGS -I$TICO_DIR/deps/glslang -I$TICO_DIR/deps/SPIRV-Reflect"
COMMON_FLAGS="$COMMON_FLAGS -I$PARALLEL_RDP/volk -I$PARALLEL_RDP/vulkan-headers/include"
COMMON_FLAGS="$COMMON_FLAGS -I$ROOT_DIR/custom -I$ROOT_DIR/mupen64plus-core/src -I$ROOT_DIR/mupen64plus-core/src/api -I$ROOT_DIR/mupen64plus-core/subprojects/md5"
COMMON_FLAGS="$COMMON_FLAGS -I$ROOT_DIR/rcheevos/include -DRC_CLIENT_SUPPORTS_HASH"
COMMON_FLAGS="$COMMON_FLAGS -specs=$LIBNX/switch.specs"
if [ -n "${WOPLAY_NATIVE_BUILD:-}" ]; then COMMON_FLAGS="$COMMON_FLAGS -DWOPLAY_TICO -DWOPLAY_SIMPLE_VULKAN -I$ROOT_DIR/woplay-sdk/host/tico/deps/usbhsfs/include"; fi
CXXFLAGS="$COMMON_FLAGS -std=gnu++17 -fvisibility-inlines-hidden -fno-rtti -fno-exceptions"

TICO_SOURCES=(
    TicoMain.cpp TicoCore.cpp TicoRenderer.cpp UsbStorage.cpp TicoStubs.cpp
    overlay/imgui_overlay.cpp overlay/overlay_ui.cpp overlay/ra_alerts.cpp
    overlay/tico_config.cpp overlay/translation_manager.cpp
    deps/imgui/imgui.cpp deps/imgui/imgui_draw.cpp deps/imgui/imgui_tables.cpp
    deps/imgui/imgui_widgets.cpp deps/imgui/imgui_demo.cpp
)
TICO_C_SOURCES=()
if [ -z "${WOPLAY_NATIVE_BUILD:-}" ]; then
    TICO_SOURCES+=(TicoGL.cpp)
    TICO_C_SOURCES+=(glad.c)
fi
if [ $VULKAN -eq 1 ]; then
    TICO_SOURCES+=(TicoVulkan.cpp TicoShaderChain.cpp TicoSlang.cpp deps/imgui/backends/imgui_impl_vulkan.cpp)
    TICO_C_SOURCES+=(deps/SPIRV-Reflect/spirv_reflect.c)
fi
RCHEEVOS_SOURCES=($(find "$ROOT_DIR/rcheevos/src" -type f -name "*.c" ! -name "rc_client_external.c" ! -name "rc_libretro.c"))

OBJS=()
: > "$BUILD_DIR/objects.mk"
compile() { # compiler flags source object
    echo "  $(basename "$3")"
    if [ -n "${WOPLAY_NATIVE_BUILD:-}" ]; then
        printf '%s: %s\n\t%s %s -MMD -MP -c $< -o $@\n-include %s.d\n' "$4" "$3" "$1" "${2//\"/\\\"}" "${4%.o}" >> "$BUILD_DIR/objects.mk"
    else
        $1 $2 -c "$3" -o "$4"
    fi
    OBJS+=("$4")
}
for src in "${TICO_SOURCES[@]}"; do
    compile "$CXX" "$CXXFLAGS" "$TICO_DIR/$src" "$BUILD_DIR/$(echo "${src%.cpp}" | tr / _).o"
done
if [ -z "${WOPLAY_NATIVE_BUILD:-}" ]; then
compile "$CXX" "$CXXFLAGS -DIMGUI_IMPL_OPENGL_LOADER_CUSTOM -include $TICO_DIR/glad.h" \
    "$TICO_DIR/deps/imgui/backends/imgui_impl_opengl3.cpp" "$BUILD_DIR/imgui_impl_opengl3.o"
fi
for src in "${TICO_C_SOURCES[@]}"; do
    compile "$CC" "$COMMON_FLAGS -std=gnu11" "$TICO_DIR/$src" "$BUILD_DIR/$(basename "${src%.c}").o"
done
for src in "${RCHEEVOS_SOURCES[@]}"; do
    compile "$CC" "$COMMON_FLAGS -std=gnu11" "$src" \
        "$BUILD_DIR/rc_$(basename "$(dirname "$src")")_$(basename "${src%.c}").o"
done

#------------------------------------------------------------------------------
# Step 5: link
#------------------------------------------------------------------------------
if [ -n "${WOPLAY_NATIVE_BUILD:-}" ]; then
    # Rebuild frontend objects if the compilation flags or version changed.
    if ! cmp -s "$BUILD_DIR/objects.mk" "$BUILD_DIR/previous.mk"; then
        touch "$BUILD_DIR/flags"
        cp "$BUILD_DIR/objects.mk" "$BUILD_DIR/previous.mk"
    fi
    printf '%s: %s\n' "${OBJS[*]}" "$BUILD_DIR/flags" >> "$BUILD_DIR/objects.mk"
    make -s -j"$JOBS" -f "$BUILD_DIR/objects.mk" "${OBJS[@]}"
fi
echo "--- Step 5: link ---"
ELF="$BUILD_DIR/tico-mupen64plus.elf"
LINK_FLAGS="-specs=$LIBNX/switch.specs -march=armv8-a+crc+crypto -mtune=cortex-a57 -mtp=soft -fPIE"
LINK_FLAGS="$LINK_FLAGS -Wl,--gc-sections -Wl,-Map=$BUILD_DIR/tico-mupen64plus.map"
[ $VULKAN -eq 1 ] && LINK_FLAGS="$LINK_FLAGS -Wl,-u,vk_icdGetInstanceProcAddr -Wl,-u,vk_icdNegotiateLoaderICDInterfaceVersion"

# tico/deps/usbhsfs first: libusbhsfs (FAT/exFAT) that also reads NTFS through usbntfs.
# Mesa's EGL holds the GL drivers (NVC0, and Zink when the SDK has it). Mesa
# 20.1 keeps everything in libEGL.a; Mesa 26 splits out libGL and its utilities.
LIBS="-L$TICO_DIR/deps/usbhsfs/lib -L$MESA_SDK/lib -L$PORTLIBS/lib -L$LIBNX/lib"
LIBS="$LIBS -lSDL2_mixer -lmpg123 -lmodplug -lopusfile -lopus -lvorbisidec -logg -lSDL2"
LIBS="$LIBS -lEGL"
[ -f "$MESA_SDK/lib/libGL.a" ] && LIBS="$LIBS -lGL"
LIBS="$LIBS -lglapi"
for lib in mesa_util_c11 blake3 mesa_util mesa_util_simd xmlconfig; do
    [ -f "$MESA_SDK/lib/lib$lib.a" ] && LIBS="$LIBS -l$lib"
done
if [ -f "$MESA_SDK/lib/libexpat.a" ] || [ -f "$PORTLIBS/lib/libexpat.a" ]; then
    LIBS="$LIBS -lexpat"
fi
[ -f "$MESA_SDK/lib/libdrm_nouveau.a" ] || [ -f "$PORTLIBS/lib/libdrm_nouveau.a" ] && LIBS="$LIBS -ldrm_nouveau"
LIBS="$LIBS -lcurl -lsodium -lmbedtls -lmbedx509 -lmbedcrypto -larchive -lbz2 -llzma -llz4 -lz -lzstd"
LIBS="$LIBS -lusbhsfs -lusbntfs -lnx -lm -lstdc++ -lpthread"
if [ -n "${WOPLAY_NATIVE_BUILD:-}" ]; then
    LINK_FLAGS="$LINK_FLAGS -Wl,--wrap=main,--wrap=envSetNextLoad -L$ROOT_DIR/woplay-sdk/host/tico/deps/usbhsfs/lib"
    LIBS="$LIBS -L$WOPLAY_NATIVE_BUILD -L$WOPLAY_NATIVE_BUILD/sdk $WOPLAY_NATIVE_BUILD/vulkan-menu.o -lexpat -lzstd -lwoplay_tico -lwoplay_native -lgbs_emulation -lgbs_core_common -lmbedcrypto"
fi

"$CXX" $LINK_FLAGS "${OBJS[@]}" "$CORE_LIB" "${GLSLANG_LIBS[@]}" \
    -Wl,--start-group $NVK_ARCHIVE $LIBS -Wl,--end-group -o "$ELF"

#------------------------------------------------------------------------------
# Step 6: NRO
#------------------------------------------------------------------------------
echo "--- Step 6: NRO ---"
NRO="$BUILD_DIR/tico-mupen64plus.nro"
NACP="$BUILD_DIR/tico-mupen64plus.nacp"
"$DEVKITPRO/tools/bin/nacptool" --create "${APP_NAME:-tico-mupen64plus}" "Mupen64Plus Team/ticoverse.com" "$APP_VERSION" "$NACP"

# Without Vulkan, the settings leave out what only it runs: the renderer
# choice, paraLLEl-RDP's tab and paraLLEl-RSP's audio option.
SETTINGS="$BUILD_DIR/settings.json"
if [ $VULKAN -eq 1 ]; then
    cp "$TICO_DIR/module/settings.json" "$SETTINGS"
else
    python3 - "$TICO_DIR/module/settings.json" "$SETTINGS" <<'PY'
import json, sys
VULKAN_ONLY = {"tico_renderer", "mupen64plus-parallel-rsp-hle-audio"}
with open(sys.argv[1]) as f:
    settings = json.load(f)
tabs = []
for tab in settings["tabs"]:
    if tab["name"].endswith("_tab_parallel"):
        continue
    for section in tab["sections"]:
        section["options"] = [o for o in section["options"] if o["key"] not in VULKAN_ONLY]
    tab["sections"] = [s for s in tab["sections"] if s["options"]]
    tabs.append(tab)
settings["tabs"] = tabs
with open(sys.argv[2], "w") as f:
    json.dump(settings, f, indent=2, ensure_ascii=False)
    f.write("\n")
PY
fi

if [ -n "${WOPLAY_NATIVE_BUILD:-}" ]; then
    "${WOPLAY_PYTHON:-python3}" "$ROOT_DIR/gbastation/settings.py" "$SETTINGS"
fi
ROMFS="$BUILD_DIR/romfs"
mkdir -p "$ROMFS/module"
cp -R "$TICO_DIR/fonts" "$TICO_DIR/lang" "$TICO_DIR/assets" "$ROMFS/"
[ $VULKAN -eq 1 ] && cp -R "$TICO_DIR/shaders" "$ROMFS/"
# the overlay builds its settings menu from the module's own definition
cp "$SETTINGS" "$ROMFS/module/"
"$DEVKITPRO/tools/bin/elf2nro" "$ELF" "$NRO" --nacp="$NACP" --icon="$ROOT_DIR/tico/icon.jpg" --romfsdir="$ROMFS"
if [ -n "${WOPLAY_NATIVE_BUILD:-}" ]; then exit 0; fi

#------------------------------------------------------------------------------
# Module bundle
#
# A module is a directory, not a bare NRO: tico discovers it by reading
# module.json, and everything the module owns -- its settings definition,
# gamelist and console artwork -- travels with it. The NRO sits beside
# module.json, so an installed bundle extracts straight into
# sdmc:/tico/modules/<id>/.
#------------------------------------------------------------------------------
MODULE_SRC="$TICO_DIR/module"
MODULE_ID=$(sed -n 's/.*"id"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$MODULE_SRC/module.json" | head -1)
MODULE_OUT="$BUILD_DIR/module/$MODULE_ID"
mkdir -p "$MODULE_OUT"
cp -r "$MODULE_SRC/." "$MODULE_OUT/"
cp "$SETTINGS" "$MODULE_OUT/settings.json"
cp "$NRO" "$MODULE_OUT/"
# tico merges these into its own strings to label the settings screen
cp -R "$TICO_DIR/lang" "$MODULE_OUT/"
# Tico prefers .json.gz when resolving a gamelist.
if [ -d "$MODULE_OUT/gamelists" ]; then
    gzip -f -9 "$MODULE_OUT"/gamelists/*.json 2>/dev/null || true
fi
BUNDLE="$BUILD_DIR/tico-$MODULE_ID-module.zip"
( cd "$BUILD_DIR/module" && cmake -E tar cf "$BUNDLE" --format=zip -- "$MODULE_ID" )

echo "======================================"
echo "Build successful!"
echo "  NRO:    $NRO ($(du -h "$NRO" | cut -f1))"
echo "  Module: $BUNDLE"
echo "          extracts to sdmc:/tico/modules/$MODULE_ID/"
echo "======================================"
