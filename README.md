# Ametsuyu Files

Browse your [FileBrowser Quantum](https://github.com/gtsteffaniak/filebrowser) server on Android.
Ametsuyu Files adapts the [community Flutter client](https://github.com/jjshoots/filebrowser_mobile)
with a Material 3 Expressive interface and light and dark themes.

<p align="center">
  <img src="docs/screenshots/connect.png" width="24%" alt="Sign in to your server with Ametsuyu Files"/>
  <img src="docs/screenshots/browser.png" width="24%" alt="Browse folders, file sizes, and dates in list view"/>
  <img src="docs/screenshots/gallery.png" width="24%" alt="Preview photos in the dark theme grid"/>
  <img src="docs/screenshots/selection.png" width="24%" alt="Select two folders and use the action bar"/>
</p>

These screenshots show the Flutter interface with sample files.

## Get started

1. [Build the Android app](#build-and-run). You can install it alongside the community app because it uses a separate application ID, `net.ametsuyu.files`.
2. Enter your server's HTTPS address, username, and password. Each app keeps its own sign-in and preferences.
3. On a trusted device, select **Remember me** to open your files automatically on later launches.
   Leave it unchecked to sign in for one session.
4. If your account has multiple sources, select the one you want to browse.

If you saved your account in an earlier version, select **Stay signed in** on the lock screen and tap **Unlock**.
To require an unlock again, open the account menu and choose **Lock**.
To erase the saved account, choose **Sign out & forget**.

Use **Search files** to search the current folder. Switch between **List view** and **Grid view** to change the layout.
The app remembers the layout and sort order. Touch and hold an item to select multiple files.
Open **Transfers** or **Links** to check progress or manage shared links without losing your place.

## Design and attribution

The launcher icon adapts the [Ametsuyu Flippost mascot](https://github.com/adacch1/ametsuyu-flippost/blob/7fad4a99be51bd5515e8a18601b1747b64e312f2/docs/assets/flippost-logo.png)
with a blue folder clip. See the [Flippost license](assets/Flippost-LICENSE.txt) and [Google Sans Flex license](assets/fonts/OFL.txt).
To regenerate Android icons from `assets/ametsuyu-files.png`, install FFmpeg and run `bash tool/brand/render.sh`.

The client retains the [Apache 2.0 license](LICENSE). See the [privacy policy](PRIVACY.md) for details about local storage.

## Features

- **Sign-in**. Remembered accounts reuse a valid token or sign in again with securely stored credentials.
  A temporary session requires a fresh sign-in after the app process stops.
- **Multiple sources**. The app opens a single source automatically. For multiple sources, it remembers the selection with your saved account.
- **Display refresh rate**. The app requests the highest rate available at the current resolution when its window gains focus.
  Android manages the actual refresh rate and power limits.
- **Browse**
  - Directory listing with **breadcrumb** navigation.
  - **Persisted sort** by name / size / date (client-side, natural order),
    remembered across launches (`shared_preferences`).
  - **Multiselect** with batch **copy / move / delete / download**, plus a
    **destination picker** for copy/move targets.
  - **New folder** and single-item **rename**.
- **Search** — search within the current source (minimum 3-character query).
- **File details** — size, timestamps, and an on-demand **checksum**
  (md5/sha1/sha256/sha512) fetched only when requested.
- **Status page** — server **disk usage** (real disk used vs. capacity),
  signed-in user, and server capabilities when available.
- **Sharing** — every share surface (selection bar, per-item sheet, viewer
  menus) offers two methods:
  - **Share link** — create/list/delete public server share links, optional
    password and expiry; the URL is handed to the system share sheet
    (`share_plus`).
  - **Send file(s)** — local copies passed to the system share sheet
    (WhatsApp, email, …). Works for any number of files at once; the files are
    fetched into the short-lived app cache first, with a confirmation above
    100 MiB. Folders aren't sendable (they'd need a zip) — the option explains
    why instead of disappearing.
- **In-app media** — zoomable image gallery (`photo_view`,
  `cached_network_image`) and a video player (`video_player` + `chewie`),
  streaming from the resource download endpoint with a Bearer auth header.
  Viewers (and the text viewer) carry the full per-item action menu — share,
  download, open with, rename, delete — so nothing requires going back to the
  grid.
- **Transfers**
  - **Background uploads/downloads** that keep running when the app is
    backgrounded or closed, via a native foreground service with progress
    notifications (`background_downloader`).
  - **Resumable chunked uploads** for large files (> 10 MiB): sent as
    sequential offset chunks (the same scheme quantum's web UI uses), with
    graceful **pause/resume mid-file**, automatic retry of transient failures,
    and exact progress. Small files go out as a single background POST.
  - **Upload conflict handling** — existing remote paths are probed and you
    choose overwrite / skip / keep-both.
  - A dedicated **transfers screen** listening to live progress updates.
  - **Share-into-app** — accept files/images/videos shared from other apps
    (`SEND` / `SEND_MULTIPLE`), pick a destination, and upload.
  - **Download save-location** picking and **open-with** hand-off to a native
    app (`file_picker`, `open_filex`).

## How it talks to the server

All endpoints are under `/api`. `<S>` is the current source name; paths are
passed as query parameters (not URL segments), and every path-scoped call carries
`source=<S>`.

| Action       | Request                                                                  |
| ------------ | ------------------------------------------------------------------------ |
| Login        | `POST /api/auth/login?username=<u>` , headers `X-Password`, `X-Secret` → JWT text |
| Renew        | `POST /api/auth/renew` → JWT text                                         |
| Sources      | `GET /api/settings/sources` → `{ "<S>": { used, usedAlt, total, … } }`    |
| List dir     | `GET /api/resources?path=<p>&source=<S>` → `{folders[], files[]}`         |
| Checksum     | `GET /api/resources?path=<p>&source=<S>&checksum=<algo>`                  |
| Download     | `GET /api/resources/download?source=<S>&file=<p>` (repeat `file=` + `algo=zip` to bundle) |
| Preview      | `GET /api/resources/preview?source=<S>&path=<p>&size=<small\|large\|original>` |
| Upload       | `POST /api/resources?path=<p>&source=<S>&override=…`, raw bytes as the body. The app always sends it as one chunk (`X-File-Chunk-Offset: 0`, `X-File-Total-Size: <bytes>`): the server then writes to a temp file and places it only when complete, so a cut upload leaves no partial file and never destroys the file it overwrites (a plain POST writes straight to the target) |
| Chunked upload | same POST with `X-File-Chunk-Offset` / `X-File-Total-Size` headers per chunk; server finalizes on the last chunk. Chunk mode does not create missing parent folders. A large upload creates its own parent folder; a folder upload creates its whole tree first; "Upload files" creates the folder only when its listing reports it missing, best-effort |
| Pause upload | `POST /api/resources/pause?path=<p>&source=<S>` (preserves the server-side partial for resume) |
| New folder   | `POST /api/resources?path=<p>&source=<S>&isDir=true` (409 if the path exists) |
| Delete       | `DELETE /api/resources?path=<p>&source=<S>`                               |
| Move / copy  | `PATCH /api/resources`, JSON `{action, items:[{fromSource,fromPath,toSource,toPath}], overwrite, rename}` |
| Search       | `GET /api/tools/search?query=<q>&sources=<S>&scope=<base/>` → JSON array  |
| Disk usage   | `GET /api/settings/sources` → per-source `usedAlt` / `total`             |
| Shares       | `GET /api/share/list`, `GET/POST /api/share`, `DELETE /api/share?hash=…`  |
| Settings     | `GET /api/settings` (admin-only capabilities/branding; degrades on 403)   |

All authenticated requests send the JWT in the `Authorization: Bearer <jwt>`
header. Token renewal is handled by an interceptor that performs at most one
renew + replay per request. Public share pages are served at
`/public/share/<hash>`.

## Project layout

```
lib/
  main.dart
  l10n/
    app_en.arb                   # English source strings (gen_l10n template)
    app_localizations*.dart      # generated — do not edit by hand
  src/
    app.dart                     # MaterialApp + auth gate (setup/lock/source/browser)
    api/
      models.dart                # FbResource, FbUser, FbUsage, FbShare, FbSource,
                                 #   FbServerCaps/FbTusConfig, FbSearchResult
      filebrowser_client.dart    # HTTP client: auth/renew, sources, list, download,
                                 #   bundle, upload, move/copy, search, usage,
                                 #   shares, settings, checksum
      share_link.dart            # public share-link URL builder
    auth/
      secure_store.dart          # Keystore-backed credential storage
      auth_controller.dart       # biometric gate + direct login + JWT lifecycle
    data/
      preferences_store.dart     # typed non-secret UI prefs (sort order, source)
      local_tree.dart            # SAF folder pick + walk + ranged reads (channel)
    transfers/
      transfer_record.dart       # transfer model + progress state
      transfer_service.dart      # background_downloader wrapper + updates
      upload_source.dart         # upload from a file path or a content URI
      chunked_upload_task.dart   # resumable chunked uploads (ChunkReader)
    ui/
      login_screen.dart          # first-run setup, biometric lock, SourceSelectScreen
      ametsuyu_theme.dart        # light and dark themes, avatar, and empty states
      browser_screen.dart        # folder navigation and selection
      resource_view.dart         # file lists, grids, and previews
      breadcrumbs.dart           # path breadcrumb bar
      selection_controller.dart  # multiselect state
      batch_ops.dart             # batch copy/move/delete/download
      item_actions.dart          # shared per-item flows (download/open-with/
                                 #   share/rename/delete) + viewer action menu
      share_actions.dart         # pure share-method availability rules
      destination_picker.dart    # folder picker for copy/move
      search_screen.dart         # search within the source
      file_details_sheet.dart    # details + on-demand checksum
      status_screen.dart         # disk usage / user / server caps
      shares_screen.dart         # list/delete shares
      share_dialog.dart          # create share link (password/expiry)
      upload_conflict.dart       # overwrite/skip/keep-both resolution
      transfers_screen.dart      # live upload/download progress
      image_gallery_screen.dart  # zoomable photo viewer
      video_player_screen.dart   # in-app video playback
      text_viewer_screen.dart    # selectable monospace text preview
      error_display.dart         # copyable error view + retry
```

## Dependencies

| Package                   | Purpose                                               |
| ------------------------- | ----------------------------------------------------- |
| `dio`                     | HTTP client + interceptors (auth/renew)               |
| `cached_network_image`    | Gallery thumbnails / image caching                    |
| `photo_view`              | Zoomable image viewer                                  |
| `video_player` + `chewie` | In-app video playback                                 |
| `flutter_secure_storage`  | Keystore-backed credential storage                    |
| `local_auth`              | Biometric / device-credential unlock                  |
| `background_downloader`   | Foreground-service uploads/downloads + notifications; folder picker (tree URI) |
| `provider`                | State management / DI                                 |
| `file_picker`             | File picking + download save-location picker          |
| `open_filex`              | Open-with hand-off to native apps                     |
| `share_plus`              | System share sheet: share-link URLs + sending file copies |
| `shared_preferences`      | Typed non-secret UI preferences (sort order, source)  |
| `receive_sharing_intent`  | Share-into-app (SEND / SEND_MULTIPLE)                 |
| `path` / `path_provider`  | Path utilities + app directories                      |

## Build and run

Use Flutter 3.44.4 with Dart 3.12 and the Android SDK.
To run the app on an Android device or emulator, connect the device and run these commands.

```bash
flutter pub get
flutter analyze
flutter test
flutter run
```

To build an APK for local testing, run `flutter build apk --debug`.
Flutter writes the file to `build/app/outputs/flutter-apk/app-debug.apk`.

## Development & testing

A `Makefile` wraps the common workflows (it prepends `$HOME/flutter/bin` to PATH
when flutter isn't already resolvable):

| Target         | What it does                                                      |
| -------------- | ---------------------------------------------------------------- |
| `make get`     | `flutter pub get`                                                |
| `make analyze` | static analysis                                                  |
| `make test`    | unit + widget tests (no server; integration tag excluded)        |
| `make ci`      | `get` + `analyze` + `test` — mirrors the PR `unit` gate           |
| `make serve`   | boot the official quantum test server on `:8080`                 |
| `make e2e`     | serve + run the integration-tagged tests, then stop the server   |
| `make clean`   | `flutter clean` + drop the test-server work dir                  |

- **Unit / widget tests** live under `test/` and run with a bare `flutter test`.
- **Integration tests** (`test/integration/quantum_api_test.dart`, tagged
  `@Tags(['integration'])`) are pure-Dart API tests with no emulator: they point a
  real `FileBrowserClient` at a running quantum server (`FB_TEST_URL`, default
  `http://localhost:8080`) and exercise the migrated contracts end-to-end — login,
  list, mkdir, upload, single + bundle download, checksum, copy/move/rename,
  delete, 409 conflict, search, and share create/list/delete. They are
  skip-by-default (`dart_test.yaml`) so a normal `flutter test` needs no server;
  opt in with `flutter test --tags integration --run-skipped`.
- **`tool/serve.sh {setup|run}`** downloads the official quantum release binary,
  writes a config, seeds a small data tree, and runs the server on `:8080`. All
  artifacts land under the gitignored `.quantum-test/`.
- **GitHub Actions** (`.github/workflows/ci.yml`) runs on push/PR: a fast `unit`
  job (pub get → analyze → `flutter test --exclude-tags integration`) and an
  `integration` job that boots the quantum server via `tool/serve.sh` and runs the
  integration-tagged tests against it.
- **Localization** (`gen_l10n`): all user-facing strings live in
  `lib/l10n/app_en.arb`; `flutter pub get` / `flutter gen-l10n` generates
  `lib/l10n/app_localizations*.dart` (config in `l10n.yaml`). To add a locale,
  copy `app_en.arb` → `app_<locale>.arb` (for example, `app_de.arb`), translate the
  values (keep the keys and `{placeholders}`), and re-run `flutter gen-l10n` —
  the new locale is picked up automatically via
  `AppLocalizations.supportedLocales`. Widget tests wrap screens with
  `test/support/l10n.dart`'s `l10nWrap(...)` so the delegates are installed.

## Android configuration (already present)

`android/app/src/main/AndroidManifest.xml` ships with:

- Permissions: `INTERNET`, `USE_BIOMETRIC`, `POST_NOTIFICATIONS`,
  `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_DATA_SYNC` (the last two for the
  `background_downloader` foreground service).
- **Share-into-app intent filters** on `MainActivity`: `SEND` and `SEND_MULTIPLE`
  for `image/*`, `video/*`, `audio/*`, and `application/*`.
- A `networkSecurityConfig` that **denies cleartext traffic app-wide** — the
  server URL must be `https://`, except for loopback hosts (`localhost`,
  `127.0.0.1`, and the emulator's `10.0.2.2`), where traffic never crosses a
  network — used by dev setups and the integration tests. Backup and
  device-to-device transfer are likewise disabled (`allowBackup="false"` +
  data-extraction rules), since app storage holds Keystore-wrapped credentials.

The Android app targets devices that run Android 7.0 (API level 24) or later.
The host activity extends `FlutterFragmentActivity` for `local_auth`.

## Compatibility

To play a video, you need download permission for its source.
The player streams the file through the authenticated download endpoint and requests byte ranges when you seek.
Quantum can record playback as a download.
If playback fails to start, tap **Retry**.

Quantum 2.0.2 can omit global permissions from the sign-in token.
The app keeps **Upload files** available when the token omits the create permission.
The server decides whether to accept each upload.
Without a modify permission in the token, the client disables actions such as rename, move, and delete.

If the server rejects a search with HTTP 400, the app filters names in the open folder.
This fallback excludes subfolders. The search screen indicates when it limits results to the open folder.

## Known device-only caveats

- **Chunked uploads run in the app process.** Unlike the single-POST path
  (which rides `background_downloader`'s foreground service), a chunked upload
  needs the app alive; Android may stop it if the app is killed in the
  background. A transport error mid-chunk makes the server discard its partial
  file, so the automatic retry restarts from the beginning — only the graceful
  in-app pause preserves the server-side partial for resume (v1.4.0 has no
  endpoint to query the server's offset).
- **Upload folder** reads the picked folder through SAF (the app's
  `LocalTreeChannel`, Kotlin), not `dart:io`, so no storage permission is
  needed. The folder grant is persisted, so background uploads survive the
  app being closed; grants are released at the next cold start with an empty
  upload queue, and at sign-out. Hidden entries (name starts with `.`, such as
  trashed photos) are skipped. This native code is not unit-tested; check it
  on a device.
- **Downloads / save location** rely on Android SAF and scoped storage; the
  exact destination depends on the folder you grant, and behaviour varies by
  Android version.
- **Share-into-app and open-with** depend on the device's installed apps and
  Android intent routing. Test both flows on your device.
