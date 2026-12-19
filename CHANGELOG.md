# Changelog

## 1.3.0

- Choose **Sign in with OpenCloud** to enter your password in your browser. Your server administrator must [register the app](https://github.com/adacch1/ametsuyu-files/blob/v1.3.0/docs/opencloud-oidc.yaml).
- To connect without browser sign-in, choose **Use an app token**. Saved Quantum accounts keep their sign-in settings.
- Use **Add drive** in **Files** to connect more accounts. Rename each connection to tell drives with matching names apart.
- Choose an OpenCloud Space in the drive picker. Browse folders, search for files, preview photos and text, and stream videos.
- Upload files and folders, download ZIP archives, and manage password-protected links.
- Switch apps during transfers. One Android notification shows your upload and download counts, combined progress, and speed.
- If you remove the app from Recents or force it to stop, uploads for remembered accounts pause. Reopen **Transfers** and tap **Resume**.
- The app reopens your last account and drive by default. For a temporary session, clear **Remember me** when you sign in.

Before updating, finish any pending transfers. Android restarts the app during installation.

## 1.2.0

- Check used, total, and free space on the selected drive in **Files**. The storage bar appears in list and grid views.
- Open **Health** to see CPU usage, RAM usage, and temperature together. The temperature meter identifies the sensor and shows **Normal**, **Warm**, or **Hot**.
- Expand a drive to see its power-on hours and the equivalent in days and hours. The last self-test age excludes time the drive spent off.

To see system or CPU temperatures, update the [private monitor](https://github.com/adacch1/ametsuyu-files/blob/v1.2.0/tool/health/README.md).
If neither sensor reports a temperature, **Health** uses the hottest recent drive reading.

Before updating, finish any pending transfers. Android restarts the app during installation.

## 1.1.0

- Open **Health** to check NAS CPU and RAM usage, uptime, hardware, and operating system.
- Expand a ZFS pool to inspect capacity, device states, errors, and scrub or resilver progress.
- Expand a physical drive to see its role, model, temperature, power-on hours, SMART results, and available error and wear counters.
- Check the sample time and see when readings are out of date or unavailable.
- Use a separate read-only token for monitoring. The app verifies the connection before saving it.

Health requires an optional [private monitor](https://github.com/adacch1/ametsuyu-files/blob/v1.1.0/tool/health/README.md).
You can keep using Files, Transfers, and Links without setting up a monitor.

Before updating, finish any pending transfers. Android restarts the app during installation.

## 1.0.1

- If your account has multiple drives, tap the drive name in **Files** to switch drives. A checkmark identifies the current drive.
- Return from a folder to the same scroll position in list and grid views.
- Browse the rest of a folder when an item has an invalid or ambiguous path.
- Keep queued transfers on their original drive when you switch drives.
- Use the Android picker to share files without granting access to your entire media library.
- Keep previews and transfer retries separate across sessions. Signing out closes open viewers and clears the transfer list.
- Require HTTPS for server connections and block redirects for authenticated previews and video streams.
- Update Guava for Android to address [CVE-2026-102554](https://github.com/advisories/GHSA-xxph-c9ww-hj94).

Before updating, finish any pending transfers. Android restarts the app during installation.

## 1.0.0

Ametsuyu Files brings FileBrowser Quantum to Android 7.0 and later on ARM64 devices.

- Browse folders in a list or photo grid with light and dark themes. The app remembers your layout and sort order.
- Search subfolders on Quantum 1.4.0 and 2.0.2, select multiple items, and manage shared links.
- Play and seek through videos with download permission. Preview text files up to 1 MiB.
- Upload folders, pause and resume large files, and retry interrupted transfers on Quantum 2.
- Choose **Remember me** on a trusted device. Use **Lock** to require an unlock again.

Large folders reuse sorted results, and the app limits concurrent chunked uploads to reduce memory use.
See the [performance measurements](https://github.com/adacch1/ametsuyu-files/blob/v1.0.0/docs/performance.md) for the test workloads.

### Installation

Download `Ametsuyu-Files-arm64.apk`. You can verify it against `Ametsuyu-Files-arm64.apk.sha256`.

**Warning:** Android cannot update an early debug build with the public release key.
Before removing a test build, save app-local files and finish pending transfers. Uninstalling clears sign-in details and preferences.

## 0.4.1

- Fix: "Upload folder" said "No files found" for a folder of photos. The
  folder is now read through Android's folder picker grant, so every file
  below it is uploaded, still with no storage permission.
- Hidden files and folders (name starts with `.`, e.g. photos in the trash)
  in an uploaded folder are skipped. A file whose size cannot be determined
  is skipped and counted in the upload message; other read failures show as
  failed uploads in the transfers list.
- Fix: a file over 10 MiB uploaded into a folder that does not exist yet on
  the server (e.g. a sub-folder of an uploaded folder) failed with a server
  error. The app now creates the missing folders first.
- Fix: an upload cut off mid-way (lost connection, app closed) no longer
  leaves a partial file on the server, and no longer destroys the file it
  was overwriting. Retry now sends the file's current size.
- Large uploads fail cleanly when the file cannot be read, and a cancel
  followed by Retry can no longer send the same file twice.

## 0.4.0

- Sharing now offers two methods everywhere: **Share link** (public server
  link, as before) and **Send file(s)** — local copies handed to the system
  share sheet (WhatsApp, email, …). Available from the multiselect bar (any
  number of files at once), the per-item action sheet, and the viewers.
  Selections over 100 MiB ask for confirmation first, since sending downloads
  the files to the device before the sheet opens.
- The selection bar's share button now works for any selection size
  (previously it required exactly one item).
- The image gallery, video player, and text viewer gained the full item action
  menu: share, download, open with, rename, delete. Deleting an image drops it
  from the gallery in place; a rename or delete closes the now-stale viewer
  and refreshes the browser behind it.
- The per-item action sheet hides Rename/Delete for accounts without modify
  permission (matching the selection bar), and the bottom sheets scroll on
  short screens instead of overflowing.
- Android back navigates up the folder tree instead of leaving the app.
- New application id (`com.filebrowser_quantum_mobile`) for the Play Store
  listing: this build installs as a fresh app rather than updating one signed
  under the old id.

## 0.3.0

- Dependency and Android toolchain upgrades.

## 0.2.0

- Localization scaffolding: all 177 user-facing strings extracted to ARB
  (`lib/l10n/app_en.arb`) via `gen_l10n`; adding a language is now just a new
  `app_<locale>.arb`. Rendered English text is unchanged.
- In-app text viewer: text-like files (txt/md/json/code/…) now open in a
  selectable monospace preview with Details and "Open with…" in the app bar.
  Files over 1 MiB aren't fetched — the viewer offers the open-with hand-off.
- Accessibility: tooltips on all icon-only controls, semantic labels on media
  grid tiles, screen-reader values on transfer progress bars, theme-aware
  hint/error colors (fixed greys failed contrast in dark mode), scrims behind
  play-badges over thumbnails, and full-size touch targets in the details
  sheet.
- App branding: adaptive launcher icon (with Android 13+ themed/monochrome
  variant), legacy icon for API 23–25, launcher label "Quantum Files", and a
  branded splash screen (native Android 12+ splash attributes; drawable-based
  splash on older versions). SVG masters + render script live in `tool/brand/`.
- Resumable chunked uploads for files over 10 MiB (quantum's offset-header
  scheme): graceful pause/resume mid-file, automatic retry of transient
  failures, exact progress. Small files still go out as a single background
  POST that survives the app being closed.
- Allow `http://` server URLs for loopback hosts only (`localhost`,
  `127.0.0.1`, emulator `10.0.2.2`) — fixes the integration suite, which the
  blanket HTTPS enforcement had broken; remote servers still require HTTPS.
- Automated release pipeline: bumping the version on `main` builds a signed
  APK and publishes a GitHub Release with notes from this file.

## 0.1.0

Initial release.

- Direct login behind a biometric gate; credentials in the Android Keystore,
  JWT keep-alive via renew + 401 replay.
- Multi-source browsing with breadcrumbs, persisted sort, multiselect batch
  copy / move / delete / download, destination picker, new folder, rename.
- Search, file details with on-demand checksum, server status with disk usage.
- Share links (create / list / delete, optional password and expiry).
- In-app image gallery and video player streaming with Bearer auth.
- Background uploads/downloads via a foreground service, upload conflict
  handling (overwrite / skip / keep-both), transfers screen, share-into-app,
  download save-location picking, open-with hand-off.
- HTTPS enforced app-wide; backup and device-to-device transfer disabled.
