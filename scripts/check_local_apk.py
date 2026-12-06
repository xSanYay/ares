#!/usr/bin/env python3
"""Verify a signed local ARM64 APK against the established Ares fork signer."""

import argparse
import hashlib
import os
from pathlib import Path
import subprocess

from verify_release_apks import (
    ABI_CODES,
    sdk_tools,
    tool_output,
    verify_badging,
    verify_java,
    verify_signer,
)

FORK_CERT_SHA256 = "fbfd00de3a34f93af2d05f84aa7775efbb3410f4ff335c0e44c04089468c5bc2"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("apk", type=Path)
    parser.add_argument("version")
    parser.add_argument("build_number", type=int, help="Flutter build number before the ABI offset")
    args = parser.parse_args()

    tools = Path(os.environ.get("ARES_BUILD_TOOLS", Path.home() / ".local/share/ares-build-tools"))
    os.environ.setdefault("JAVA_HOME", str(tools / "jdk17"))
    if not (os.environ.get("ANDROID_HOME") or os.environ.get("ANDROID_SDK_ROOT")):
        os.environ["ANDROID_HOME"] = str(tools / "android-sdk")

    abi = "arm64-v8a"
    code = args.build_number * 10 + ABI_CODES[abi]
    try:
        aapt, apksigner = sdk_tools()
        verify_java()
        verify_signer(tool_output([str(apksigner), "verify", "--print-certs", str(args.apk)]), FORK_CERT_SHA256)
        verify_badging(tool_output([str(aapt), "dump", "badging", str(args.apk)]), abi, args.version, code)
        with args.apk.open("rb") as source:
            digest = hashlib.file_digest(source, "sha256").hexdigest()
    except (OSError, ValueError, subprocess.SubprocessError) as exc:
        raise SystemExit(f"APK verification failed: {exc}") from exc

    print(f"Verified {args.apk.resolve()} ({args.version}, code {code}, {abi})")
    print(f"SHA-256 {digest}")


if __name__ == "__main__":
    main()
