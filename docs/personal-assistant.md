# Personal screen assistant

The private Android APK includes a system assistant on Android 12 and later.
In Ares, open Settings → Voice → Screen assistant and choose Ares. Android
allows only one default digital assistant at a time. To switch back, open
Android Settings → Apps → Default apps → Digital assistant app. Labels and
gestures vary by device.

With three-button navigation, hold Home. With gesture navigation, use the
phone's configured assistant gesture. The assistant never takes over the
power button. It does not request accessibility window content, continuous
capture or permission to draw over other apps.

1. Invoke the assistant while viewing a page you want to keep.
2. Check the preview and choose **Save details** or **Ask about this screen**.
   If Android withholds the image, use **Open Personal without screen**.
   A protected app may supply a blank or partially obscured preview.
3. Review the attached image and editable request. Tap Send to share them
   with the personal profile on your signed-in gateway. Check the selected
   gateway before sending. The profile handles saving notes after you send.
4. If your phone reserves the assistant gesture, share a screenshot manually
   from Android and check the active profile before sending.

The preview is held in memory until dismissed. Selecting an image action
writes a temporary PNG into app-private cache and issues a one-use token.
The native bridge schedules deletion after 30 seconds and clears stale
intake files at the next capture if the process was interrupted. Ares
prepares a separate sanitized attachment using normal draft storage.
Closing the overlay before choosing an action discards the preview.
The screenshot does not enter ordinary share routing, and a missing
personal profile does not fall back to another agent.

## Implementation and verification

The private manifest registers a VoiceInteractionService and its session service.
Both require Android's BIND_VOICE_INTERACTION permission. On supported systems
the service uses the bitmap supplied by Android to onHandleScreenshot.
The volume shortcut remains independent. The system assistant does not use its
accessibility service.

The NextGen root verifies the authenticated profile roster before changing
profiles, checks the account again after navigation, and opens a fresh draft.
The Classic shell routes supported single-login connections through that same
agent interface. No send action is invoked by the handoff.

Run the Dart routing and inbox checks with the repository's Flutter toolchain.

```sh
flutter test --no-pub test/personal_assistant_test.dart test/digest_refresh_test.dart \
  test/cron_notification_worker_test.dart test/android_share_intent_service_test.dart
```

For a device check, use an unlocked test device, a non-sensitive Settings page,
and a test gateway. Check the preview with screen sharing both enabled and
disabled. Verify that dismissing the overlay leaves the original app open,
that the preview is attached only to Personal, and that a missing account
cannot redirect the attachment to another profile.
