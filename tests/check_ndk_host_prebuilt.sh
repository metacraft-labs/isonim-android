#!/usr/bin/env bash
# The Android NDK ships one prebuilt toolchain tree per host OS:
# `prebuilt/darwin-x86_64` on macOS (Intel and Apple Silicon share that
# directory name) and `prebuilt/linux-x86_64` on Linux. A Linux NDK has
# no darwin tree, so a dev shell or recipe that hard-codes
# `prebuilt/darwin-x86_64` cannot cross-compile `libisonim.so` on Linux.
#
# This is what `just test` runs after the Nim host suites. Inside
# `nix develop` on Linux it checks the variables the dev shell exports
# (`NDK_HOST_TAG`, `NDK_CC`, `NDK_SYSROOT`), refuses a literal darwin
# prebuilt path in any recipe or flake file, then runs `just build-native`
# and checks that `file` reports an aarch64 ELF shared object.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"

failures=0

fail() {
  echo "ndk-host-prebuilt: FAIL: $*" >&2
  failures=$((failures + 1))
}

# ---------------------------------------------------------------------------
# 1. No recipe or flake file hard-codes the macOS prebuilt directory.
#    The host tag is chosen once in the dev shell; recipes read $NDK_CC.
# ---------------------------------------------------------------------------
forbidden='prebuilt/darwin-x86_64'
shopt -s nullglob
recipe_and_flake=()
for f in Justfile justfile *.just *.nix; do
  [[ -f "$f" ]] || continue
  recipe_and_flake+=("$f")
done
if [[ ${#recipe_and_flake[@]} -eq 0 ]]; then
  fail "no Justfile or flake file found under $root"
else
  for f in "${recipe_and_flake[@]}"; do
    if grep -nF "$forbidden" "$f"; then
      fail "$f contains literal $forbidden"
    fi
  done
fi

# ---------------------------------------------------------------------------
# 2. On Linux the dev shell must export a compiler and sysroot that exist.
#    macOS uses the same contract when the shell has exported NDK_HOST_TAG
#    (Apple Silicon still uses the darwin-x86_64 prebuilt). Other hosts only
#    run the static check above: they have no NDK tree in this flake.
# ---------------------------------------------------------------------------
host_os=$(uname -s)
expect_tag=
case "$host_os" in
  Linux) expect_tag=linux-x86_64 ;;
  Darwin) expect_tag=darwin-x86_64 ;;
esac

check_toolchain=0
if [[ "$host_os" == Linux ]]; then
  check_toolchain=1
elif [[ -n "${NDK_HOST_TAG:-}" ]]; then
  check_toolchain=1
fi

if [[ "$check_toolchain" -eq 1 ]]; then
  if [[ -z "${NDK_CC:-}" ]]; then
    fail "NDK_CC is unset. Enter the Nix dev shell; it exports NDK_HOST_TAG, NDK_CC, and NDK_SYSROOT for this host."
  elif [[ ! -e "$NDK_CC" ]]; then
    fail "NDK_CC does not exist: $NDK_CC"
  fi

  if [[ -z "${NDK_SYSROOT:-}" ]]; then
    fail "NDK_SYSROOT is unset. Enter the Nix dev shell; it exports NDK_HOST_TAG, NDK_CC, and NDK_SYSROOT for this host."
  elif [[ ! -d "$NDK_SYSROOT" ]]; then
    fail "NDK_SYSROOT does not exist: $NDK_SYSROOT"
  fi

  if [[ -n "$expect_tag" && "${NDK_HOST_TAG:-}" != "$expect_tag" ]]; then
    fail "NDK_HOST_TAG='${NDK_HOST_TAG:-}' but this host needs $expect_tag"
  fi

  if [[ -n "$expect_tag" && -n "${NDK_CC:-}" && "$NDK_CC" != *"/prebuilt/${expect_tag}/bin/"* ]]; then
    fail "NDK_CC is not the ${expect_tag} toolchain: $NDK_CC"
  fi
  if [[ -n "$expect_tag" && -n "${NDK_SYSROOT:-}" && "$NDK_SYSROOT" != *"/prebuilt/${expect_tag}/"* ]]; then
    fail "NDK_SYSROOT is not the ${expect_tag} sysroot: $NDK_SYSROOT"
  fi
fi

if [[ "$failures" -ne 0 ]]; then
  echo "ndk-host-prebuilt: FAIL ($failures)" >&2
  exit 1
fi

if [[ "$check_toolchain" -ne 1 ]]; then
  echo "ndk-host-prebuilt: static check passed; skipping the .so build on $host_os"
  exit 0
fi

# ---------------------------------------------------------------------------
# 3. Cross-compile and confirm the artefact is an aarch64 ELF shared object.
# ---------------------------------------------------------------------------
just build-native
so="app/src/main/jniLibs/arm64-v8a/libisonim.so"
if [[ ! -f "$so" ]]; then
  echo "ndk-host-prebuilt: FAIL: just build-native did not write $so" >&2
  exit 1
fi

info=$(file "$so")
echo "$info"
if [[ "$info" != *ELF* || "$info" != *"shared object"* || "$info" != *aarch64* ]]; then
  echo "ndk-host-prebuilt: FAIL: expected an aarch64 ELF shared object, file reported: $info" >&2
  exit 1
fi

echo "ndk-host-prebuilt: PASS"
