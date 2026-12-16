# Privacy policy

Ametsuyu Files for Android (`net.ametsuyu.files`) · December 16, 2026

Ametsuyu Files connects to self-hosted [FileBrowser Quantum](https://github.com/gtsteffaniak/filebrowser) servers. You choose the server address.

## Data we collect

None. The app has no analytics, no crash reporting, no advertising, and no tracking of any kind. The developer never receives any data from your device.

## Data stored on your device

- **Server address and login credentials** — stored locally in Android's encrypted storage (Android Keystore via `flutter_secure_storage`) so you can sign in again without retyping them. They are sent only to the server you configured, over the connection you configured.
- **Biometric unlock** — if you enable it, authentication is handled entirely by Android's system biometric prompt. The app never sees, stores, or transmits your fingerprint or face data.
- **Preferences** (sort order, view settings) — stored locally.
- **File previews and cache** — thumbnails and temporary files on your device.

When you clear app data or uninstall the app, Android removes its private data.
Files you save to a separate folder or send to another app can remain there.

## Network traffic

The app communicates exclusively with the File Browser server you configure. There are no third-party servers, no telemetry endpoints, and no requests to the developer. The privacy of data on your server is governed by whoever operates that server — typically you.

## Permissions

- **Internet** — to reach your server.
- **Biometrics** — optional app unlock.
- **Notifications / foreground service** — progress for background uploads and downloads.

## Children

The app does not collect data from anyone, including children.

## Changes

Changes to this policy will be published at this URL with an updated date.

## Contact

For questions about this app, see the [Ametsuyu Files repository](https://github.com/adacch1/ametsuyu-files).
