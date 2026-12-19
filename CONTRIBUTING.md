# Contribution guide

Ametsuyu Files connects to FileBrowser Quantum and OpenCloud on Android.

## Setup

Use Flutter 3.44.4 with Dart 3.12 to match CI.
If `flutter` isn't on your `PATH`, the Makefile checks `$HOME/flutter/bin`.

```bash
make get       # flutter pub get
make analyze   # static analysis (must be clean)
make test      # unit + widget tests (no server needed)
make ci        # Check dependencies, analysis, app tests, and monitor tests.
```

## Integration tests

Run the integration suites against local test servers. The unit and widget tests in `make test` run without a server.

```bash
make e2e FB_TEST_VERSION=1.4.0
make e2e FB_TEST_VERSION=2.0.2
make e2e-opencloud
```

Each command verifies the server binary, starts the server, runs the tests, and stops the server.
For OpenCloud 9.1.2, use Linux x86-64 and keep port `19200` and the default OpenCloud service ports available.

## Pull requests

- Resolve all issues from `flutter analyze`. See [analysis options](analysis_options.yaml).
- Add widget tests for UI changes and integration tests for API changes.
- Wait for all five checks to pass. CI runs analysis and tests, two Quantum suites, the OpenCloud suite, and an Android ARM64 build.
- Update `CHANGELOG.md` under the upcoming version's section when your change
  is user-visible.

## Releases (maintainers)

In your pull request, increase the version and build number in `pubspec.yaml`. Add a matching `## x.y.z` section to `CHANGELOG.md`.
After the merge to `main`, the release workflow repeats the checks and signs the tested APK.
It publishes the APK and checksum under `vx.y.z` with the changelog section as release notes.
The workflow skips an existing tag, even if you increase the build number after `+`.
