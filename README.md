<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/brand/logo-mark-white.svg">
    <img src="assets/brand/logo-mark.svg" alt="Rack Hub logo" width="112" height="112">
  </picture>
</p>

<h1 align="center">Rack Hub</h1>

<p align="center">
  <strong>A free, open source Android app for <a href="docs/proxmox.md">Proxmox VE</a>, <a href="docs/proxmox-backup-server.md">Proxmox Backup Server</a>, <a href="docs/portainer.md">Portainer</a> and <a href="docs/komodo.md">Komodo</a>. Manage your virtual machines, containers and backups from your phone.</strong>
</p>

<p align="center">
  <a href="https://github.com/morpheuslord/komo.do-hub/actions/workflows/android.yml"><img src="https://img.shields.io/github/actions/workflow/status/morpheuslord/komo.do-hub/android.yml?branch=main&amp;style=flat-square&amp;label=Android%20CI&amp;labelColor=000&amp;logo=github" alt="Android CI"></a>
  <a href="https://github.com/morpheuslord/komo.do-hub/actions/workflows/codeql.yml"><img src="https://img.shields.io/github/actions/workflow/status/morpheuslord/komo.do-hub/codeql.yml?branch=main&amp;style=flat-square&amp;label=CodeQL&amp;labelColor=000&amp;logo=github" alt="CodeQL"></a>
  <a href="https://github.com/morpheuslord/komo.do-hub/actions/workflows/codacy.yml"><img src="https://img.shields.io/github/actions/workflow/status/morpheuslord/komo.do-hub/codacy.yml?branch=main&amp;style=flat-square&amp;label=Codacy%20scan&amp;labelColor=000&amp;logo=codacy" alt="Codacy scan"></a>
  <a href="https://github.com/morpheuslord/komo.do-hub/actions/workflows/docs.yml"><img src="https://img.shields.io/github/actions/workflow/status/morpheuslord/komo.do-hub/docs.yml?branch=main&amp;style=flat-square&amp;label=Docs&amp;labelColor=000&amp;logo=materialformkdocs" alt="Docs build"></a>
  <a href="https://github.com/morpheuslord/komo.do-hub/actions/workflows/fuzz.yml"><img src="https://img.shields.io/github/actions/workflow/status/morpheuslord/komo.do-hub/fuzz.yml?branch=main&amp;style=flat-square&amp;label=Fuzz&amp;labelColor=000&amp;logo=github" alt="Fuzz tests"></a>
  <a href="https://scorecard.dev/viewer/?uri=github.com/morpheuslord/komo.do-hub"><img src="https://img.shields.io/ossf-scorecard/github.com/morpheuslord/komo.do-hub?style=flat-square&amp;label=OpenSSF%20Scorecard&amp;labelColor=000" alt="OpenSSF Scorecard"></a>
</p>

<p align="center">
  <a href="https://github.com/morpheuslord/komo.do-hub/releases"><img src="https://img.shields.io/github/v/release/morpheuslord/komo.do-hub?include_prereleases&amp;sort=semver&amp;style=flat-square&amp;label=release&amp;labelColor=000&amp;color=333" alt="Latest release"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-Apache--2.0-333?style=flat-square&amp;labelColor=000" alt="License: Apache-2.0"></a>
  <a href="https://flutter.dev"><img src="https://img.shields.io/badge/Flutter-3.50-333?style=flat-square&amp;labelColor=000&amp;logo=flutter&amp;logoColor=fff" alt="Flutter 3.50"></a>
  <a href="docs/install.md"><img src="https://img.shields.io/badge/Android-8.0%2B%20(API%2026)-333?style=flat-square&amp;labelColor=000&amp;logo=android&amp;logoColor=fff" alt="Android 8.0+ (API 26)"></a>
  <img src="https://img.shields.io/badge/platform-Android-333?style=flat-square&amp;labelColor=000" alt="Platform: Android">
  <a href="https://morpheuslord.github.io/komo.do-hub/"><img src="https://img.shields.io/badge/docs-online-333?style=flat-square&amp;labelColor=000&amp;logo=materialformkdocs&amp;logoColor=fff" alt="Documentation"></a>
</p>

<p align="center">
  <a href="https://github.com/morpheuslord/komo.do-hub/releases/latest"><strong>Download</strong></a>
  &nbsp;·&nbsp;
  <a href="https://morpheuslord.github.io/komo.do-hub/"><strong>Documentation</strong></a>
  &nbsp;·&nbsp;
  <a href="CHANGELOG.md"><strong>Changelog</strong></a>
  &nbsp;·&nbsp;
  <a href="SECURITY.md"><strong>Security policy</strong></a>
  &nbsp;·&nbsp;
  <a href="CONTRIBUTING.md"><strong>Contributing</strong></a>
</p>

<p align="center">
  <sub>App by Chiranjeevi G (Morpheuslord) · Called Komodo Hub up to version 2.1.0</sub>
</p>

---

Rack Hub is an Android app that manages the servers you run yourself. It connects straight to them, with no account to create and nothing in between.

| You run | On your Android phone you can |
| --- | --- |
| [Proxmox VE](docs/proxmox.md) | Start, stop, snapshot, back up and migrate virtual machines and containers, open their console, and manage storage and the cluster |
| [Proxmox Backup Server](docs/proxmox-backup-server.md) | Check datastores and jobs, and take files out of a backup |
| [Portainer](docs/portainer.md) | Manage Docker, Swarm, Podman and Kubernetes: stacks, containers, images, logs and a terminal |
| [Komodo](docs/komodo.md) | Watch servers, deploy stacks, run builds, and read logs and alerts |

[Install the APK](docs/install.md) on Android 8.0 or later.

## Why

Komodo, Proxmox and Portainer run your servers, virtual machines and containers, and their web interfaces work best at a desk. When a deploy fails or a server fills its disk, you want to see it and act on it from wherever you are. Rack Hub puts it all in your pocket: what needs attention, the logs behind it, and the steps to fix it, with credentials kept encrypted on the phone and nothing sent anywhere but your own servers.

Rack Hub started as Komodo Hub, an app for Komodo alone. It now treats every system alike. Version 2 is a rewrite in Flutter, built for Android only, for Komodo Core v2 (tested against the v2.4 API). Full guides are on the [documentation site](https://morpheuslord.github.io/komo.do-hub/).

## Screenshots

<p align="center">
  <img src="docs/screenshots/overview_light.png" alt="Komodo overview on Android, with servers, stacks and deployments" width="200"/>
  <img src="docs/screenshots/overview_rack_light.png" alt="Every server in a rack, with its CPU, memory and disk" width="200"/>
  <img src="docs/screenshots/server_detail_light.png" alt="A server with live CPU, memory and disk use" width="200"/>
  <img src="docs/screenshots/stack_detail_light.png" alt="A Komodo stack with its services and deploy buttons" width="200"/>
</p>
<p align="center">
  <img src="docs/screenshots/overview_rack_dark.png" alt="Every server in a rack, dark" width="200"/>
  <img src="docs/screenshots/server_detail_dark.png" alt="Server, dark" width="200"/>
  <img src="docs/screenshots/stacks_dark.png" alt="Stacks, dark" width="200"/>
  <img src="docs/screenshots/deployment_detail_dark.png" alt="Deployment, dark" width="200"/>
</p>

<p align="center">
  <img src="docs/screenshots/control_center_light.png" alt="Komodo, Proxmox and Portainer servers side by side" width="200"/>
  <img src="docs/screenshots/pve_home_light.png" alt="A Proxmox VE cluster on an Android phone" width="200"/>
  <img src="docs/screenshots/pve_guest_light.png" alt="A Proxmox VE virtual machine on an Android phone" width="200"/>
  <img src="docs/screenshots/pve_storage_light.png" alt="Proxmox VE storage on an Android phone" width="200"/>
</p>
<p align="center">
  <img src="docs/screenshots/pbs_home_dark.png" alt="Proxmox Backup Server on an Android phone, dark" width="200"/>
  <img src="docs/screenshots/pdm_home_dark.png" alt="Proxmox Datacenter Manager on an Android phone, dark" width="200"/>
  <img src="docs/screenshots/portainer_home_dark.png" alt="Portainer environments on an Android phone, dark" width="200"/>
  <img src="docs/screenshots/portainer_kube_dark.png" alt="A Kubernetes cluster in Portainer on an Android phone, dark" width="200"/>
</p>

The pictures show sample servers.

## What it does

**[Control center](docs/control-center.md):** every Komodo, Proxmox and Portainer server side by side, several of each, with its state and figures. Change any detail of a saved server; the app tests it before it replaces what works.

### Komodo on Android

- **Overview:** servers, stacks and deployments at a glance, what needs attention, every server's CPU, memory and disk, and recent activity.
- **Live drawings:** your servers in a rack, a server with its lid off, a stack as a frame of containers and a deployment on its stand. The fan, memory sticks, disk bays, lamps and doors show the same readings and states as the bars and labels next to them.
- **Servers:** live CPU, memory, disk, swap, network and load, CPU and memory history (1 hour to 1 week), disks, system information, what runs on the server, an interactive terminal, and steps for all its containers (start, restart, pause, stop, prune).
- **Stacks:** deploy, restart, stop, start, pause, pull, deploy if changed and destroy, per-service logs, terminal and restart, image updates and commits not yet deployed.
- **Containers:** every container on every server, grouped and filterable, with status, health, ports, networks, volumes, labels, live stats, inspect, logs and terminal.
- **Deployments, builds, repos, procedures, actions, resource syncs, swarms, builders and alerters:** their state, details and main steps, like running a build or a procedure.
- **Updates:** everything that ran, live as it happens, with the logs of each stage.
- **Alerts:** open and resolved alerts with what they are about.
- **Logs:** tail, follow, search, timestamps and wrap.
- **Search** across every resource and container.
- **Several Komodo Cores**, with quick switching.

### Proxmox VE, Backup Server and Datacenter Manager on Android

The web interfaces of [Proxmox VE](docs/proxmox.md), [Backup Server](docs/proxmox-backup-server.md) and [Datacenter Manager](docs/proxmox.md#proxmox-datacenter-manager), page by page:

- **Virtual machines and containers:** create, change, clone, migrate, snapshot, back up, restore and delete.
- **Terminal and screen:** a terminal on nodes and in containers, and the screen of a virtual machine, with the keys a phone keyboard lacks.
- **Storage and drives:** every storage and its content, uploads, disk health, what each drive reads and writes, ZFS, LVM and Ceph.
- **Backups:** jobs, contents, single files out of a backup, verifying, pruning, copying and tape.
- **Clusters and settings:** nodes, high availability, replication, networks, firewall, users, tokens, permissions, notifications, updates and certificates.

### Portainer on Android

[Portainer](docs/portainer.md) with its Docker, Swarm, Podman and Kubernetes environments:

- **Stacks, containers, images, volumes and networks:** create, change and remove, with logs, a terminal and the files inside.
- **Swarm:** services, configs, secrets and machines.
- **Kubernetes:** apps, pods, Helm, namespaces, nodes and the YAML of any object.
- **Portainer itself:** users, teams, registries, environments, edge stacks, settings and backup.

### Everywhere

- **Light and dark themes**, in black and white. Colour marks state (healthy, busy, warning, failed) and tells CPU, memory and disk apart.
- **Long running steps** are followed to the end: the app tells you when one finished or failed, with a link to its log.
- **Only what works:** the app shows what the server offers and your account may do.

## Sign in

Choose the system first; each has a sign-in page of its own. Komodo offers three ways:

| Method | What is stored on the phone | Notes |
| --- | --- | --- |
| **API key** | The key and secret | Create one in Komodo under your profile. |
| **Username and password** | The username, the password and the session token | TOTP second factor supported. The app signs in again by itself when the session ends. |
| **Signing key** | The Ed25519 private key | Most secure: the secret is never sent. Create the key pair on the phone, then add its public key in Komodo with **Post-quantum enrolled** turned off. You can also paste an existing private key. |

Whatever you pick is stored encrypted with a key in the Android Keystore, and you enter it once: the app signs back in to a saved server by itself after a timeout, a network drop or a sign out. It asks again only when Komodo refuses what is saved, or wants a one-time code.

For the other systems, the app asks the server which ways it offers:

| System | Ways to sign in |
| --- | --- |
| **Proxmox VE, Backup Server, Datacenter Manager** | Username and password in any realm (PAM, the server's own, LDAP, Active Directory), with a one-time code, Yubico key or recovery key; OpenID in the phone's browser; API token |
| **Portainer** | Username and password (its own accounts, LDAP, Active Directory); access token, also for accounts that use OAuth |

On Proxmox accounts with a second factor, the app can make an API token for itself, so you aren't asked for a code each time. You choose what it may do, and it ends after a year unless you pick another time. Passkeys work only on the server's own web address. See [Connect to Proxmox and Portainer](docs/connect-systems.md).

With Komodo, interactive terminals and live updates need an API key or a password session. With a signing key the app refreshes on a timer and runs terminal commands one at a time.

## Security

- **Encrypted storage:** credentials and settings are encrypted with a key held in the Android Keystore (`flutter_secure_storage`). Backups and device transfers are turned off, so nothing leaves the phone.
- **TLS:** only Android's system certificate authorities are trusted. For a self-signed certificate the app shows its SHA-256 fingerprint, and once you trust it, it accepts that one certificate for that server only (certificate pinning).
- **Plain HTTP** is refused unless you turn on "Allow unencrypted HTTP" for that server, after a warning.
- **No redirects** are followed with credentials, so they can't be sent to another address.
- **App lock** with fingerprint, face or the device PIN, locking again after a time you choose.
- **Screen privacy** is on by default: the app is hidden in recent apps and screenshots are blocked.
- **Release builds** are obfuscated: Dart with `--obfuscate --split-debug-info`, Java and Kotlin with R8, which also strips Android log calls.
- **Destructive steps** ask first and name the server they run on. Those that delete data, like deleting a virtual machine or pruning volumes, ask you to type the name.
- No analytics, no tracking, no third-party services. The app talks only to the servers you add.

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

Publishing a GitHub release or pre-release runs `.github/workflows/release.yml`. It builds the signed, obfuscated APKs (one per CPU type) and the app bundle from the release's tag, and attaches them to the release with a `SHA256SUMS` file. The tag must match the version in `pubspec.yaml`: tag `v2.0.0` for `version: 2.0.0+20`, or `v2.2.0-beta.1` for `version: 2.2.0-beta.1+23`. It needs the four signing secrets above and stops without them, because a debug-signed APK can't be updated by the next release. To build a release that already exists, run the **Release** workflow from the Actions tab and enter its tag.

## Project structure

```text
lib/
  core/        API client, signing, websockets, models, encrypted storage, app lock
  state/       Riverpod state: session, data queries with auto refresh, running steps, settings
  ui/          theme tokens, theme, shared widgets, live drawings
  features/    one folder per group of Komodo screens
  systems/     everything else: what systems share (core, forms, areas, ui) and pve, pbs, pdm and portainer
android/       Android project: manifest, network security config, R8 rules, icons
assets/api/    Portainer's and Docker's API descriptions, shortened
test/          unit tests and screen tests against fake servers
```

## Moving from Komodo Hub or Komodo Manager

Rack Hub has its own app ID, `com.morpheuslord.rackhub`, so it installs next to Komodo Hub 2.x and Komodo Manager 1.x instead of updating them, and it can't read their data.

1. If you sign in with a signing key that exists only in Komodo Hub, [export it](docs/connect.md#back-up-a-signing-key).
2. Install Rack Hub and add your servers again.
3. Check that they connect, then uninstall the old app.

## Documentation

The [documentation site](https://morpheuslord.github.io/komo.do-hub/) covers installing the APK, connecting to each system, every feature, the security model, building from source and releasing. Its source is in [`docs/`](docs/) and it is built with MkDocs.

## License

Apache License 2.0, see [LICENSE](LICENSE).

The fonts Space Grotesk and Space Mono are under the SIL Open Font License (`assets/fonts/OFL.txt`). Icons are [Lucide](https://lucide.dev) (ISC). `assets/api/portainer.json` is made from Portainer's API description (zlib) and Docker's (Apache-2.0), see [`assets/api/NOTICE.txt`](assets/api/NOTICE.txt). The Rack Hub logo in `assets/brand/` is this project's own mark. Komodo, Proxmox and Portainer are the names of their owners' products, and Rack Hub is not affiliated with, endorsed by or sponsored by any of them.

## Credits

- **App:** [Chiranjeevi G (Morpheuslord)](https://github.com/morpheuslord)
- **Komodo and its API:** [the Komodo team](https://komo.do)
- **Proxmox and its APIs:** [Proxmox Server Solutions GmbH](https://www.proxmox.com)
- **Portainer and its API:** [Portainer.io](https://www.portainer.io)
- **Built with:** [Claude Code](https://claude.com/claude-code) by Anthropic. Version 2.0.0, the Flutter rewrite, was written with Claude Code's help, and Chiranjeevi G directed, reviewed and maintains it. The main commits it helped write carry a `Co-Authored-By: Claude Code` line.
