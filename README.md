# Komodo Hub

An Android console for [Komodo](https://komo.do): watch and control the servers, stacks, deployments, containers and builds of your Komodo Core from your phone.

**API by the Komodo team · App by Chiranjeevi G (Morpheuslord)**

Komodo Hub 2 is a rewrite in Flutter, built for Android only, for Komodo Core v2 (tested against the v2.4 API).

**Documentation:** [morpheuslord.github.io/komo.do-hub](https://morpheuslord.github.io/komo.do-hub/)

---

## Screenshots

<p align="center">
  <img src="docs/screenshots/login_light.png" alt="Connect screen" width="200"/>
  <img src="docs/screenshots/overview_light.png" alt="Overview" width="200"/>
  <img src="docs/screenshots/server_detail_light.png" alt="Server" width="200"/>
  <img src="docs/screenshots/stack_detail_light.png" alt="Stack" width="200"/>
</p>
<p align="center">
  <img src="docs/screenshots/overview_dark.png" alt="Overview, dark" width="200"/>
  <img src="docs/screenshots/containers_dark.png" alt="Containers, dark" width="200"/>
  <img src="docs/screenshots/container_detail_dark.png" alt="Container, dark" width="200"/>
  <img src="docs/screenshots/server_detail_dark.png" alt="Server, dark" width="200"/>
</p>

---

## What it does

- **Overview:** servers, stacks and deployments at a glance, what needs attention, every server's CPU, memory and disk, and recent activity.
- **Servers:** live CPU, memory, disk, swap, network and load, CPU and memory history (1 hour to 1 week), disks, system information, what runs on the server, an interactive terminal, and steps for all its containers (start, restart, pause, stop, prune).
- **Stacks:** deploy, restart, stop, start, pause, pull, deploy if changed and destroy, per-service logs, terminal and restart, image updates and commits not yet deployed.
- **Containers:** every container on every server, grouped and filterable, with status, health, ports, networks, volumes, labels, live stats, inspect, logs and terminal.
- **Deployments, builds, repos, procedures, actions, resource syncs, swarms, builders and alerters:** their state, details and main steps, like running a build or a procedure.
- **Updates:** everything that ran, live as it happens, with the logs of each stage.
- **Alerts:** open and resolved alerts with what they are about.
- **Logs:** tail, follow, search, timestamps and wrap.
- **Search** across every resource and container.
- **Several Komodo Cores**, with quick switching.
- **Light and dark themes**, in black and white. Colour only marks state: healthy, busy, warning, failed.

Long running steps are followed to the end: the app tells you when a deploy or build finished or failed, with a link to its log.

## Sign in

Pick one of three ways on the connect screen:

| Method | What is stored on the phone | Notes |
| --- | --- | --- |
| **API key** | The key and secret | Create one in Komodo under your profile. |
| **Username and password** | Only the session token | TOTP second factor supported. The password is never saved; sign in again when the session ends. |
| **Signing key** | The Ed25519 private key | Most secure: the secret is never sent. Create the key pair on the phone, then add its public key in Komodo with **Post-quantum enrolled** turned off. You can also paste an existing private key. |

Interactive terminals and live updates need an API key or a password session. With a signing key the app refreshes on a timer and runs terminal commands one at a time.

## Security

- **Encrypted storage:** credentials and settings are encrypted with a key held in the Android Keystore (`flutter_secure_storage`). Backups and device transfers are turned off, so nothing leaves the phone.
- **TLS:** only Android's system certificate authorities are trusted. For a self-signed Komodo certificate the app shows its SHA-256 fingerprint, and once you trust it, it accepts that one certificate for that server only (certificate pinning).
- **Plain HTTP** is refused unless you turn on "Allow unencrypted HTTP" for that server, after a warning.
- **No redirects** are followed with credentials, so they can't be sent to another address.
- **App lock** with fingerprint, face or the device PIN, locking again after a time you choose.
- **Screen privacy** is on by default: the app is hidden in recent apps and screenshots are blocked.
- **Release builds** are obfuscated: Dart with `--obfuscate --split-debug-info`, Java and Kotlin with R8, which also strips Android log calls.
- **Destructive steps** ask first. Those that delete data, like destroying a stack or pruning volumes, ask you to type the name.
- No analytics, no tracking, no third-party services. The app talks only to the Komodo Cores you add.

Found a problem? See [SECURITY.md](SECURITY.md).

## Build

Requirements: Flutter 3.50 or later (stable), Android SDK with platform 36, JDK 17.

```bash
flutter pub get
flutter analyze
flutter test
```

Run on a phone or emulator:

```bash
flutter run
```

Release build, obfuscated:

```bash
flutter build apk --release --obfuscate --split-debug-info=build/symbols --split-per-abi
flutter build appbundle --release --obfuscate --split-debug-info=build/symbols
```

Keep `build/symbols` and `build/app/outputs/mapping/release/mapping.txt` private: you need them to read crash stack traces.

### Release signing

Create `android/key.properties` (never commit it):

```properties
storeFile=/absolute/path/to/upload.jks
storePassword=...
keyAlias=...
keyPassword=...
```

Without it a release build is signed with the debug key and is only for testing.

The GitHub workflow (`.github/workflows/android.yml`) analyzes, tests and builds the APKs and the app bundle on every push. To sign them in CI, add the repository secrets `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS` and `ANDROID_KEY_PASSWORD`.

### Releases

Publishing a GitHub release or pre-release runs `.github/workflows/release.yml`. It builds the signed, obfuscated APKs (one per CPU type) and the app bundle from the release's tag, and attaches them to the release with a `SHA256SUMS` file. The tag must match the version in `pubspec.yaml`: tag `v2.0.0` for `version: 2.0.0+20`, or `v2.1.0-beta.1` for `version: 2.1.0-beta.1+21`. It needs the four signing secrets above and stops without them, because a debug-signed APK can't be updated by the next release. To build a release that already exists, run the **Release** workflow from the Actions tab and enter its tag.

## Project structure

```
lib/
  core/        API client, signing, websockets, models, encrypted storage, app lock
  state/       Riverpod state: session, data queries with auto refresh, running steps, settings
  ui/          theme tokens, theme, shared widgets
  features/    one folder per screen group
android/       Android project: manifest, network security config, R8 rules, icons
test/          unit tests and screen tests against a fake Komodo
```

## Upgrading from Komodo Manager 1.x

Version 2 is a new app with a new package name (`com.morpheuslord.komodohub`), so it installs next to the old one. Add your server again, then uninstall the old app.

## License

Apache License 2.0, see [LICENSE](LICENSE).

The fonts Space Grotesk and Space Mono are under the SIL Open Font License (`assets/fonts/OFL.txt`). Icons are [Lucide](https://lucide.dev) (ISC).

## Credits

- **Komodo:** [the Komodo team](https://komo.do)
- **App:** [Chiranjeevi G (Morpheuslord)](https://github.com/morpheuslord)
