# Changelog

All notable changes to this project are documented here. The release workflow
(`.github/workflows/release.yml`) publishes a GitHub Release whenever the
version in `pubspec.yaml` is bumped on `main`, and uses the matching `## x.y.z`
section of this file as the release notes.

## Unreleased

- Play and seek through videos on Quantum 2 with download permission. Tap **Retry** if playback fails to start.
- Choose **Remember me** at sign-in or **Stay signed in** when you unlock a saved account.
  Use **Lock** to turn off automatic sign-in.
- Request the highest supported Android refresh rate at the current resolution when the app gains focus.

- Install Ametsuyu Files alongside the community Android app with a separate icon, sign-in, and preferences.
- Browse files in a list or grid with light and dark Material 3 Expressive themes.
- Search the current folder, switch between files, transfers, and shared links, and keep your place in the folder.
- Touch and hold a file to select it. Use the action bar to work with multiple items.
- Keep uploads available when Quantum omits the create permission from the sign-in token.
- If the server rejects a search with HTTP 400, filter names in the open folder.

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
