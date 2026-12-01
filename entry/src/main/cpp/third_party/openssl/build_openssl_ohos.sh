#!/usr/bin/env bash
# Reproducible cross-compile script for OpenSSL 3.5.9 LTS static libcrypto.a
# targeting HarmonyOS / OpenHarmony NDK (arm64-v8a & x86_64).
#
# Tested on Windows MSYS2 (perl + make) against HarmonyOS NDK clang/llvm-ar,
# and directly runnable on Linux/macOS with OpenHarmony NDK.
#
# Usage:
#   OHOS_NDK_NATIVE="/path/to/openharmony/native" \
#   OPENSSL_SRC_DIR="/path/to/openssl-3.5.9" \
#   ./build_openssl_ohos.sh

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OPENSSL_VERSION="${OPENSSL_VERSION:-3.5.9}"
OHOS_API_VERSION="${OHOS_API_VERSION:-12.0.0}"
OHOS_NDK_NATIVE="${OHOS_NDK_NATIVE:-}"
OPENSSL_SRC_DIR="${OPENSSL_SRC_DIR:-}"
WORK_DIR="${WORK_DIR:-/tmp/openssl-ohos-build}"
JOBS="${JOBS:-$(nproc 2>/dev/null || echo 4)}"

if [[ -z "$OHOS_NDK_NATIVE" || ! -d "$OHOS_NDK_NATIVE/llvm/bin" || ! -d "$OHOS_NDK_NATIVE/sysroot" ]]; then
  echo "Error: set OHOS_NDK_NATIVE to the OpenHarmony native SDK directory (containing llvm/bin and sysroot)." >&2
  exit 1
fi

if [[ -z "$OPENSSL_SRC_DIR" || ! -f "$OPENSSL_SRC_DIR/Configure" ]]; then
  echo "Error: set OPENSSL_SRC_DIR to extracted openssl-${OPENSSL_VERSION} source directory." >&2
  exit 1
fi

EXE_SUFFIX=""
CLANG_BIN="$OHOS_NDK_NATIVE/llvm/bin/clang"
if [[ ! -x "$CLANG_BIN" && -x "${CLANG_BIN}.exe" ]]; then
  EXE_SUFFIX=".exe"
fi

AR_BIN="$OHOS_NDK_NATIVE/llvm/bin/llvm-ar${EXE_SUFFIX}"
RANLIB_BIN="$OHOS_NDK_NATIVE/llvm/bin/llvm-ranlib${EXE_SUFFIX}"
SYSROOT_DIR="$OHOS_NDK_NATIVE/sysroot"
if command -v cygpath >/dev/null 2>&1; then
  SYSROOT_DIR="$(cygpath -m "$SYSROOT_DIR")"
fi

build_abi() {
  local abi="$1"
  local ssl_target="$2"
  local clang_triple="$3"

  local wrap_dir="$WORK_DIR/wrappers"
  local bld_dir="$WORK_DIR/bld-${abi}"
  local out_dir="$WORK_DIR/out-${abi}"
  local dest_dir="$SCRIPT_DIR/${abi}"

  mkdir -p "$wrap_dir"
  local cc_wrap="$wrap_dir/${abi}-clang"
  cat > "$cc_wrap" <<EOF
#!/usr/bin/env bash
exec "${OHOS_NDK_NATIVE}/llvm/bin/clang${EXE_SUFFIX}" --target=${clang_triple} --sysroot="${SYSROOT_DIR}" "\$@"
EOF
  chmod +x "$cc_wrap"

  rm -rf "$bld_dir" "$out_dir"
  mkdir -p "$bld_dir"
  pushd "$bld_dir" >/dev/null

  CC="$cc_wrap" \
  AR="$AR_BIN" \
  RANLIB="$RANLIB_BIN" \
  perl "$OPENSSL_SRC_DIR/Configure" \
    "$ssl_target" \
    --prefix="$out_dir" \
    --openssldir="$out_dir/ssl" \
    no-shared \
    no-pinshared \
    no-asm \
    no-apps \
    no-tests \
    no-docs \
    no-autoload-config \
    no-dso \
    no-module \
    no-engine \
    no-afalgeng \
    no-legacy \
    no-gost \
    no-cmp \
    no-cms \
    no-ct \
    no-ocsp \
    no-ts \
    no-http \
    no-psk \
    no-srp \
    no-sm2 \
    no-sm3 \
    no-sm4 \
    no-aria \
    no-camellia \
    no-seed \
    no-idea \
    no-whirlpool \
    no-bf \
    no-cast \
    no-rc2 \
    no-rc4 \
    no-rc5 \
    no-rmd160 \
    no-mdc2 \
    no-md2 \
    no-md4 \
    no-quic \
    no-dtls \
    no-ssl3 \
    no-tls1 \
    no-tls1_1 \
    no-comp \
    no-rfc3779 \
    no-ml-dsa \
    no-ml-kem \
    no-slh-dsa \
    -D__MUSL__ -fPIC -fdata-sections -ffunction-sections -funwind-tables -fstack-protector-strong -fno-addrsig -O2 -DNDEBUG

  make -j"$JOBS" build_libs
  make install_dev

  local built_lib="$out_dir/lib/libcrypto.a"
  if [[ ! -f "$built_lib" && -f "$out_dir/lib64/libcrypto.a" ]]; then
    built_lib="$out_dir/lib64/libcrypto.a"
  fi
  if [[ ! -f "$built_lib" ]]; then
    echo "Error: libcrypto.a not found after building $abi" >&2
    exit 1
  fi

  rm -rf "$dest_dir"
  mkdir -p "$dest_dir/include" "$dest_dir/lib"
  cp -R "$out_dir/include/openssl" "$dest_dir/include/openssl"
  cp "$built_lib" "$dest_dir/lib/libcrypto.a"

  popd >/dev/null
  echo "Staged $abi -> $dest_dir"
}

build_abi "arm64-v8a" "linux-aarch64" "aarch64-linux-ohos${OHOS_API_VERSION}"
build_abi "x86_64" "linux-x86_64" "x86_64-linux-ohos${OHOS_API_VERSION}"
cp "$OPENSSL_SRC_DIR/LICENSE.txt" "$SCRIPT_DIR/LICENSE.txt"
printf 'OpenSSL %s LTS (static libcrypto.a for HarmonyOS arm64-v8a & x86_64)\n' "$OPENSSL_VERSION" > "$SCRIPT_DIR/VERSION.txt"
