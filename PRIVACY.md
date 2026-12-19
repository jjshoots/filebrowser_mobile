# Privacy policy

Ametsuyu Files for Android (`net.ametsuyu.files`) · December 19, 2026

Ametsuyu Files connects to self-hosted [FileBrowser Quantum](https://github.com/gtsteffaniak/filebrowser) and [OpenCloud](https://opencloud.eu/) servers. You choose the server address.

## Data we collect

None. The app has no analytics, no crash reporting, no advertising, and no tracking of any kind. The developer never receives any data from your device.

## Data stored on your device

- **Remembered accounts**. The app selects **Remember me** by default. With this setting, the app saves your server type, address, and username in Android secure storage.
  For each account, it saves your connection name, drive names, drive IDs, and last selection.
  For Quantum, it stores your password and can cache a session token.
  For OpenCloud, it stores your app token or your account ID and a browser sign-in refresh token.
  The app keeps the OpenCloud access token in memory.
  Anyone with access to your unlocked device can then open your files.
- **App lock**. Choose **Lock** to require a separate unlock on supported devices.
  Android handles the biometric or device credential prompt. The app never receives your biometric data.
  To enable automatic sign-in again, select **Stay signed in** and unlock the app.
- **Temporary sign-in**. If you clear **Remember me**, the app skips saving your login for future launches.
  Android can retain Quantum authorization headers in background transfer tasks while they run.
- **Paused uploads**. For remembered accounts, Android secure storage holds local paths or file identifiers, destinations, file metadata, and upload progress.
  For OpenCloud, it can also hold a signed upload URL. The app removes these records when transfers finish or you cancel them.
  The transfer notification shows counts, progress, and speed without filenames or account details.
- **Preferences**. The app stores your sort order, layout, and download folder. If you remember your account, it also saves your last drive.
- **Optional NAS monitor**. For remembered accounts, Android secure storage holds the monitor address and read-only token.
  For temporary sessions, the app keeps them in memory. **Disconnect** removes the connection. The app keeps health reports in memory only.
- **File previews and cache**. The app caches thumbnails and temporary copies of files you open or share. Each session uses separate preview keys.

**Lock** closes open viewers and locks all saved accounts. Quantum transfers can continue in the background.
Locking OpenCloud cancels its transfers and clears the transfer list.
Switching accounts clears the transfer list and requests deletion of cached previews and temporary copies.
**Sign out & forget** also removes the active account and cancels its queued transfers. Other saved accounts stay on your device.
If Android can't remove a file, a cached copy can remain in app storage.

When you clear app data or uninstall the app, Android removes its private data.
Files you save to a separate folder or send to another app can remain there.

## Network traffic

For OpenCloud browser sign-in, Android opens your server's sign-in page. Your password stays between your browser and your identity provider.
The app exchanges a one-time code for tokens to access your account and renew your session.
Your browser can keep sign-in cookies after you sign out of Ametsuyu Files.

The app connects to your Quantum or OpenCloud server over HTTPS. Your server operator controls how the server handles your data.
For video playback, the app opens a temporary stream on your device. The Android player receives the video without your server token.

If you connect a monitor, **Health** requests host and physical drive readings over HTTPS using the separate monitor token.
The app keeps your file server credentials separate from the monitor token. It stops polling when you leave the tab or put the app in the background.

## Permissions

- **Internet and network state**. The app connects to your server. Android checks network availability for scheduled transfers.
- **Biometrics**. You can unlock the app with your fingerprint or another supported biometric.
- **Notifications and foreground service**. The app shows progress for background uploads and downloads.
- **Wake lock**. Android can keep the processor awake while a transfer runs.
- **Device restart**. Android can reschedule pending background downloads after a restart. Paused uploads wait for you to select **Resume**.
- **Selected files and folders**. Android grants access to files you share and folders you select. Folder access can persist for background uploads and retries.

## Children

The app does not collect data from anyone, including children.

## Changes

We publish changes on this page and update the policy date.

## Contact

For questions about this app, see the [Ametsuyu Files repository](https://github.com/adacch1/ametsuyu-files).
