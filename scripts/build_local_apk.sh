#!/usr/bin/env bash
# Build, sign, verify, and save a local Ares APK. Run with --background to detach.
set -euo pipefail

background=false
publish_args=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --background) background=true ;;
    --publish) publish_args=(--publish) ;;
    *) break ;;
  esac
  shift
done
if [[ $# != 2 || ! $1 =~ ^[0-9]+\.[0-9]+\.[0-9]+$ || ! $2 =~ ^[1-9][0-9]{0,8}$ ]]; then
  echo "Usage: $0 [--background] [--publish] VERSION BUILD_NUMBER (example: 5.0.6 5006)" >&2
  exit 2
fi
version=$1
build_number=$2
cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.."
export ARES_BUILD_TOOLS="${ARES_BUILD_TOOLS:-$HOME/.local/share/ares-build-tools}"
flutter="$ARES_BUILD_TOOLS/flutter/bin/flutter"
export JAVA_HOME="$ARES_BUILD_TOOLS/jdk17"
export ANDROID_HOME="$ARES_BUILD_TOOLS/android-sdk"
export ANDROID_SDK_ROOT="$ANDROID_HOME"
export GRADLE_USER_HOME="$ARES_BUILD_TOOLS/gradle"
export PUB_CACHE="$ARES_BUILD_TOOLS/pub-cache"
export PATH="$JAVA_HOME/bin:$ANDROID_HOME/platform-tools:$PATH"
export CI=true

out="$PWD/build/local-apk"
apk="$out/ares-$version-$build_number-arm64.apk"
if [[ ! -x "$flutter" || ! -x "$JAVA_HOME/bin/java" || ! -d "$ANDROID_HOME/build-tools" || ! -s key.properties ]]; then
  echo "Flutter, Java, Android build tools and local key.properties are required." >&2
  exit 1
fi
if [[ -e "$apk" ]]; then
  echo "APK already exists: $apk" >&2
  exit 1
fi
mkdir -p -- "$out"

if "$background"; then
  unit="ares-apk-$version-$build_number"
  systemd-run --user --collect --unit="$unit" --setenv="ARES_BUILD_TOOLS=$ARES_BUILD_TOOLS" \
    "$PWD/scripts/build_local_apk.sh" "${publish_args[@]}" "$version" "$build_number"
  echo "APK on success: $apk"
  echo "Build log: journalctl --user -u $unit"
  exit
fi

exec 9>"$out/build.lock"
flock -n 9 || { echo "Another local APK build is running." >&2; exit 1; }
if [[ -e "$apk" ]]; then
  echo "APK already exists: $apk" >&2
  exit 1
fi
stage=$(mktemp -d "$out/.staging.XXXXXX")
trap 'rm -f -- "$stage/candidate.apk"; rmdir -- "$stage"' EXIT
"$flutter" --no-version-check build apk --no-pub --release --target-platform android-arm64 \
  --split-per-abi --dart-define=ARES_PRIVATE_UPDATES=true \
  --build-name "$version" --build-number "$build_number"
cp -- build/app/outputs/flutter-apk/app-arm64-v8a-release.apk "$stage/candidate.apk"
python3 scripts/check_local_apk.py "$stage/candidate.apk" "$version" "$build_number"
mv -- "$stage/candidate.apk" "$apk"
printf 'Saved verified APK: %s\n' "$apk"
if (( ${#publish_args[@]} )); then
  python3 scripts/private_apk_feed.py publish "$apk" "$version" "$build_number"
fi
