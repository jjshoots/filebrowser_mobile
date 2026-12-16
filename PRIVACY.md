# Privacy policy

Ametsuyu Files for Android (`net.ametsuyu.files`) · December 16, 2026

Ametsuyu Files connects to self-hosted [FileBrowser Quantum](https://github.com/gtsteffaniak/filebrowser) servers. You choose the server address.

## Data we collect

None. The app has no analytics, no crash reporting, no advertising, and no tracking of any kind. The developer never receives any data from your device.

## Data stored on your device

- **Remembered accounts**. If you select **Remember me**, the app saves your server address, username, password, and session token in Android secure storage.
  Anyone with access to your unlocked device can then open your files.
- **App lock**. Choose **Lock** to require a separate unlock on supported devices.
  Android handles the biometric or device credential prompt. The app never receives your biometric data.
  To enable automatic sign-in again, select **Stay signed in** and unlock the app.
- **Temporary sign-in**. If you leave **Remember me** unchecked, the app skips saving your login for future launches.
  Android can retain authorization headers in background transfer tasks while they run.
- **Preferences**. The app stores your sort order, layout, and download folder. If you remember your account, it also saves your last drive.
- **Optional NAS monitor**. For remembered accounts, Android secure storage holds the monitor address and read-only token.
  For temporary sessions, the app keeps them in memory. **Disconnect** removes the connection. The app keeps health reports in memory only.
- **File previews and cache**. The app caches thumbnails and temporary copies of files you open or share. Each session uses separate preview keys.

**Lock** closes open viewers and keeps background transfers running.
**Sign out & forget** removes saved credentials, cancels queued transfers, clears the transfer list, and requests deletion of cached previews and temporary copies.
If Android can't remove a file, a cached copy can remain in app storage.

When you clear app data or uninstall the app, Android removes its private data.
Files you save to a separate folder or send to another app can remain there.

## Network traffic

The app connects to your Quantum server over HTTPS. Your server operator controls how the server handles your data.
For video playback, the app opens a temporary stream on your device. The Android player receives the video without your server token.

If you connect a monitor, **Health** requests host and physical drive readings over HTTPS using the separate monitor token.
The app sends no FileBrowser credentials to the monitor. It stops polling when you leave the tab or put the app in the background.

## Permissions

- **Internet** — to reach your server.
- **Biometrics** — optional app unlock.
- **Notifications / foreground service** — progress for background uploads and downloads.
- **Selected files and folders**. Android grants access to files you share and folders you select. Folder access can persist for background uploads and retries.

## Children

The app does not collect data from anyone, including children.

## Changes

We publish changes on this page and update the policy date.

## Contact

For questions about this app, see the [Ametsuyu Files repository](https://github.com/adacch1/ametsuyu-files).
