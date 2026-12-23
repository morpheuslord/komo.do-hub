# Build from source

## Requirements

- **Flutter**, stable channel. CI builds with Flutter 3.50.4, so that version is known to work. Use it or a later stable release.
- **Android SDK** with platform 36 (the app compiles against and targets API 36).
- **JDK 17.**

The app supports Android 8.0 (API 26) and later.

## Get the code

```bash
git clone https://github.com/morpheuslord/komo.do-hub.git
cd komo.do-hub
flutter pub get
```

## Check it

The same checks run in CI on every pull request and on pushes to `main`:

```bash
dart format --output=none --set-exit-if-changed lib test
flutter analyze --fatal-infos
flutter test
```

The tests include unit tests for the API client, the models and request signing, and screen tests against a fake Komodo, so you don't need a running Komodo Core for them.

## Run it

With a phone connected over USB debugging, or an emulator running:

```bash
flutter run
```

## Release build

```bash
flutter build apk --release --obfuscate --split-debug-info=build/symbols --split-per-abi
flutter build appbundle --release --obfuscate --split-debug-info=build/symbols
```

This writes one APK per CPU type to `build/app/outputs/flutter-apk/` (`app-arm64-v8a-release.apk`, `app-armeabi-v7a-release.apk`, `app-x86_64-release.apk`) and the bundle to `build/app/outputs/bundle/release/app-release.aab`.

Keep these two private. You need them to read stack traces from an obfuscated build:

- `build/symbols`, the Dart symbol files.
- `build/app/outputs/mapping/release/mapping.txt`, the R8 mapping.

To turn an obfuscated Dart stack trace back into a readable one:

```bash
flutter symbolize -i stacktrace.txt -d build/symbols/app.android-arm64.symbols
```

## Signing

### On your computer

Create `android/key.properties`. It is in `.gitignore`; never commit it.

```properties
storeFile=/absolute/path/to/upload.jks
storePassword=...
keyAlias=...
keyPassword=...
```

If you don't have a keystore yet, `keytool` from the JDK makes one:

```bash
keytool -genkeypair -v -keystore upload.jks -keyalg RSA -keysize 4096 -validity 10000 -alias upload
```

Keep the keystore and its passwords safe. Every later release must be signed with the same key, or phones can't install it as an update.

Without `android/key.properties`, a release build is signed with the debug key and Gradle prints a warning. Such a build is only for testing.

### In GitHub Actions

Add four repository secrets under **Settings**, **Secrets and variables**, **Actions**:

| Secret | Value |
| --- | --- |
| `ANDROID_KEYSTORE_BASE64` | The keystore file, base64 encoded on one line: `openssl base64 -A -in upload.jks` (works on Linux, macOS and Windows with OpenSSL) |
| `ANDROID_KEYSTORE_PASSWORD` | The keystore password |
| `ANDROID_KEY_ALIAS` | The key alias, for example `upload` |
| `ANDROID_KEY_PASSWORD` | The key password |

The workflows write `android/key.properties` from these secrets for the build and delete it and the keystore afterwards.

## CI builds

`.github/workflows/android.yml` runs on pushes to `main`, on pull requests and by hand. It formats, analyzes and tests the code, then builds the obfuscated APKs and the bundle, and keeps them as workflow artifacts for 14 days. The symbol files and the R8 mapping are kept as a separate artifact for 30 days.

With the four signing secrets set, the CI build is signed with the release key. Without them it is signed with a debug key that CI makes on each run, and a warning says so. Those builds are for testing: a phone can't update from one to the next, or to a release.

Flutter is installed in CI by cloning the Flutter repository at the pinned tag, not through a third-party setup action.

## Project layout

```text
lib/
  core/        API client, request signing, websockets, models, encrypted storage, app lock
  state/       Riverpod state: session, data queries with auto refresh, running steps, settings
  ui/          theme tokens, theme, shared widgets
  features/    one folder per screen group
android/       Android project: manifest, network security config, R8 rules, icons
test/          unit tests and screen tests against a fake Komodo
docs/          this documentation site
```

## Docs

This site is built with [MkDocs](https://www.mkdocs.org) and the Material theme, pinned in `docs/requirements.txt`. To preview it, use a virtual environment outside the repository:

```bash
python3 -m venv ~/.venvs/komodo-hub-docs
~/.venvs/komodo-hub-docs/bin/pip install -r docs/requirements.txt
~/.venvs/komodo-hub-docs/bin/mkdocs serve
```

Then open `http://127.0.0.1:8000`. `mkdocs build --strict` writes the site to `site/`, which is ignored by git.

`.github/workflows/docs.yml` builds the site with `mkdocs build --strict` on pull requests that change it, and publishes it to GitHub Pages from `main`.
