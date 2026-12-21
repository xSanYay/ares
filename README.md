# Ares for Hermes Agent

Personal Ares fork for Android ARM64 phones, including the Redmi Note 10 Pro.

## Install and update

1. Open [GitHub Releases](https://github.com/xSanYay/ares/releases/latest).
2. Download the signed `ares-<version>-<build>-arm64.apk` from **Assets** and open it on your phone.
3. Install it over the existing fork build to keep your saved connections. If Android prompts you, allow APK installs for the app that opened the download.
4. For later releases, open Ares and go to **Settings → About → Check for updates**. Ares verifies the download and opens the Android installer for confirmation.

## Connect to Hermes

Connect the phone to Tailscale, then open Ares and add the HTTPS address for your Hermes dashboard. Sign in with your Hermes dashboard credentials.

## Publish an ARM64 release

Set up the GitHub Actions environment `ares-release` once. Allow tags matching `ares-v*` and store the existing fork signing credentials as environment secrets.

| Secret | Value |
| --- | --- |
| `KEYSTORE_BASE64` | Base64 of the existing `ares-release.p12` |
| `STORE_PASSWORD` | `storePassword` from local `key.properties` |
| `KEY_PASSWORD` | `keyPassword` from local `key.properties` |
| `KEY_ALIAS` | `keyAlias` from local `key.properties` |

Protect `ares-v*` tags and push a new tag on a commit in `main`, using the next version and build number. The [ARM64 workflow](.github/workflows/fork-android-release.yml) builds, signs, verifies, and publishes the APK and update manifest.

[Upstream Ares](https://github.com/rusty4444/ares) · [Changelog](CHANGELOG.md) · [Privacy](PRIVACY.md) · [License](LICENSE) · [Third-party notices](third_party/NOTICE.md)
