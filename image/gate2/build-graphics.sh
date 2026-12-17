#!/usr/bin/env bash
# Cross-build the pinned Gate 2 graphics cohort for Ubuntu 26.04 arm64 on the
# x86_64 host with Clang 23.1.5 + lld + the Ubuntu sysroot (see sources.json).
# Requires binfmt_misc for aarch64 (already registered on the reference host)
# and QEMU_LD_PREFIX pointing at the sysroot.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=tools/toolchain.env.sh
source "$ROOT/tools/toolchain.env.sh"

WORK="${GATE2_WORK:-/var/tmp/brazo-gate2}"
SYSROOT="$WORK/sysroot"
HOST="$WORK/host-tools"
BIN="$WORK/bin"
CACHE="$WORK/src"
BUILD="$WORK/build"
SRC="$WORK/sources"
DEPS="$WORK/depsrc"
STAGE="$WORK/stage"
PATCHES="$ROOT/image/gate2/patches"
JOBS="${JOBS:-6}"
NDK_BIN="$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/linux-x86_64/bin"

if [[ ! -d "$SYSROOT/usr/include" ]]; then
    echo "error: sysroot missing at $SYSROOT; run image/gate2/prepare-sysroot.sh first" >&2
    exit 1
fi

# Ubuntu's libstdc++.modules.json uses root-absolute source paths, which only
# resolve inside a chroot. Prefix them with the sysroot so CMake's std module
# discovery works when cross-compiling.
STDMODS="$SYSROOT/usr/lib/gcc/aarch64-linux-gnu/15/libstdc++.modules.json"
if [[ -f "$STDMODS" ]] && grep -q '"/usr/include/' "$STDMODS"; then
    sed -i "s|\"/usr/include/|\"$SYSROOT/usr/include/|g" "$STDMODS"
fi

mkdir -p "$HOST" "$BIN" "$CACHE" "$BUILD" "$SRC" "$DEPS" "$STAGE"

echo "==> Host build tools"
if [[ ! -x "$HOST/ninja/usr/bin/ninja" ]]; then
    curl -fsSL "https://mirror.omarchy.org/extra/os/x86_64/ninja-1.13.2-3-x86_64.pkg.tar.zst" -o "$HOST/ninja.pkg.tar.zst"
    echo "19e12c1a169d27e427c3fa678ed3573825ac2a1043c6d47dd96e76ec3d34236c  $HOST/ninja.pkg.tar.zst" | sha256sum -c -
    mkdir -p "$HOST/ninja"
    tar --zstd -xf "$HOST/ninja.pkg.tar.zst" -C "$HOST/ninja"
fi
if [[ ! -d "$HOST/meson/usr/lib/python3.14/site-packages/mesonbuild" ]]; then
    curl -fsSL "https://mirror.omarchy.org/extra/os/x86_64/meson-1.12.1-2-any.pkg.tar.zst" -o "$HOST/meson.pkg.tar.zst"
    echo "d7dd6a03661d12e52b739381f5290579bcc79189316513c1000a7c6cb3f2f900  $HOST/meson.pkg.tar.zst" | sha256sum -c -
    mkdir -p "$HOST/meson"
    tar --zstd -xf "$HOST/meson.pkg.tar.zst" -C "$HOST/meson"
fi
if [[ ! -x "$WORK/pyenv/bin/python" ]]; then
    python3 -m venv "$WORK/pyenv"
fi
if ! "$WORK/pyenv/bin/python" -c 'import mako, markupsafe, ply, pycparser, tqdm, yaml, packaging' >/dev/null 2>&1; then
    "$WORK/pyenv/bin/pip" install --disable-pip-version-check -q \
        mako==1.3.10 markupsafe==3.0.3 ply==3.11 pycparser==2.23 tqdm==4.67.1 pyyaml==6.0.3 packaging==26.0
fi

ln -sfn "$HOST/ninja/usr/bin/ninja" "$BIN/ninja"
ln -sfn "$NDK_BIN/ld.lld" "$BIN/ld.lld"
cat > "$BIN/meson" <<EOF
#!/bin/sh
export PYTHONPATH="$HOST/meson/usr/lib/python3.14/site-packages:$WORK/pyenv/lib/python3.14/site-packages\${PYTHONPATH:+:\$PYTHONPATH}"
exec python3 "$HOST/meson/usr/bin/meson" "\$@"
EOF
chmod +x "$BIN/meson"
cat > "$BIN/aarch64-clang" <<EOF
#!/bin/sh
link=1
for a in "\$@"; do
    case "\$a" in -c|-E|-S|-M|-MM|-fsyntax-only) link=0 ;; esac
done
if [ "\$link" = 1 ]; then
    exec /usr/bin/clang --target=aarch64-linux-gnu --sysroot="$SYSROOT" -fuse-ld=lld "\$@"
fi
exec /usr/bin/clang --target=aarch64-linux-gnu --sysroot="$SYSROOT" "\$@"
EOF
cat > "$BIN/aarch64-clang++" <<EOF
#!/bin/sh
link=1
for a in "\$@"; do
    case "\$a" in -c|-E|-S|-M|-MM|-fsyntax-only) link=0 ;; esac
done
if [ "\$link" = 1 ]; then
    exec /usr/bin/clang++ --target=aarch64-linux-gnu --sysroot="$SYSROOT" -fuse-ld=lld "\$@"
fi
exec /usr/bin/clang++ --target=aarch64-linux-gnu --sysroot="$SYSROOT" "\$@"
EOF
cat > "$BIN/llvm-config" <<EOF
#!/bin/sh
out=\$("$SYSROOT/usr/bin/llvm-config-22" "\$@")
printf '%s\n' "\$out" | sed "s|-I$SYSROOT/usr/include ||g"
EOF
chmod +x "$BIN/aarch64-clang" "$BIN/aarch64-clang++" "$BIN/llvm-config"
ln -sfn "$SYSROOT/usr/bin/hyprwayland-scanner" "$BIN/hyprwayland-scanner" 2>/dev/null || true

export PATH="$BIN:$PATH"
export QEMU_LD_PREFIX="$SYSROOT"
export PKG_CONFIG_SYSROOT_DIR="$SYSROOT"
export PKG_CONFIG_LIBDIR="$SYSROOT/usr/lib/aarch64-linux-gnu/pkgconfig:$SYSROOT/usr/lib/pkgconfig:$SYSROOT/usr/share/pkgconfig:$SYSROOT/usr/local/lib/pkgconfig"
export PKG_CONFIG_PATH=""
export CMAKE_PREFIX_PATH="$SYSROOT/usr"
export PKG_CONFIG_ALLOW_SYSTEM_CFLAGS=1
export PKG_CONFIG_ALLOW_SYSTEM_LIBS=1

cat > "$WORK/aarch64-toolchain.cmake" <<EOF
set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR aarch64)
set(CMAKE_SYSROOT "$SYSROOT")
set(CMAKE_C_COMPILER "$BIN/aarch64-clang")
set(CMAKE_CXX_COMPILER "$BIN/aarch64-clang++")
set(CMAKE_AR "$NDK_BIN/llvm-ar")
set(CMAKE_RANLIB "$NDK_BIN/llvm-ranlib")
set(CMAKE_STRIP "$NDK_BIN/llvm-strip")
set(CMAKE_LINKER "$NDK_BIN/ld.lld")
set(CMAKE_FIND_ROOT_PATH "$SYSROOT")
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)
EOF

cat > "$WORK/arm-meson.ini" <<EOF
[binaries]
c = '$BIN/aarch64-clang'
cpp = '$BIN/aarch64-clang++'
ar = '$NDK_BIN/llvm-ar'
strip = '$NDK_BIN/llvm-strip'
pkg-config = '/usr/bin/pkg-config'
llvm-config = '$BIN/llvm-config'
exe_wrapper = ['/usr/bin/qemu-aarch64-static', '-L', '$SYSROOT']
cmake = '/usr/bin/cmake'

[host_machine]
system = 'linux'
cpu_family = 'aarch64'
cpu = 'aarch64'
endian = 'little'

[properties]
needs_exe_wrapper = true
sys_root = '$SYSROOT'
pkg_config_libdir = ['$SYSROOT/usr/lib/aarch64-linux-gnu/pkgconfig', '$SYSROOT/usr/lib/pkgconfig', '$SYSROOT/usr/share/pkgconfig', '$SYSROOT/usr/local/lib/pkgconfig']

[built-in options]
c_args = ['-I$SYSROOT/usr/include']
cpp_args = ['-I$SYSROOT/usr/include']
EOF

fetch() { # name url sha256
    local name="$1" url="$2" sha="$3"
    if [[ ! -f "$CACHE/$name" ]]; then
        curl -fsSL "$url" -o "$CACHE/$name.partial"
        echo "$sha  $CACHE/$name.partial" | sha256sum -c -
        mv "$CACHE/$name.partial" "$CACHE/$name"
    fi
    echo "$sha  $CACHE/$name" | sha256sum -c - >/dev/null
}

extract_tar() { # archive dest [strip=1]
    local archive="$1" dest="$2" strip="${3:-1}"
    rm -rf "$dest"
    mkdir -p "$dest"
    tar -xzf "$CACHE/$archive" -C "$dest" --strip-components="$strip"
}

apply_patch() { # dir patch
    ( cd "$1" && git apply --whitespace=nowarn "$2" )
}

cmake_build_install() { # name srcdir extra_cmake_args... (DESTDIR list via INSTALL_TO)
    local name="$1" srcdir="$2"; shift 2
    local bdir="$BUILD/$name"
    local install_dirs="${INSTALL_TO:-$SYSROOT}"
    rm -rf "$bdir"
    echo "==> cmake configure $name"
    cmake -S "$srcdir" -B "$bdir" -G Ninja \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_TOOLCHAIN_FILE="$WORK/aarch64-toolchain.cmake" \
        -DCMAKE_INSTALL_PREFIX=/usr \
        -DCMAKE_INSTALL_LIBDIR=lib/aarch64-linux-gnu \
        -DCMAKE_PREFIX_PATH="$SYSROOT/usr" \
        -DCMAKE_CXX_SCAN_FOR_MODULES=OFF \
        -DBUILD_TESTING=OFF "$@"
    echo "==> cmake build $name (-j$JOBS)"
    cmake --build "$bdir" -j "$JOBS"
    echo "==> cmake install $name"
    for d in $install_dirs; do
        DESTDIR="$d" cmake --install "$bdir"
    done
}

echo "==> Fetch pinned sources"
fetch wayland-1.24.0.tar.gz "https://gitlab.freedesktop.org/wayland/wayland/-/archive/1.24.0/wayland-1.24.0.tar.gz" "7800858844751fc7113d7df3678dc6b58b26a056176a65c49a059763045bffd5"
fetch hyprland-0.57.2.tar.gz "https://codeload.github.com/hyprwm/Hyprland/tar.gz/11cbc6c577b84ffb1edf4df3fc5b6128c3ae6947" "645d6def782975b8d99c3400e3b72576e084dcc33d0458a4a17f3fe536340d9e"
fetch aquamarine-0.16.0.tar.gz "https://codeload.github.com/hyprwm/aquamarine/tar.gz/refs/tags/v0.16.0" "42339c3096c9de6582c0d71bc86b7e63334a3faf6a2b917d385ad093caf66c3c"
fetch hyprutils-0.14.4.tar.gz "https://codeload.github.com/hyprwm/hyprutils/tar.gz/refs/tags/v0.14.4" "f8097938eee51ef82db73ff884f5b0780c251ef1a3c3ea28da0c19d2408013db"
fetch hyprgraphics-0.7.0.tar.gz "https://codeload.github.com/hyprwm/hyprgraphics/tar.gz/refs/tags/v0.7.0" "fea19225b0bf46912e8a78f3ab35aa1680f5517c6c207b997ac4b4f088de1a02"
fetch hyprcursor-0.1.14.tar.gz "https://codeload.github.com/hyprwm/hyprcursor/tar.gz/refs/tags/v0.1.14" "f835995a1225ab169723d5e4e7510e31231dbb3048c4da6de6f6a51794e4cb38"
fetch hyprwayland-scanner-0.4.6.tar.gz "https://codeload.github.com/hyprwm/hyprwayland-scanner/tar.gz/refs/tags/v0.4.6" "05f55fd1a20d8ca81b5030980fdb7c87147749230145bdb3745af2741d617f5c"
fetch hyprwire-0.3.1.tar.gz "https://codeload.github.com/hyprwm/hyprwire/tar.gz/refs/tags/v0.3.1" "92a673d40ae6a7d66fbcd0a34ec071e026e17eaeeb0040c3375e4b2a80dba737"
fetch hyprland-protocols-0.8.0.tar.gz "https://codeload.github.com/hyprwm/hyprland-protocols/tar.gz/refs/tags/v0.8.0" "e41ab206d89259fdf2059fdc523c39133e23ed9efa8b0ef0de9aeed61be96e72"
fetch glaze-9.1.0.tar.gz "https://codeload.github.com/stephenberry/glaze/tar.gz/refs/tags/v9.1.0" "55f8a675397c505f9bee6c160e1c26b0085868f185d04d7a7727531fdbff4bd4"
fetch wayland-protocols-1.50.tar.gz "https://gitlab.freedesktop.org/wayland/wayland-protocols/-/archive/1.50/wayland-protocols-1.50.tar.gz" "6f618077d14f6cd13be53133bc0cfb50107cfff2b98b25c06510300ce3a410da"
fetch udis86-5336633.tar.gz "https://codeload.github.com/canihavesomecoffee/udis86/tar.gz/5336633af70f3917760a6d441ff02d93477b0c86" "2f459fafa19535ef1be417bf7614e4f92475e5787d7ba76df20287cc29d1b5a9"
fetch tracy-05cceee.tar.gz "https://codeload.github.com/wolfpld/tracy/tar.gz/05cceee0df3b8d7c6fa87e9638af311dbabc63cb" "9447edfc59838348e94f7057999b65612d6a9073020efa5a9bea75200377ee1d"
fetch mesa-android.tar.gz "https://codeload.github.com/lfdevs/mesa-for-android-container/tar.gz/02f1b6a44612f40ef40329476edf5e35b344e5ee" "e1860daf3c9521eafbeedef3c0b3d2737ff32f4693089bc07c0587f883189cfc"

echo "==> wayland-protocols 1.50 (data overlay)"
extract_tar wayland-protocols-1.50.tar.gz "$SRC/wayland-protocols"
rm -rf "$BUILD/wayland-protocols"
meson setup "$BUILD/wayland-protocols" "$SRC/wayland-protocols" \
    --prefix=/usr --libdir=lib --datadir=share -Dtests=false >/dev/null
DESTDIR="$SYSROOT" meson install -C "$BUILD/wayland-protocols" >/dev/null

echo "==> hyprland-protocols 0.8.0"
extract_tar hyprland-protocols-0.8.0.tar.gz "$SRC/hyprland-protocols"
INSTALL_TO="$SYSROOT" cmake_build_install hyprland-protocols "$SRC/hyprland-protocols"

echo "==> glaze 9.1.0 (header-only, installed manually)"
extract_tar glaze-9.1.0.tar.gz "$SRC/glaze"
rm -rf "$SYSROOT/usr/include/glaze" "$SYSROOT/usr/lib/aarch64-linux-gnu/cmake/glaze"
mkdir -p "$SYSROOT/usr/include" "$SYSROOT/usr/lib/aarch64-linux-gnu/cmake/glaze"
cp -a "$SRC/glaze/include/glaze" "$SYSROOT/usr/include/"
cat > "$SYSROOT/usr/lib/aarch64-linux-gnu/cmake/glaze/glazeConfig.cmake" <<'EOF'
add_library(glaze::glaze INTERFACE IMPORTED)
set_target_properties(glaze::glaze PROPERTIES
    INTERFACE_INCLUDE_DIRECTORIES "${CMAKE_CURRENT_LIST_DIR}/../../../../include")
set_property(TARGET glaze::glaze PROPERTY INTERFACE_COMPILE_FEATURES cxx_std_23)
EOF
cat > "$SYSROOT/usr/lib/aarch64-linux-gnu/cmake/glaze/glazeConfigVersion.cmake" <<'EOF'
set(PACKAGE_VERSION "9.1.0")
set(PACKAGE_VERSION_COMPATIBLE TRUE)
set(PACKAGE_VERSION_EXACT TRUE)
EOF

echo "==> hyprutils 0.14.4"
extract_tar hyprutils-0.14.4.tar.gz "$SRC/hyprutils"
INSTALL_TO="$SYSROOT $STAGE" cmake_build_install hyprutils "$SRC/hyprutils"

echo "==> hyprwayland-scanner 0.4.6"
extract_tar hyprwayland-scanner-0.4.6.tar.gz "$SRC/hyprwayland-scanner"
INSTALL_TO="$SYSROOT" cmake_build_install hyprwayland-scanner "$SRC/hyprwayland-scanner"
ln -sfn "$SYSROOT/usr/bin/hyprwayland-scanner" "$BIN/hyprwayland-scanner"

echo "==> hyprwire 0.3.1"
extract_tar hyprwire-0.3.1.tar.gz "$SRC/hyprwire"
INSTALL_TO="$SYSROOT $STAGE" cmake_build_install hyprwire "$SRC/hyprwire"
ln -sfn "$SYSROOT/usr/bin/hyprwire-scanner" "$BIN/hyprwire-scanner"

echo "==> hyprgraphics 0.7.0"
extract_tar hyprgraphics-0.7.0.tar.gz "$SRC/hyprgraphics"
INSTALL_TO="$SYSROOT $STAGE" cmake_build_install hyprgraphics "$SRC/hyprgraphics"

echo "==> hyprcursor 0.1.14"
extract_tar hyprcursor-0.1.14.tar.gz "$SRC/hyprcursor"
INSTALL_TO="$SYSROOT $STAGE" cmake_build_install hyprcursor "$SRC/hyprcursor"

echo "==> aquamarine 0.16.0 (Android patch)"
extract_tar aquamarine-0.16.0.tar.gz "$SRC/aquamarine"
( cd "$SRC/aquamarine" && git apply --whitespace=nowarn "$PATCHES/aquamarine.patch" )
INSTALL_TO="$SYSROOT $STAGE" cmake_build_install aquamarine "$SRC/aquamarine" \
    -DCMAKE_PREFIX_PATH="$SYSROOT/usr"

echo "==> Hyprland 0.57.2 (Android patch)"
extract_tar hyprland-0.57.2.tar.gz "$SRC/hyprland"
extract_tar udis86-5336633.tar.gz "$SRC/hyprland/subprojects/udis86"
extract_tar tracy-05cceee.tar.gz "$SRC/hyprland/subprojects/tracy"
( cd "$SRC/hyprland" && \
  git apply --whitespace=nowarn "$PATCHES/hyprland.patch" && \
  git apply --whitespace=nowarn "$PATCHES/hyprland-ubuntu-compat.patch" )
chmod +x "$SRC/hyprland/scripts/generateShaderIncludes.sh"
GIT_COMMIT_HASH="11cbc6c577b84ffb1edf4df3fc5b6128c3ae6947" \
GIT_BRANCH="v0.57.2" GIT_TAG="v0.57.2" GIT_DIRTY="clean" GIT_COMMITS="1" GIT_COMMIT_DATE="2026-11-09" GIT_COMMIT_MESSAGE="bump to 0.57.2" \
INSTALL_TO="$SYSROOT $STAGE" cmake_build_install Hyprland "$SRC/hyprland" \
    -DNO_SYSTEMD=ON -DNO_UWSM=ON -DNO_HYPRPM=ON \
    -DCMAKE_CXX_FLAGS="-Wno-error"

if [[ "${SKIP_MESA:-0}" != 1 ]]; then
    echo "==> Mesa 27.0.0-devel Android (freedreno KGSL)"
    extract_tar mesa-android.tar.gz "$SRC/mesa"
    rm -rf "$BUILD/mesa"
    meson setup "$BUILD/mesa" "$SRC/mesa" --cross-file "$WORK/arm-meson.ini" \
        --prefix=/opt/brazo/mesa --libdir=lib --buildtype=release \
        -Dplatforms=x11,wayland \
        -Dgallium-drivers=freedreno,zink,virgl,llvmpipe \
        -Dgallium-va=disabled -Dgallium-mediafoundation=disabled \
        -Dvulkan-drivers=freedreno -Dvulkan-layers= \
        -Degl=enabled -Dgles2=enabled -Dgles1=disabled \
        -Dglvnd=enabled -Dglx=dri -Dlibunwind=disabled \
        -Dintel-rt=disabled -Dmicrosoft-clc=disabled -Dvalgrind=disabled \
        -Dfreedreno-kmds=kgsl
    echo "==> ninja mesa"
    ninja -C "$BUILD/mesa" -j "$JOBS"
    echo "==> install mesa to $STAGE"
    DESTDIR="$STAGE" meson install -C "$BUILD/mesa" --no-rebuild >/dev/null
fi

echo "Gate 2 graphics build complete. Stage: $STAGE"
du -sh "$STAGE" "$SYSROOT"
