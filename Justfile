# `{{rq}}` / `{{rqj}}` (runquota.just) in front of a heavy command make it take
# a lease from the host's RunQuota budget first, so several checkouts, agent
# sessions or CI jobs on one host share one budget. Where RunQuota is not
# installed both are empty and the recipes run the commands as before.
# `just test-runquota-bridge` checks that every heavy command takes one.
import 'runquota.just'

# isonim-android — Android renderer for IsoNim via JNI

# Verify environment
verify-env:
    #!/usr/bin/env bash
    echo "Nim:     $(nim --version 2>&1 | head -1)"
    echo "NDK:     $ANDROID_NDK_HOME"
    echo "SDK:     $(adb --version 2>&1 | head -1)"
    echo "JDK:     $(java --version 2>&1 | head -1)"
    echo "Gradle:  $(gradle --version 2>/dev/null | grep '^Gradle')"
    echo "Devices: $(adb devices 2>/dev/null | grep -c 'device$') connected"

# The Nix dev shell exports NDK_HOST_TAG, NDK_CC, and NDK_SYSROOT for this
# host (darwin-x86_64 on macOS, including Apple Silicon; linux-x86_64 on
# x86_64 Linux). Cross-compile recipes read those variables; they do not pick
# a prebuilt directory themselves. The NDK ships no toolchain for aarch64
# Linux, where the shell exports NDK_NO_HOST_PREBUILT instead and this
# recipe says so.
require-ndk-cc:
    #!/usr/bin/env bash
    set -euo pipefail
    if [[ -n "${NDK_NO_HOST_PREBUILT:-}" ]]; then
      printf 'error: the Android NDK ships no prebuilt toolchain for %s; cross-compile on x86_64 Linux or macOS\n' "$NDK_NO_HOST_PREBUILT" >&2
      exit 1
    fi
    if [[ -z "${NDK_CC:-}" || ! -e "$NDK_CC" ]]; then
      printf 'error: NDK compiler does not exist: NDK_CC=%q\n' "${NDK_CC:-}" >&2
      printf 'error: NDK_HOST_TAG=%q\n' "${NDK_HOST_TAG:-}" >&2
      printf 'error: ANDROID_NDK_HOME=%q\n' "${ANDROID_NDK_HOME:-}" >&2
      printf 'error: enter the Nix dev shell so it can export NDK_HOST_TAG, NDK_CC, and NDK_SYSROOT\n' >&2
      exit 1
    fi
    if [[ ! -x "$NDK_CC" ]]; then
      printf 'error: NDK compiler is not executable: %q\n' "$NDK_CC" >&2
      exit 1
    fi

# Build Nim .so for Android ARM64 (Nim-driven branded UI via command buffer)
build-native: require-ndk-cc
    #!/usr/bin/env bash
    set -euo pipefail
    mkdir -p app/src/main/jniLibs/arm64-v8a
    {{rq}} nim c \
      --os:android --cpu:arm64 \
      --cc:clang \
      --clang.exe:"$NDK_CC" \
      --clang.linkerexe:"$NDK_CC" \
      --passC:"-fPIC" \
      --passL:"-shared -llog -nostdlib++ -lc++_static -lc++abi" \
      --app:lib \
      --noMain \
      -d:commandBuffer \
      --nimcache:nimcache/android-arm64 \
      -o:app/src/main/jniLibs/arm64-v8a/libisonim.so \
      nim-lib/src/isonim_android/android_entry.nim
    echo "Built: app/src/main/jniLibs/arm64-v8a/libisonim.so"
    file app/src/main/jniLibs/arm64-v8a/libisonim.so

# Build Nim .so for Android ARM64 with native controls (via -d:nativeControls)
build-native-controls: require-ndk-cc
    #!/usr/bin/env bash
    set -euo pipefail
    mkdir -p app/src/main/jniLibs/arm64-v8a
    {{rq}} nim c \
      --os:android --cpu:arm64 \
      --cc:clang \
      --clang.exe:"$NDK_CC" \
      --clang.linkerexe:"$NDK_CC" \
      --passC:"-fPIC" \
      --passL:"-shared -llog -nostdlib++ -lc++_static -lc++abi" \
      --app:lib \
      --noMain \
      -d:commandBuffer \
      -d:nativeControls \
      -d:android \
      --nimcache:nimcache/android-arm64-native \
      -o:app/src/main/jniLibs/arm64-v8a/libisonim.so \
      nim-lib/src/isonim_android/android_entry_native.nim
    echo "Built (native controls): app/src/main/jniLibs/arm64-v8a/libisonim.so"
    file app/src/main/jniLibs/arm64-v8a/libisonim.so

# Build what `repro build` builds: the seventeen host test binaries that
# `repro.nim` declares (`androidTestSpecs`), into `build/test-bin/<stem>`,
# with the flags its `buildNimUnittest` edges pass (`--threads:on
# --hints:off --warnings:off -d:mockJni --path:nim-lib/src`). The renderer is
# consumed as source, and the Android `.so` has its own `build-native*`
# recipes that need the NDK, so these binaries are the only artefacts the
# host build graph produces. `.github/workflows/ci-reprobuild.yml` runs
# `just build` to cross-check `repro build`; without this recipe that step
# failed with "Justfile does not contain recipe `build`". Keep the list in
# step with `androidTestSpecs` in `repro.nim`.
build:
    #!/usr/bin/env bash
    set -euo pipefail
    mkdir -p build/test-bin
    for stem in \
        test_stub \
        test_jni_bridge \
        test_renderer \
        test_scheduler \
        test_material \
        test_scrollview \
        test_textcontrols \
        test_selectioncontrols \
        test_dialogs \
        test_navigation \
        test_progress \
        test_media \
        test_accessibility \
        test_theme_android \
        test_cross_renderer \
        test_loading_boundary_conformance \
        test_loading_fallback; do
      {{rq}} nim c --threads:on --hints:off --warnings:off -d:mockJni \
        --path:nim-lib/src \
        --nimcache:"nimcache/build/$stem" \
        --out:"build/test-bin/$stem" "tests/$stem.nim"
    done

# Run every Nim host test suite (Tier 1 — no Android device needed), then
# the NDK host-prebuilt check. `tests/run_suites.nim` compiles and runs each
# `tests/test_*.nim` it finds, with the flags of `repro.nim`'s test edges
# (`-d:mockJni`, MockJNI backend), prints PASS/FAIL per file and a
# `suites: N run, P passed, F failed` total, and exits non-zero if any suite
# failed. It globs instead of listing files so no suite can be left
# unscheduled; this recipe used to name two of them.
# `tests/test_just_test_runs_every_suite.nim` checks that it stays that way.
# `tests/check_ndk_host_prebuilt.sh` rejects a hard-coded NDK prebuilt host
# directory in any tracked file, checks the dev shell's host mapping for every
# system the flake declares (with `nix`), and checks that `require-ndk-cc`
# refuses clearly. Inside the dev shell it also checks this host's `$NDK_CC`
# and `$NDK_SYSROOT` and that `just build-native` writes an aarch64 ELF
# `libisonim.so`; outside it (no `ANDROID_NDK_HOME`) that part is skipped.
test:
    {{rq}} nim r --hints:off tests/run_suites.nim
    ./tests/check_ndk_host_prebuilt.sh

# ─────────────────────────────────────────────────────────────────────────────
# Task-app demo (canonical home in isonim-examples since EX-M6)
# ─────────────────────────────────────────────────────────────────────────────

# Build the canonical task-app demo's Android composition root as a
# host binary using the MockJNI shim. Verifies the new examples-repo
# leaves + composition root compile against the local `isonim_android/
# renderer` import surface — equivalent to the EX-M3 / EX-M4 / EX-M5
# `demo-build` recipes in `isonim-gpui` / `isonim-freya` / `isonim-cocoa`.
# The canonical demo sources live in `isonim-examples/task_app/` per
# the EX-M6 migration; this repo no longer ships its own port.
demo-build:
    {{rq}} nim c \
      --mm:orc \
      -d:android -d:mockJni \
      --path:../isonim/src \
      --path:../isonim-examples \
      --path:nim-lib/src \
      --path:../nim-everywhere/src \
      --path:../nim-faststreams \
      --path:../nim-stew \
      --nimcache:nimcache/demo \
      --out:build/demo/main_android \
      ../isonim-examples/task_app/main_android.nim

# Run the canonical task-app demo (headless / MockJNI mode). Sources
# live in `isonim-examples/task_app/` per the EX-M6 migration. Prints
# `Task app Android mounted; root.childCount=4` + `After adds, tasks: 2`
# (mirrors EX-M3 / EX-M4 / EX-M5). Both demo recipes write the binary
# under this repo's build/, not next to the sources in the sibling
# isonim-examples checkout, which does not ignore it.
demo-run:
    {{rq}} nim c -r \
      --mm:orc \
      -d:android -d:mockJni \
      --path:../isonim/src \
      --path:../isonim-examples \
      --path:nim-lib/src \
      --path:../nim-everywhere/src \
      --path:../nim-faststreams \
      --path:../nim-stew \
      --nimcache:nimcache/demo \
      --out:build/demo/main_android \
      ../isonim-examples/task_app/main_android.nim

# Cross-compile the task-app demo as an Android .so library
# (arm64-v8a) using `-d:androidGui`. The resulting `.so` exports
# `Java_com_metacraft_isonim_examples_TaskAppBridge_{buildTaskAppUI,
# rebuildTaskAppUI}` JNI symbols that a Kotlin host shell can call to
# populate `isonim_android/command_buffer` with the task-app view tree.
# Pairs with RS-M6 for the streaming/screencap surface.
demo-build-android: require-ndk-cc
    #!/usr/bin/env bash
    set -euo pipefail
    mkdir -p nimcache/demo-android
    {{rq}} nim c \
      --os:android --cpu:arm64 \
      --cc:clang \
      --clang.exe:"$NDK_CC" \
      --clang.linkerexe:"$NDK_CC" \
      --passC:-fPIC \
      --passL:"-shared -llog -nostdlib++ -lc++_static -lc++abi" \
      --app:lib \
      --noMain \
      --mm:orc \
      -d:android -d:commandBuffer -d:androidGui \
      --path:../isonim/src \
      --path:../isonim-examples \
      --path:../isonim-render-serve/src \
      --path:nim-lib/src \
      --path:../nim-everywhere/src \
      --path:../nim-faststreams \
      --path:../nim-stew \
      --nimcache:nimcache/demo-android \
      -o:nimcache/demo-android/libtask_app.so \
      ../isonim-examples/task_app/main_android.nim
    file nimcache/demo-android/libtask_app.so

# EX-M22: cross-compile the settings_app demo as an Android .so library
# (arm64-v8a) using `-d:androidGui`. Mirrors `demo-build-android` for
# the task_app but emits `libsettings_app.so` carrying
# `Java_com_metacraft_isonim_examples_SettingsAppBridge_*` JNI symbols.
# Pairs with RS-M6 for the streaming/screencap surface.
#
# Architecture note: shipped as a SECOND shared library alongside
# `libtask_app.so` so the EX-M6 task_app surface stays byte-untouched
# (variant B in the EX-M22 architectural notes). Both libs coexist in
# the same Android process; the Kotlin shells route to whichever one
# matches the active demo Intent extra.
demo-build-android-settings: require-ndk-cc
    #!/usr/bin/env bash
    set -euo pipefail
    mkdir -p nimcache/settings-android
    {{rq}} nim c \
      --os:android --cpu:arm64 \
      --cc:clang \
      --clang.exe:"$NDK_CC" \
      --clang.linkerexe:"$NDK_CC" \
      --passC:-fPIC \
      --passL:"-shared -llog -nostdlib++ -lc++_static -lc++abi" \
      --app:lib \
      --noMain \
      --mm:orc \
      -d:android -d:commandBuffer -d:androidGui \
      --path:../isonim/src \
      --path:../isonim-examples \
      --path:../isonim-render-serve/src \
      --path:nim-lib/src \
      --path:../nim-everywhere/src \
      --path:../nim-faststreams \
      --path:../nim-stew \
      --nimcache:nimcache/settings-android \
      -o:nimcache/settings-android/libsettings_app.so \
      ../isonim-examples/settings_app/main_android_entry.nim
    file nimcache/settings-android/libsettings_app.so

# EX-M6: deploy the nimexamples Layer-4 product flavor (the
# isonim-examples task_app composition root) to a connected device and
# launch it. The Gradle assemble step auto-invokes `demo-build-android`
# via the `buildNimTaskApp` Gradle task, so this single recipe
# (re-)builds the Nim .so AND the APK and installs both.
deploy-nimexamples:
    #!/usr/bin/env bash
    set -euo pipefail
    {{rq}} ./gradlew :app:assembleNimexamplesDebug 2>&1 | tail -3
    APK=$(find app/build -name "*nimexamples-debug.apk" -type f | head -1)
    echo "Installing $APK..."
    adb install -r "$APK"
    adb shell am start -n com.metacraft.isonim.android.nimexamples/com.metacraft.isonim.examples.MainActivity
    echo "task_app Android demo launched (nimexamples flavor)"

# EX-M6: run the Espresso scripted scenario on a connected device. The
# test launches MainActivity, drives the canonical task_app scenario
# (add 3 tasks, toggle 1, switch filter to Active then Completed) via
# real Espresso onView/onClick interactions, and asserts every step
# against the real Android view tree. No mocks.
test-nimexamples-device:
    {{rq}} ./gradlew :app:connectedNimexamplesDebugAndroidTest

# Gradle build
gradle-build:
    {{rq}} ./gradlew :app:assembleNativeDebug

# Robolectric tests (Tier 2)
test-robolectric:
    {{rq}} ./gradlew :app:testNativeDebugUnitTest

# Instrumented tests (Tier 3)
test-device:
    {{rq}} ./gradlew :app:connectedNativeDebugAndroidTest

# Deploy to device (native flavor)
deploy:
    #!/usr/bin/env bash
    set -euo pipefail
    {{rq}} ./gradlew :app:assembleNativeDebug
    APK=$(find app/build -name "*native-debug.apk" | head -1)
    adb install -r "$APK"
    adb shell am start -n com.metacraft.isonim.android.native/com.metacraft.isonim.android.MainActivity

# Deploy app to connected Android phone (with native lib, native flavor)
deploy-phone:
    #!/usr/bin/env bash
    set -euo pipefail
    just build-native
    {{rq}} ./gradlew :app:assembleNativeDebug 2>&1 | tail -2
    APK=$(find app/build -name "*native-debug.apk" | head -1)
    echo "Installing $APK..."
    adb install -r "$APK"
    echo "Launching..."
    adb shell am start -n com.metacraft.isonim.android.native/com.metacraft.isonim.android.MainActivity
    echo "Done — app should be running on phone"

# Deploy native-themed app to phone
deploy-native:
    #!/usr/bin/env bash
    set -euo pipefail
    just build-native
    {{rq}} ./gradlew :app:assembleNativeDebug 2>&1 | tail -2
    APK=$(find app/build -name "*native-debug.apk" | head -1)
    echo "Installing $APK..."
    adb install -r "$APK"
    adb shell am start -n com.metacraft.isonim.android.native/com.metacraft.isonim.android.MainActivity
    echo "Native app launched"

# Deploy branded (IsoNim theme) app to phone
deploy-branded:
    #!/usr/bin/env bash
    set -euo pipefail
    just build-native
    {{rq}} ./gradlew :app:assembleBrandedDebug 2>&1 | tail -2
    APK=$(find app/build -name "*branded-debug.apk" | head -1)
    echo "Installing $APK..."
    adb install -r "$APK"
    adb shell am start -n com.metacraft.isonim.android.branded/com.metacraft.isonim.android.MainActivity
    echo "Branded app launched"

# Deploy both variants (legacy)
deploy-both: deploy-native deploy-branded

# Deploy nimnative (Nim-powered native controls) app to phone
deploy-nimnative:
    #!/usr/bin/env bash
    set -euo pipefail
    just build-native-controls
    {{rq}} ./gradlew :app:assembleNimnativeDebug 2>&1 | tail -2
    APK=$(find app/build -name "*nimnative-debug.apk" | head -1)
    echo "Installing $APK..."
    adb install -r "$APK"
    adb shell am start -n com.metacraft.isonim.android.nimnative/com.metacraft.isonim.android.MainActivity
    echo "Nim Native app launched"

# Render all branded scenario snapshots via Paparazzi (no emulator)
test-snapshots:
    {{rq}} ./gradlew :app:testNativeDebugUnitTest --tests "*ScenarioSnapshotTest*"

# Record new golden snapshots
snapshot-record:
    {{rq}} ./gradlew :app:recordPaparazziNativeDebug --tests "*ScenarioSnapshotTest*"

# Verify snapshots against golden files
snapshot-verify:
    {{rq}} ./gradlew :app:verifyPaparazziNativeDebug --tests "*ScenarioSnapshotTest*"

# Clean
clean:
    rm -rf nimcache/ app/src/main/jniLibs/arm64-v8a/libisonim.so app/src/main/jniLibs/arm64-v8a/libisonim_native.so
    {{rq}} ./gradlew clean

# Every heavy command above takes a RunQuota lease, and the check fails when
# the prefix is removed (tests/test_runquota_bridge.sh; needs `runquota` and
# `runquotad` on PATH).
test-runquota-bridge:
    bash tests/test_runquota_bridge.sh --require
    bash tests/test_runquota_bridge.sh --require --mutate-drop-bridge
