# Ares for Hermes Agent

Personal Ares fork for Android ARM64 phones, including the Redmi Note 10 Pro.

## Install and update

1. Open the latest successful **Ares ARM64 APK** run in [GitHub Actions](https://github.com/xSanYay/ares/actions/workflows/fork-android-release.yml).
2. Download `ares-arm64` from **Artifacts**, extract the signed APK, and open it on your phone.
3. Install it over the existing fork build to keep your saved connections. If Android prompts you, allow APK installs for the app that opened the download.

## Connect to Hermes

Connect the phone to Tailscale, then open Ares and add the HTTPS address for your Hermes dashboard. Sign in with your Hermes dashboard credentials.

## Build the ARM64 APK

Set up the GitHub Actions environment `ares-release` once. Allow the `main` branch and store the existing fork signing credentials as environment secrets.

| Secret | Value |
| --- | --- |
| `KEYSTORE_BASE64` | Base64 of the existing `ares-release.p12` |
| `STORE_PASSWORD` | `storePassword` from local `key.properties` |
| `KEY_PASSWORD` | `keyPassword` from local `key.properties` |
| `KEY_ALIAS` | `keyAlias` from local `key.properties` |

A push to `main` starts the [ARM64 workflow](.github/workflows/fork-android-release.yml). It builds, signs, verifies, and uploads the APK to the workflow run.

[Upstream Ares](https://github.com/rusty4444/ares) · [Changelog](CHANGELOG.md) · [Privacy](PRIVACY.md) · [License](LICENSE) · [Third-party notices](third_party/NOTICE.md)
