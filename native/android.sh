#!/bin/bash
# Builds native/speech for Android and puts it where Gradle looks.
# The targets: aarch64-linux-android unless others are given.
set -euo pipefail
cd "$(dirname "$0")/speech"
sdk=${ANDROID_HOME:?the Android SDK}
ndk=${ANDROID_NDK_HOME:-$(ls -d "$sdk"/ndk/* | sort -V | tail -1)}
bin=$(ls -d "$ndk"/toolchains/llvm/prebuilt/*/bin)
for target in "${@:-aarch64-linux-android}"; do
  case $target in
    aarch64-linux-android) abi=arm64-v8a clang=aarch64-linux-android24-clang ;;
    armv7-linux-androideabi) abi=armeabi-v7a clang=armv7a-linux-androideabi24-clang ;;
    x86_64-linux-android) abi=x86_64 clang=x86_64-linux-android24-clang ;;
    *) echo "unknown target $target" >&2; exit 1 ;;
  esac
  rustup target add "$target"
  upper=$(tr a-z- A-Z_ <<<"$target")
  env "CARGO_TARGET_${upper}_LINKER=$bin/$clang" "CC_${target//-/_}=$bin/$clang" cargo build --release --locked --target "$target"
  mkdir -p "../../android/app/src/main/jniLibs/$abi"
  cp "${CARGO_TARGET_DIR:-target}/$target/release/libspeech.so" "../../android/app/src/main/jniLibs/$abi/"
done
