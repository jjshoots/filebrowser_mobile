<p align="center">
  <img src="tool/brand/ic_launcher_playstore_512.png" width="104" alt="Ametsuyu Files mascot with a blue folder hair clip">
</p>

# Ametsuyu Files

Browse your [FileBrowser Quantum](https://github.com/gtsteffaniak/filebrowser) server on Android.
Find a document, stream a video, or send a folder of photos from your phone.
Preview files in the app and choose what to save on your device.

**[Download the Android APK](https://github.com/adacch1/ametsuyu-files/releases/latest/download/Ametsuyu-Files-arm64.apk)** · [Release notes and checksums](https://github.com/adacch1/ametsuyu-files/releases) · [Privacy](PRIVACY.md)

## Screenshots

<p align="center">
  <img src="docs/screenshots/browser.png" width="24%" alt="My files in list view with folders, dates, and file sizes">
  <img src="docs/screenshots/gallery.png" width="24%" alt="Photos in a two-column grid with the dark theme">
  <img src="docs/screenshots/selection.png" width="24%" alt="Two selected folders with actions for downloading, sharing, moving, copying, and deleting">
  <img src="docs/screenshots/connect.png" width="24%" alt="Sign-in form with the optional Remember me setting">
</p>

The screenshots show sample files in the Flutter app.

## Install and connect

You need an ARM64 device running Android 7.0 or later and an account on a FileBrowser Quantum server.
The app uses `net.ametsuyu.files`, so you can keep the community client installed.

> [!IMPORTANT]
> The public release uses a different signing key from the early Ametsuyu test builds.
> Android can't update those builds in place. Before you uninstall a test build, save any app-local files and finish pending transfers.
> Uninstalling removes saved sign-in details and app preferences.

1. Download and open `Ametsuyu-Files-arm64.apk` on your device.
2. Open **Ametsuyu Files**. Enter your server's HTTPS address, username, and password.
3. On a trusted device, select **Remember me** to sign in automatically. Leave it unchecked for a temporary session.
4. Tap **Continue**. If your account has multiple drives, choose one to browse.

To require an unlock again, open the account menu and choose **Lock**. To remove saved credentials, choose **Sign out & forget**.

## Work with your files

| Task | How to do it |
| --- | --- |
| Switch drives | In **Files**, tap the drive name and select another drive. To refresh the list, open the account menu and choose **Switch drive**. |
| Check storage | In **Files**, check the bar for used, total, and free space on the selected drive. Pull to refresh. |
| Return to a folder | Press **Back** or tap the folder arrow. The app restores your scroll position in the parent folder. |
| Find a file | Enter at least three characters in **Search files** to search the open folder and its subfolders. |
| Browse photos | Switch to **Grid view**. Tap a photo, swipe through the gallery, or pinch to zoom. |
| Organize a folder | Touch and hold an item, then select more items to copy, move, delete, or download together. |
| Share a link | Choose **Share link** for a file or folder. Set a password or expiration, then manage the link in **Links**. |
| Send a copy | Select files and share them through another Android app. You can also share files into Ametsuyu Files to upload them. |
| Check an upload | Open **Transfers** to view progress or retry a failed transfer. Return to **Files** without losing your place. |
| Check NAS health | [Connect a private monitor](#set-up-nas-health) to view CPU, RAM, and physical drive readings in **Health**. |

Each drive corresponds to a Quantum source. If you select **Remember me**, the app reopens your last drive after sign-in.
Switching drives keeps pending transfers on their original drive.

### Display preferences

The app remembers your layout and sort order. It supports light and dark themes and requests the highest refresh rate at your screen resolution.

### Transfers and previews

Downloads and small uploads with a known size can continue in the background.
If you share files from another app, keep Ametsuyu Files open until the upload finishes. Android can revoke temporary file access.
For files over 10 MiB or files without a reliable size, keep the app running.
The app uploads two large files at a time. Use **Pause** and **Resume** to continue from the last completed chunk.

Video playback supports seeking and requires download permission. Your server can count playback as a download.
You can preview text files up to 1 MiB. For larger files, choose **Open with…**.

### Server compatibility

The integration suite covers Quantum 1.4.0 and 2.0.2.
If your server rejects a search with HTTP 400, the app searches filenames in the open folder and shows the narrower scope.
If your token omits modify permission, the app disables rename, move, and delete. Your server controls upload access.

## Set up NAS health

**Health** shows the storage host and its physical drives. Several FileBrowser sources can share one disk.
**Files** and **Status** show space on the selected drive when the server reports its capacity and usage.
Files, transfers, and links work without a monitor.

### Connect your phone

Ask your NAS administrator for the monitor's private HTTPS address and read-only token.
If you manage the NAS yourself, [deploy the private monitor](#deploy-the-private-monitor) first.

> [!WARNING]
> Use only the dedicated monitor token. Never enter a FileBrowser token or an administrator password in **Health**.

1. Connect your phone to the monitor's private network, such as your Tailscale network.
2. In Ametsuyu Files, open **Health** and tap **Connect monitor**.
3. In **Monitor HTTPS address**, enter the base address or the full endpoint, such as `https://monitor.example.com/v1/health`.
4. In **Read-only token**, paste the token without the `Bearer` prefix.
5. Tap **Connect**. The app verifies the connection before saving it.

Check the update time, temperature, CPU usage, and RAM usage. The temperature label identifies the sensor.
If the monitor lacks a system reading, **Health** shows the CPU temperature or, if neither is available, the hottest drive.
Under **Physical drives**, tap a drive to see its SMART results, sample time, temperature, and diagnostics.
The app refreshes every 30 seconds while you view **Health**. You can also pull to refresh.

The **Temp** bar uses a 0–100 °C scale. The number shows the actual reading, even outside that range.
The colors help you compare readings. Check your hardware specifications for operating limits.

| Sensor | Blue (normal) | Yellow (warm) | Red (hot) |
| --- | --- | --- | --- |
| CPU | Under 70 °C | 70–84 °C | 85 °C or higher |
| System or drive | Under 45 °C | 45–54 °C | 55 °C or higher |

If the monitor reports **ZFS pools**, tap a pool to check space, fragmentation, and the most recent scrub or resilver.
**Pool errors** shows data, read, write, and checksum errors. **Pool devices** lists individual mirror members and cache devices.
An online pool can still have device errors. Expand **Check pool** to see which counters need attention.

If you select **Remember me** at sign-in, the app saves the connection in Android secure storage.
Otherwise, the connection lasts for that session. To remove it from the phone, tap **Monitor settings** > **Disconnect**.

### Deploy the private monitor

The [Linux deployment guide](tool/health/README.md) includes the collector, token generation, and web server commands.
You need Python 3.10 or later, `lsblk`, `smartctl`, and a private HTTPS proxy.

1. On the storage host, schedule [the collector](tool/health/collect.py) to run every minute. Keep its snapshot outside shared folders.
2. Create a dedicated token for [the monitor](tool/health/monitor.py). Run the monitor as an unprivileged account with read access to the snapshot and token.
3. Bind the monitor to loopback. Through the private proxy, allow only `GET /v1/health` from approved devices. Forward the `Authorization` header without logging it.
4. From an approved device, [verify that the endpoint returns `401 Unauthorized` without a token](tool/health/README.md#verify-access-and-connect-a-phone).
5. Share the HTTPS address and token through a private channel. Connect the phone and confirm that the sample time advances.

### Troubleshoot the connection

| What you see | What to check |
| --- | --- |
| The app can't reach the monitor | Check the private network and HTTPS certificate. Use the final URL because the app refuses redirects. |
| The monitor rejects the token | In **Monitor settings**, enter the dedicated token again. Check that the proxy forwards the `Authorization` header. |
| **Out of date** | Check the collector schedule, host clock, and network. The collector reuses drive readings for five minutes. |
| **Unavailable** | Check whether the drive supports the reading or is in standby. Missing readings don't confirm drive health. |

## Development and testing

Use Flutter 3.44.4, Dart 3.12, Python 3.10 or later, JDK 17, and the Android SDK.
The [CI workflow](.github/workflows/ci.yml) lists the Android platform, build tools, and NDK versions.

```bash
make ci
make e2e FB_TEST_VERSION=1.4.0
make e2e FB_TEST_VERSION=2.0.2
flutter run
```

`make ci` checks dependencies, analyzes the app, and runs the app and monitor tests.
Each `make e2e` command verifies the Quantum binary, starts a local server with sample files, runs the integration tests, and stops the server.
To use a different port, add `FB_TEST_PORT=18080` to the command.

For performance work, [reproduce the large folder and upload benchmarks](docs/performance.md).

### Build and publish

To build a local test APK, run `flutter build apk --release --target-platform android-arm64`.
Without a release keystore, Gradle signs local builds with your Android debug key.

GitHub Actions checks pull requests to `main` and repeats the checks after each merge.
To publish a release, increase the version and build number in [pubspec.yaml](pubspec.yaml) and add a matching version heading to [CHANGELOG.md](CHANGELOG.md).
For example, `1.0.0+9` uses the heading `## 1.0.0` and the tag `v1.0.0`.

The [release workflow](.github/workflows/release.yml) signs the ARM64 build after all checks pass on `main`.
It verifies the package, version, alignment, and signing certificate before publishing the APK and its SHA-256 checksum.
It skips existing tags. Only the publishing job uses the `android-release` environment.

## Credits and license

Ametsuyu Files builds on the [community Flutter client](https://github.com/jjshoots/filebrowser_mobile) under the [Apache 2.0 license](LICENSE).
The icon adapts the [Ametsuyu Flippost mascot](https://github.com/adacch1/ametsuyu-flippost/blob/7fad4a99be51bd5515e8a18601b1747b64e312f2/docs/assets/flippost-logo.png).
See the [Flippost license](assets/Flippost-LICENSE.txt) and [Google Sans Flex license](assets/fonts/OFL.txt).

To regenerate the Android icons from [the original artwork](assets/ametsuyu-files.png), install FFmpeg and run `bash tool/brand/render.sh`.
