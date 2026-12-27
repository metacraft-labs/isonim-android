{
  description = "IsoNim Android renderer — JNI bridge from Nim to Android Views";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs = { self, nixpkgs, flake-utils }:
    flake-utils.lib.eachDefaultSystem (system:
      let
        pkgs = import nixpkgs {
          inherit system;
          config.allowUnfree = true;
          config.android_sdk.accept_license = true;
        };

        # Accept the Android SDK license
        androidComposition = pkgs.androidenv.composeAndroidPackages {
          platformVersions = [ "34" ];
          buildToolsVersions = [ "34.0.0" ];
          includeNDK = true;
          includeEmulator = "if-supported";
          includeSystemImages = true;
          systemImageTypes = [ "google_apis" ];
          abiVersions = [ "arm64-v8a" ];
          extraLicenses = [
            "android-sdk-license"
            "android-sdk-preview-license"
            "android-googletv-license"
            "android-sdk-arm-dbt-license"
            "google-gdk-license"
            "intel-android-extra-license"
            "intel-android-sysimage-license"
            "mips-android-sysimage-license"
          ];
        };

        androidSdk = androidComposition.androidsdk;
        androidNdk = "${androidSdk}/libexec/android-sdk/ndk-bundle";

        # The NDK publishes one prebuilt toolchain tree per host. macOS,
        # including Apple Silicon, uses the directory name darwin-x86_64;
        # x86_64 Linux uses linux-x86_64. A Linux NDK has no darwin tree, so
        # the directory is chosen once here and exported for every recipe.
        # The NDK ships no toolchain for aarch64 Linux: its linux-x86_64
        # binaries do not run there, so that system gets no NDK_CC and the
        # `require-ndk-cc` recipe stops with an error naming the host. The
        # shell still evaluates there, for the host tests.
        ndkHostTags = {
          x86_64-linux = "linux-x86_64";
          x86_64-darwin = "darwin-x86_64";
          aarch64-darwin = "darwin-x86_64";
        };
        ndkHostTag = ndkHostTags.${system} or null;
        ndkPrebuilt = "${androidNdk}/toolchains/llvm/prebuilt/${ndkHostTag}";
        ndkEnv =
          if ndkHostTag == null then {
            NDK_NO_HOST_PREBUILT = system;
          } else {
            NDK_HOST_TAG = ndkHostTag;
            NDK_CC = "${ndkPrebuilt}/bin/aarch64-linux-android34-clang";
            NDK_SYSROOT = "${ndkPrebuilt}/sysroot";
          };
      in {
        devShells.default = pkgs.mkShell ({
          packages = [
            pkgs.nim
            pkgs.nimble
            pkgs.just
            pkgs.jdk17
            pkgs.gradle
            pkgs.kotlin
            androidSdk
          ];

          ANDROID_HOME = "${androidSdk}/libexec/android-sdk";
          ANDROID_SDK_ROOT = "${androidSdk}/libexec/android-sdk";
          ANDROID_NDK_HOME = androidNdk;

          shellHook = ''
            echo "isonim-android dev shell"
            echo "  nim:      $(nim --version 2>&1 | head -1)"
            echo "  java:     $(java --version 2>&1 | head -1)"
            echo "  gradle:   $(gradle --version 2>/dev/null | grep '^Gradle' || echo 'unknown')"
            echo "  kotlin:   $(kotlin -version 2>&1 | head -1)"
            echo "  adb:      $(adb --version 2>&1 | head -1)"
            echo "  NDK:      $ANDROID_NDK_HOME"
            echo "  NDK host: ''${NDK_HOST_TAG:-none: the NDK ships no toolchain for $NDK_NO_HOST_PREBUILT}"
            echo "  NDK cc:   ''${NDK_CC:-none}"
            echo ""
            echo "  Devices:  $(adb devices 2>/dev/null | grep -c 'device$' || echo '0') connected"
          '';
        } // ndkEnv);
      }
    );
}
