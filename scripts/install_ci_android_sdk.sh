#!/usr/bin/env bash
set -euo pipefail

sdk_root="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
: "${sdk_root:?The GitHub runner must provide an Android SDK root}"

# Runner images can install the command-line tools without adding them to PATH.
for sdkmanager in "$sdk_root"/cmdline-tools/{latest,*}/bin/sdkmanager; do
  if [[ -x "$sdkmanager" ]]; then
    exec "$sdkmanager" --sdk_root="$sdk_root" "$@"
  fi
done

echo "Android SDK command-line tools not found under $sdk_root/cmdline-tools." >&2
exit 127
