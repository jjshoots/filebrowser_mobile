<p align="center">
  <img src="tool/brand/ic_launcher_playstore_512.png" width="96" alt="Ametsuyu Files mascot with a blue folder hair clip">
</p>

<h1 align="center">Ametsuyu Files</h1>

<p align="center">
  Your FileBrowser Quantum and OpenCloud files on Android.
</p>

<p align="center">
  <a href="https://github.com/adacch1/ametsuyu-files/releases/latest/download/Ametsuyu-Files-arm64.apk"><strong>Download the APK</strong></a>
  · <a href="https://github.com/adacch1/ametsuyu-files/releases/latest">Release notes</a>
  · <a href="PRIVACY.md">Privacy policy</a>
</p>

<p align="center">
  <a href="docs/screenshots/browser.png"><img src="docs/screenshots/browser.png" width="24%" alt="Files in list view on the Archive drive, with a storage bar showing used and free space"></a>
  <a href="docs/screenshots/drives.png"><img src="docs/screenshots/drives.png" width="24%" alt="Drive picker listing drives from two OpenCloud accounts and one Quantum account"></a>
  <a href="docs/screenshots/transfers.png"><img src="docs/screenshots/transfers.png" width="24%" alt="Transfers tab with running, paused, and completed uploads and downloads"></a>
  <a href="docs/screenshots/health.png"><img src="docs/screenshots/health.png" width="24%" alt="NAS health with CPU, RAM, and temperature readings, a ZFS pool, and three drives"></a>
</p>

Ametsuyu Files is an Android app for files on self-hosted [FileBrowser Quantum](https://github.com/gtsteffaniak/filebrowser) and [OpenCloud](https://opencloud.eu/) servers.
Browse, preview, share, and transfer files across all your servers from one app.
The app connects only to the servers you add. It has no analytics, ads, or tracking.

## Features

- **Multiple servers.** Add accounts from different Quantum and OpenCloud servers, then switch drives and Spaces in one picker.
- **Previews.** Browse folders in a list or a photo grid. Zoom into photos, stream videos, and read text files.
- **File management.** Search subfolders, then copy, move, rename, delete, or download several items together.
- **Sharing.** Create password-protected links that expire, or send a file through another Android app.
- **Background transfers.** Upload files and folders while you use other apps. Pause, resume, and retry transfers.
- **NAS health.** Check drive space in the app. Add an optional monitor for CPU, RAM, temperature, SMART, and ZFS readings.
- **Material 3 Expressive design.** Use light and dark themes. The app remembers your layout and sort order.

## Requirements

- An ARM64 device with Android 7.0 or later.
- An account on a FileBrowser Quantum or OpenCloud server with an HTTPS address.

Each release passes integration tests against Quantum 1.4.0, Quantum 2.0.2, and OpenCloud 9.1.2.

## Install

1. On your Android device, download [`Ametsuyu-Files-arm64.apk`](https://github.com/adacch1/ametsuyu-files/releases/latest/download/Ametsuyu-Files-arm64.apk).
2. Open the file. If Android prompts you, allow your browser or file manager to install apps.

To verify the download on a computer, save the [SHA-256 checksum](https://github.com/adacch1/ametsuyu-files/releases/latest/download/Ametsuyu-Files-arm64.apk.sha256) to the same folder as the APK.
Then run the following command from that folder:

```sh
sha256sum -c Ametsuyu-Files-arm64.apk.sha256
```

To update, install a newer APK over the app.
Finish your transfers first, because Android restarts the app during installation.

## Sign in

1. Open Ametsuyu Files and select **Quantum** or **OpenCloud**.
2. In **Server URL**, enter your server's HTTPS address, such as `https://files.example.com`.
   For OpenCloud, leave out the Space or folder path.
3. Sign in to your server:
   - For Quantum, enter your username and password, then tap **Continue**.
   - For OpenCloud, tap **Sign in with OpenCloud**. Sign in through your browser and approve access.
4. If your account has more than one drive or Space, choose one.

The app selects **Remember me** by default.
It saves your login in Android secure storage and reopens your last account and drive.
On a shared device, clear **Remember me** before you sign in.

### Sign in to OpenCloud with an app token

If your OpenCloud server doesn't offer browser sign-in for Ametsuyu Files, use an [app token](https://docs.opencloud.eu/docs/user/admin/app-tokens/).

1. In OpenCloud, open **Manage account** > **App Tokens** and create a token.
2. In Ametsuyu Files, select **OpenCloud**, enter your server URL, and tap **Use an app token**.
3. Enter your username and the app token, then tap **Continue**.

If you lose your device, revoke the token in OpenCloud.

### Enable browser sign-in on your OpenCloud server

This task is for administrators of an OpenCloud server that uses the built-in identity provider.

> [!WARNING]
> The `idp.clients` list replaces OpenCloud's default clients.
> If you leave out an existing client, that client can no longer sign in.

1. Back up `opencloud.yaml`.
2. Add the following client to the `idp.clients` list, and keep every client the list already defines.
   If your file has no `idp.clients` list, start from the [complete example](docs/opencloud-oidc.yaml).
   The example includes the four default clients from OpenCloud 9.1.2.

   ```yaml
   - id: AmetsuyuFilesAndroid
     name: Ametsuyu Files
     application_type: native
     trusted: false
     redirect_uris:
       - net.ametsuyu.files://signin/opencloud
   ```

3. Restart OpenCloud.

The app is a public client that uses the authorization code flow with PKCE, so it needs no client secret.
With `trusted: false`, OpenCloud asks each user to approve access.
The issuer must be your server's HTTPS address, and the authorization and token endpoints must share that origin.
Allow the `openid`, `profile`, `email`, and `offline_access` scopes.
For more information, see [custom clients in the OpenCloud documentation](https://docs.opencloud.eu/docs/dev/server/services/idp/information/#custom-clients).

## Switch drives and accounts

A drive is a Quantum source or an OpenCloud Space.
To open the drive picker, tap the drive name in **Files**.

- To switch drives, choose a drive. A checkmark identifies the active drive.
- To add an account, tap **Add drive** and sign in.
  You can add several accounts on one server, or mix Quantum and OpenCloud servers.
- To rename a connection, tap its pencil icon.
  A name such as **Family cloud** helps you tell apart drives that share a name. Names stay on your device.

Switching drives within one account keeps transfers on their original drive.
Before you switch accounts, finish or cancel your transfers. Switching accounts clears the transfer list.

To lock the app or remove an account, tap your avatar in the search bar.

- **Lock** requires your fingerprint or screen lock to reopen your saved accounts. Locking cancels OpenCloud transfers.
- **Sign out & forget** removes the active account from your device. Your other saved accounts stay.

## Work with files

| Task | Steps |
| --- | --- |
| Search | Tap **Search files** and enter at least three characters. The search covers the open folder and its subfolders. |
| Preview a file | Tap a photo, video, or text file. In the photo gallery, swipe to the next photo or pinch to zoom. |
| Upload | Tap **+**, then choose **Upload files** or **Upload folder**. You can also share files from another app to Ametsuyu Files. |
| Select several items | Touch and hold an item, then tap more items. Use the toolbar to download, share, rename, move, copy, or delete them. |
| Share a link | Open an item's menu and choose **Share link**. Set a password and an expiration, then manage the link in **Links**. OpenCloud links require a password. |
| Send a copy | Open a file's menu and choose **Send file** to pass a copy to another app. |
| Download | Open an item's menu and choose **Download**, or **Download as zip** for a folder. To change where downloads go, tap your avatar and choose **Download folder**. |
| Check free space | The storage bar in **Files** shows used, total, and free space on the drive. |

The actions you see depend on your permissions on the server.
Video playback needs download permission. Text previews support files up to 1 MiB.
To open any other file in another app, choose **Open with…** from the file's menu.

### Transfers

Transfers continue while you use other apps.
To follow them from one notification with combined progress and speed, allow notifications.
To pause, resume, cancel, or retry a transfer, open **Transfers**.

If you remove the app from Recents or Android stops it, uploads pause.
For a remembered account, open **Transfers** and tap **Resume** to continue:

- Quantum restarts the interrupted file.
- OpenCloud continues a file that you picked with **Upload files** from the last position the server confirmed.
  It restarts files from **Upload folder** and files shared from other apps.

To avoid overwriting changes on OpenCloud, upload a file to the same folder from one device at a time.

## Monitor NAS health

**Health** shows CPU, RAM, and temperature for your NAS, with details for each ZFS pool and physical drive.
Quantum and OpenCloud don't provide these readings, so **Health** needs a separate monitor that runs on the NAS.
Files, transfers, and links work without a monitor.

> [!WARNING]
> The monitor has its own read-only token.
> Never enter a server password, a Quantum token, or an OpenCloud app token in **Health**.

### Set up the monitor

If someone else manages your NAS, ask them for the monitor's HTTPS address and read-only token.
Then [connect your phone](#connect-your-phone).

If you manage the NAS, follow the [Linux monitor guide](tool/health/README.md) to complete these tasks:

1. Schedule the collector to run every minute.
2. Create a dedicated read-only token.
3. Serve `GET /v1/health` over HTTPS on your private network only.
4. [Verify that requests without a token return `401`](tool/health/README.md#verify-access-and-connect-a-phone).

### Connect your phone

The app keeps monitor settings separately for each account.
Before you start, switch to a drive in the account that you want to use.

1. Connect your phone to the monitor's private network, directly or through a VPN.
2. Open **Health** and tap **Connect monitor**.
3. In **Monitor HTTPS address**, enter the monitor's address, such as `https://nas.example/v1/health`.
4. In **Read-only token**, paste the token without the `Bearer` prefix.
5. Tap **Connect**. The app verifies the connection before it saves your settings.

While **Health** is open, the app refreshes the readings every 30 seconds.
To see SMART readings or pool devices and errors, tap a drive or a ZFS pool.
To remove the monitor from your phone, open **Monitor settings** and tap **Disconnect**.
If you cleared **Remember me**, the connection lasts until you sign out.

For more information, see [Interpret readings](tool/health/README.md#interpret-readings) and [Troubleshoot the connection](tool/health/README.md#troubleshoot-the-connection).

## Development and testing

The app uses Flutter 3.44.4 and Dart 3.12.
To check your changes and build an APK, run the following commands from the repository root:

```sh
make ci
flutter build apk --release --target-platform android-arm64
```

The [contribution guide](CONTRIBUTING.md) covers setup, the Quantum and OpenCloud integration tests, pull requests, and releases.
To measure large folders and uploads, see the [performance benchmarks](docs/performance.md).

## License and credits

Ametsuyu Files uses the [Apache License 2.0](LICENSE).
The app icon adapts the [Ametsuyu Flippost mascot](https://github.com/adacch1/ametsuyu-flippost/blob/7fad4a99be51bd5515e8a18601b1747b64e312f2/docs/assets/flippost-logo.png).
See the [Flippost license](assets/Flippost-LICENSE.txt) and the [Google Sans Flex license](assets/fonts/OFL.txt).
