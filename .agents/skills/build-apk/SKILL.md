---
name: build-apk
description: Build a signed local ARM64 Android APK for the Ares Flutter repo or verify an existing Ares APK. Use for APK build and APK verification requests.
---

# Build APK

Run the commands from the Ares repository root, containing `pubspec.yaml` and `scripts/`. Build only when the user requests an APK. For an existing file or a check-only request, use the verifier.

## Build in the background

Use the requested version and Flutter build number. If omitted, inspect `pubspec.yaml` and recent local APKs and choose a version and build number that advance the last intended release. The build script applies the Android ABI version-code offset automatically.

```bash
scripts/build_local_apk.sh --background 5.0.6 5006
```

The command prints the output path and a journal command. Report it as queued unless the verified APK has appeared. The background service builds and checks the APK without polling. When asked for status, check the printed output path and journal. Publish or transfer the APK only when requested.

The script uses the local Flutter, Java, and Android SDK toolchain under `~/.local/share/ares-build-tools` by default, and reads the repo's local signing configuration.

## Verify an existing APK

```bash
python3 scripts/check_local_apk.py /path/to/ares.apk 5.0.5 5005
```

Pass the expected version and the Flutter build number before the ABI offset. The checker validates the package, version, ARM64 ABI, and fork signing certificate, then prints the SHA-256 checksum.
