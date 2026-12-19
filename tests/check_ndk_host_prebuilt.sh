#!/usr/bin/env bash
# The Android NDK ships one prebuilt toolchain tree per host OS:
# `darwin-x86_64` on macOS (Intel and Apple Silicon share that directory
# name) and `linux-x86_64` on x86_64 Linux. There is none for aarch64 Linux.
# A Linux NDK has no darwin tree, so a dev shell or recipe that hard-codes
# the macOS directory cannot cross-compile `libisonim.so` on Linux.
#
# `just test` runs this after the Nim host suites. It checks, in order:
#   1. no tracked file names a host's prebuilt directory literally;
#   2. the flake's dev shell, for every system it declares, exports the
#      toolchain of that host, and none on a host the NDK does not support
#      (needs `nix`; skipped without it);
#   3. `just require-ndk-cc` fails with a clear error when there is no
#      compiler or the host has no prebuilt toolchain;
#   4. inside the dev shell (ANDROID_NDK_HOME set), the exported compiler and
#      sysroot are this host's and exist, and `just build-native` writes an
#      aarch64 ELF shared object. Outside the dev shell this step is skipped.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
self="tests/$(basename "$0")"

failures=0
fail() {
  echo "ndk-host-prebuilt: FAIL: $*" >&2
  failures=$((failures + 1))
}

# ---------------------------------------------------------------------------
# 1. No tracked file (recipes, flake, CI workflows, Gradle) spells a host's
#    prebuilt directory. The dev shell picks it once; everything else reads
#    $NDK_CC / $NDK_SYSROOT.
# ---------------------------------------------------------------------------
forbidden='prebuilt/(darwin|linux)-x86_64'
if git -C "$root" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  mapfile -t files < <(git -C "$root" ls-files)
else
  mapfile -t files < <(find . -type f -not -path './.git/*' -not -path './nimcache/*' \
    -not -path './.nimcache/*' -not -path './build/*' | sed 's|^\./||')
fi
scanned=0
for f in "${files[@]}"; do
  [[ "$f" == "$self" || ! -f "$f" ]] && continue
  scanned=$((scanned + 1))
  if grep -nIE "$forbidden" "$f" >&2; then
    fail "$f names an NDK prebuilt host directory literally"
  fi
done
# Anti-vacuity: the scan must have read the files that used to carry it.
for must in Justfile flake.nix .github/workflows/ci.yml; do
  [[ " ${files[*]} " == *" $must "* ]] || fail "literal scan did not see $must"
done
echo "ndk-host-prebuilt: scanned $scanned files for $forbidden"

# ---------------------------------------------------------------------------
# 2. The dev shell's host mapping, for every system the flake declares.
#    The Nix expression returns one line per problem.
# ---------------------------------------------------------------------------
if command -v nix >/dev/null 2>&1; then
  apply='ds:
    let
      want = {
        x86_64-linux = "linux-x86_64";
        x86_64-darwin = "darwin-x86_64";
        aarch64-darwin = "darwin-x86_64";
      };
      str = v: if v == null then "<unset>" else toString v;
      check = s: v:
        let
          d = v.default;
          tag = d.NDK_HOST_TAG or null;
          cc = d.NDK_CC or null;
          sysroot = d.NDK_SYSROOT or null;
          none = d.NDK_NO_HOST_PREBUILT or null;
          under = t: p: rest: p != null
            && builtins.match ".*/toolchains/llvm/prebuilt/${t}/${rest}" p != null;
        in
          if want ? ${s} then
            (if tag == want.${s} then [] else
              [ "${s}: NDK_HOST_TAG=${str tag}, expected ${want.${s}}" ])
            ++ (if under want.${s} cc "bin/aarch64-linux-android34-clang" then [] else
              [ "${s}: NDK_CC=${str cc} is not the ${want.${s}} clang" ])
            ++ (if under want.${s} sysroot "sysroot" then [] else
              [ "${s}: NDK_SYSROOT=${str sysroot} is not the ${want.${s}} sysroot" ])
            ++ (if none == null then [] else
              [ "${s}: NDK_NO_HOST_PREBUILT is set on a supported host" ])
          else
            (if cc == null && tag == null && sysroot == null then [] else
              [ "${s}: the NDK has no prebuilt toolchain here, but the shell exports NDK_CC=${str cc} NDK_HOST_TAG=${str tag}" ])
            ++ (if none == s then [] else
              [ "${s}: NDK_NO_HOST_PREBUILT=${str none}, expected ${s}" ]);
      problems = builtins.concatLists (builtins.attrValues (builtins.mapAttrs check ds));
      missing = builtins.filter (s: !(ds ? ${s})) [ "x86_64-linux" "aarch64-darwin" ];
    in
      builtins.concatStringsSep "\n"
        (problems ++ map (s: "flake declares no dev shell for ${s}") missing)'
  errlog=$(mktemp)
  trap 'rm -f "$errlog"' EXIT
  if problems=$(nix --extra-experimental-features 'nix-command flakes' eval --raw \
      "$root#devShells" --apply "$apply" 2>"$errlog"); then
    if [[ -n "$problems" ]]; then
      while IFS= read -r line; do fail "flake: $line"; done <<<"$problems"
    else
      echo "ndk-host-prebuilt: flake maps every declared system to its NDK host"
    fi
  else
    fail "flake: nix eval of devShells failed: $(grep -v -e '^warning:' -e '^evaluation warning:' "$errlog" | tail -3)"
  fi
else
  echo "ndk-host-prebuilt: nix not found; skipping the flake host-mapping check"
fi

# ---------------------------------------------------------------------------
# 3. `require-ndk-cc` refuses clearly, before any compile starts.
# ---------------------------------------------------------------------------
expect_refusal() {
  local what=$1 pattern=$2
  shift 2
  local out
  if out=$("$@" just require-ndk-cc 2>&1); then
    fail "require-ndk-cc succeeded $what"
  elif [[ "$out" != *"$pattern"* ]]; then
    fail "require-ndk-cc $what did not say '$pattern': $out"
  fi
}
expect_refusal "on a host with no NDK prebuilt" \
  "ships no prebuilt toolchain for aarch64-linux" \
  env -u NDK_CC -u NDK_HOST_TAG -u NDK_SYSROOT NDK_NO_HOST_PREBUILT=aarch64-linux
expect_refusal "with NDK_CC unset" "NDK compiler does not exist" \
  env -u NDK_CC -u NDK_NO_HOST_PREBUILT
expect_refusal "with NDK_CC missing" "NDK compiler does not exist" \
  env -u NDK_NO_HOST_PREBUILT NDK_CC="$root/nonexistent/aarch64-linux-android34-clang"

# ---------------------------------------------------------------------------
# 4. The live dev shell on this host.
# ---------------------------------------------------------------------------
if [[ -z "${ANDROID_NDK_HOME:-}" ]]; then
  if [[ "$failures" -ne 0 ]]; then
    echo "ndk-host-prebuilt: FAIL ($failures)" >&2
    exit 1
  fi
  echo "ndk-host-prebuilt: ANDROID_NDK_HOME unset (not in the dev shell); skipping the toolchain and .so build"
  echo "ndk-host-prebuilt: PASS"
  exit 0
fi

case "$(uname -s)-$(uname -m)" in
  Linux-x86_64) expect_tag=linux-x86_64 ;;
  Darwin-*) expect_tag=darwin-x86_64 ;;
  *) expect_tag= ;;
esac

if [[ -z "$expect_tag" ]]; then
  # No NDK prebuilt for this host: the shell must say so, not hand out
  # another host's compiler.
  [[ -z "${NDK_CC:-}" ]] || fail "NDK_CC is set on $(uname -s)-$(uname -m), which has no NDK prebuilt: $NDK_CC"
  [[ -n "${NDK_NO_HOST_PREBUILT:-}" ]] || fail "NDK_NO_HOST_PREBUILT is unset on $(uname -s)-$(uname -m)"
  expect_refusal "in this dev shell" "ships no prebuilt toolchain" env
  if [[ "$failures" -ne 0 ]]; then
    echo "ndk-host-prebuilt: FAIL ($failures)" >&2
    exit 1
  fi
  echo "ndk-host-prebuilt: no NDK prebuilt for $(uname -s)-$(uname -m); require-ndk-cc refuses as expected"
  echo "ndk-host-prebuilt: PASS"
  exit 0
fi

[[ "${NDK_HOST_TAG:-}" == "$expect_tag" ]] ||
  fail "NDK_HOST_TAG='${NDK_HOST_TAG:-}' but this host needs $expect_tag"
if [[ -z "${NDK_CC:-}" ]]; then
  fail "NDK_CC is unset. The dev shell exports NDK_HOST_TAG, NDK_CC, and NDK_SYSROOT for this host."
elif [[ ! -x "$NDK_CC" ]]; then
  fail "NDK_CC does not exist or is not executable: $NDK_CC"
elif [[ "$NDK_CC" != *"/prebuilt/${expect_tag}/bin/"* ]]; then
  fail "NDK_CC is not the ${expect_tag} toolchain: $NDK_CC"
fi
if [[ -z "${NDK_SYSROOT:-}" ]]; then
  fail "NDK_SYSROOT is unset"
elif [[ ! -d "$NDK_SYSROOT" ]]; then
  fail "NDK_SYSROOT does not exist: $NDK_SYSROOT"
elif [[ "$NDK_SYSROOT" != *"/prebuilt/${expect_tag}/"* ]]; then
  fail "NDK_SYSROOT is not the ${expect_tag} sysroot: $NDK_SYSROOT"
fi

if [[ "$failures" -ne 0 ]]; then
  echo "ndk-host-prebuilt: FAIL ($failures)" >&2
  exit 1
fi

# Cross-compile and confirm the artefact is an aarch64 ELF shared object.
so="app/src/main/jniLibs/arm64-v8a/libisonim.so"
rm -f "$so"
just build-native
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
