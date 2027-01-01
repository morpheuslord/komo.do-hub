# Changelog

All notable changes to Rack Hub, called Komodo Hub up to version 2.1.0, are in this file. The format is based on
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses
[Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

Nothing yet.

## [3.0.1] - 2027-01-01

### Added

- Joining a Proxmox VE cluster whose root signs in with a second factor.
  Proxmox takes the code only in a shell, so the app gets the command ready,
  opens the shell of the node, and leaves Enter, the password and the code to
  you. The page of a join that failed for this reason says so and leads there.
- Before a join, the app says when Proxmox would refuse it because the node has
  guests or is in a cluster already.

### Changed

- A failed task says how long ago it failed, on the home pages, in task lists
  and on its own page, and shows its whole error at the top.
- A failure that the server shows to be settled is grey and says why: the same
  step worked later, the guest runs or is off now as it should, or the node is
  in a cluster now. Every other failure stays red. The Updates of Komodo do the
  same for deploys, builds and other steps that worked on a later try.

## [3.0.0] - 2026-12-31

### Added

- Proxmox VE, Proxmox Backup Server and Proxmox Datacenter Manager. Their web
  interfaces, page by page: guests, storage, drives, backups, clusters, networks,
  rights and settings, with a terminal for nodes and containers and the screen
  of virtual machines. Forms come from the server's own API description.
- Portainer with its Docker, Docker Swarm, Podman and Kubernetes environments:
  stacks, containers, images, volumes, networks, services, apps, Helm, users,
  registries, edge stacks and settings, with terminals and the files in volumes.
- A control center with every Komodo, Proxmox and Portainer server side by side,
  several of each. Every detail of a saved server can be changed, and the new
  details are tested before they replace what works.
- Every way to sign in that those systems offer an app: passwords with one-time
  codes, Yubico and recovery keys, API and access tokens, LDAP and Active
  Directory, and OpenID in the phone's browser.
- Sign in without a code on Proxmox: the app can make an API token for itself,
  limited to what you choose, and delete it again. It ends after a year unless
  you choose otherwise.
- Live drawings of nodes, virtual machines, storages, drives and clusters.
- Logs can be saved as a file. Where the server can't search a log, the search
  field looks through the lines on screen.
- A privacy policy, on the documentation site and linked from the connect
  screen and from Settings. It opens in the phone's browser.
- CI checks the app bundle against Google Play's requirements: at least 25% of
  the code shrunk, optimised and obfuscated, 16 KB memory pages and 64-bit
  libraries.

### Changed

- The app starts with a welcome and a page to choose from, where Komodo, Proxmox
  and Portainer look alike. Each system has a sign-in page of its own.
- The control center takes the place of the saved servers screen, and the app
  opens on it. With Komodo servers alone, it opens the last one as before.
- The app is now called Rack Hub, with a new logo and icon, because it manages
  more than Komodo.
- The app ID is `com.morpheuslord.rackhub`, so Rack Hub installs beside Komodo
  Hub instead of updating it, and can't read its data. Add your servers again
  in Rack Hub, then uninstall Komodo Hub. Export a signing key that exists only
  in Komodo Hub first.
- The GitHub repository is now `morpheuslord/rack-hub`, and the documentation is at
  <https://morpheuslord.github.io/rack-hub/>.
- Release files are named `rack-hub-<version>-<cpu>.apk` instead of
  `komodo-hub-<version>-<cpu>.apk`.
- Downloads are about 1.7 MB smaller: icon weights the app never draws are left
  out.
- The sign-in pages say where a sign-in goes: saved encrypted on the phone and
  sent only to the server you add. The app used to say that secrets never
  leave the phone, which is true only of signing keys.
- The credits name the makers of Komodo, Proxmox and Portainer, and say that
  the app is not affiliated with them.

### Fixed

- Servers with a self-signed certificate can be added. The connection
  failed with "TLS handshake failed" instead of offering to trust the
  certificate.
- One saved server that can't be read no longer hides the others.

### Security

- A server with a pinned certificate accepts only that certificate. Before, one
  from any authority Android trusts was accepted too. When the certificate
  changes, the app warns instead of asking as if it were the first time.
- App lock keeps a connected keyboard and screen readers out of the screen
  underneath, and setting the phone's clock back no longer puts it off. A
  prompt that only covers the app no longer locks it.
- A sign-in waiting for its one-time code is dropped when the address is
  changed, so its session can't go to another server.
- A saved password, key or token goes to a changed address only after you
  confirm that it is still the same system.
- Output in a terminal can no longer freeze the app.
- Sign-in answers and lines of command output have a size limit.
- Error messages no longer repeat a key or secret that can't be sent.
- A container's inspect output hides environment values and other secrets until
  you ask for them.
- An exported signing key is marked as sensitive on the clipboard, and is
  cleared from it also when the minute ends while the app is in the background.

## [2.1.0] - 2026-12-31

### Added

- Replace the whole compose file or environment of a stack with a file from
  the phone, such as a `.yaml` or `.env`, when creating or editing one. Undo
  brings the old text back. Uses Android's file picker, with no storage
  permission.
- The number of lines and the size of the text above the stack editor.
- Why a stack or deployment is down, in the lists and on its screen.
- Live drawings of servers, stacks, deployments and containers, in both
  themes. The overview shows every server in a rack: tap one to pull it out
  and bring its card to the top. A server's screen shows it with its lid off,
  with its fan, memory sticks, disk bays and cable reading CPU, memory, disks
  and connection. A stack is a frame of containers, one for each service, and
  a deployment stands alone with its ports and volumes.
- Small drawings of the state in the lists of servers, stacks, deployments,
  services and containers.
- The overview counts servers, stacks and deployments as rows of small
  containers too. Every bar, figure and chart from before is still there.

### Changed

- Down no longer counts as unhealthy. A stack or deployment that was taken
  down or stopped on purpose is grey, has its own count on the overview and
  isn't under Needs attention.
- Red is for outages: a server or its Docker that can't be reached, a failed
  deploy or start, and containers that ended with an error. Stacks on an
  unreachable server now count as unhealthy; before, they weren't counted.

## [2.0.1] - 2026-12-29

### Added

- The app signs back in to saved servers by itself, for every way to sign in:
  when it starts, when you tap a saved server (also after signing out), and
  when a session ends while you use it. The interrupted request is repeated.
- When Komodo refuses what is saved, or wants a one-time code, the app asks
  only for that part, with the address, name, method and username filled in.

### Changed

- The password of a username and password sign-in is now kept with the
  server, encrypted like API keys and signing keys. Before, only the session
  token was. Servers saved by an earlier build ask for the password once more.
- Signing out keeps a server's sign-in saved for all three methods. Removing
  the server deletes it.

### Fixed

- A timeout or a lost network no longer ends a session or drops what is saved.
  Tapping a saved server that can't be reached says so and offers a retry.
- One refused request no longer signs you out: the app checks with Komodo
  first. A wrong phone clock isn't taken for a refused signing key.
- After a wrong password the connect screen asked for a one-time code.

## [2.0.0] - 2026-12-23

A rewrite from scratch in Flutter, for Android only, for Komodo Core v2
(tested against the v2.4 API). It replaces the React, TypeScript and Capacitor
app of 1.x. Built with help from Claude Code by Anthropic.

### Added

- Three ways to sign in: an API key, a username and password (with TOTP) that
  keeps only the session token, or an Ed25519 signing key created on the phone
  or pasted in, so the secret is never sent.
- Several Komodo Cores with quick switching.
- Overview of servers, stacks and deployments, what needs attention, every
  server's CPU, memory and disk, and recent activity.
- Servers: live CPU, memory, disk, swap, network and load, history from 1 hour
  to 1 week, disks, system information and steps for all of a server's
  containers.
- Stacks: create a stack, edit its compose file, environment and settings,
  save and redeploy, plus deploy, restart, stop, start, pause, pull, deploy if
  changed and destroy, per-service logs, terminals and restarts.
- Deployments: create, edit, deploy and delete.
- Builds, repos, procedures, actions, resource syncs, swarms, builders and
  alerters: their state, details and main steps, like running a build,
  refreshing a cache, pruning builders or cancelling a run.
- Containers on every server, grouped and filterable, with status, health,
  ports, networks, volumes, labels, live stats, inspect, logs and terminal.
- Interactive terminals over Komodo's websocket, with a row of keys a phone
  keyboard lacks. The app lists the target's terminals, opens one, lets you
  pick among several, or creates one when there is none. With a signing key,
  commands run one at a time instead.
- Updates as they happen, with the logs of each stage, and alerts.
- Logs with tail, follow, search, timestamps and wrap, and search across every
  resource and container.
- Long running steps followed to the end, with a link to their log.
- Light and dark themes in black and white, with colour only for state and
  for the series in charts.
- Security: credentials encrypted with an Android Keystore key, no backups or
  device transfers, system certificate authorities only with per-server
  certificate pinning for self-signed Cores, plain HTTP only when turned on
  for that server, no redirects with credentials, app lock with fingerprint,
  face or PIN, and screen privacy on by default.
- Release builds obfuscated with `--obfuscate` and R8, attached to GitHub
  releases as per-ABI APKs, an app bundle and `SHA256SUMS`, each signed with
  Sigstore and with SLSA build provenance.
- A documentation site built with MkDocs, a new logo and app icon, and a
  README with badges.
- CodeQL, Codacy (detekt, Opengrep, Markdownlint and Dart Analyzer), OpenSSF
  Scorecard, fuzz tests of everything the app reads from Komodo or from you,
  and Dependabot updates.

### Changed

- The app needs Android 8.0 (API 26) or later.
- The app ID is `com.morpheuslord.komodohub`, so 2.0.0 installs beside 1.x
  rather than over it.
- Live updates and refreshes replace 1.x's fixed 3 second polling. The refresh
  time is a setting.

### Removed

- The React, TypeScript and Capacitor app.

### Fixed

- Terminals failed to open with "not upgraded to websocket": Komodo needs the
  terminal query with literal brackets, which the app now sends.
- Opening a terminal on a server with none failed with "No terminal for
  Server": the app now offers to create one.
- A very large number (like `1e400`) in any field from Komodo crashed the
  screen that showed it.
- A terminal list entry with an unexpected name, command or creation time
  crashed the terminal screen.
- An error from Komodo with an empty message showed an empty banner.

### Security

- Every workflow pins its actions to commit SHAs, keeps its token to the
  permissions it needs, and passes zizmor. Only the Release workflow uses the
  signing key, from the `release` environment.
- The docs toolchain installs with pinned hashes.

## [1.0.0] - 2026-01-02

First stable release of the React, TypeScript and Capacitor app.

### Added

- Server monitoring of CPU, RAM, disk and network, with 24-hour charts, bulk
  container steps and pruning.
- Container details with ports, logs (100, 500 or 1000 lines), network
  statistics and start, stop and restart.
- Stack deploys, the containers of a stack and stack health.
- Build status and triggers, and repository clone and pull.
- Light and dark themes and refreshing every 3 seconds.

### Fixed

- Navigation text colour, icons, container and server state, port addresses,
  container logs, dialogs, refreshes, a blank screen on the container popup,
  and performance and monitoring stability.

## [0.1.0] - 2025-12-27

First alpha pre-release.

[Unreleased]: https://github.com/morpheuslord/rack-hub/compare/v3.0.1...HEAD
[3.0.1]: https://github.com/morpheuslord/rack-hub/releases/tag/v3.0.1
[3.0.0]: https://github.com/morpheuslord/rack-hub/releases/tag/v3.0.0
[2.1.0]: https://github.com/morpheuslord/rack-hub/releases/tag/v2.1.0
[2.0.1]: https://github.com/morpheuslord/rack-hub/releases/tag/v2.0.1
[2.0.0]: https://github.com/morpheuslord/rack-hub/releases/tag/v2.0.0
[1.0.0]: https://github.com/morpheuslord/rack-hub/releases/tag/1.0.0
[0.1.0]: https://github.com/morpheuslord/rack-hub/releases/tag/0.1.0
