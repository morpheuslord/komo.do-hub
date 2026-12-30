# Komodo Hub

Komodo Hub is an Android app for [Komodo](https://komo.do), the self-hosted manager for Docker servers, stacks, deployments and builds. It lets you watch and control your Komodo Core from your phone.

The Komodo API is by the Komodo team. The app is by Chiranjeevi G (Morpheuslord).

<div class="screens only-light" markdown>
<figure markdown>
![Connect screen](screenshots/login_light.png)
<figcaption>Connect</figcaption>
</figure>
<figure markdown>
![Overview](screenshots/overview_light.png)
<figcaption>Overview</figcaption>
</figure>
<figure markdown>
![Every server in a rack](screenshots/overview_rack_light.png)
<figcaption>Rack</figcaption>
</figure>
<figure markdown>
![Server](screenshots/server_detail_light.png)
<figcaption>Server</figcaption>
</figure>
<figure markdown>
![Stack](screenshots/stack_detail_light.png)
<figcaption>Stack</figcaption>
</figure>
<figure markdown>
![Deployment](screenshots/deployment_detail_light.png)
<figcaption>Deployment</figcaption>
</figure>
<figure markdown>
![Containers](screenshots/containers_light.png)
<figcaption>Containers</figcaption>
</figure>
<figure markdown>
![Container](screenshots/container_detail_light.png)
<figcaption>Container</figcaption>
</figure>
</div>

<div class="screens only-dark" markdown>
<figure markdown>
![Connect screen, dark](screenshots/login_dark.png)
<figcaption>Connect</figcaption>
</figure>
<figure markdown>
![Overview, dark](screenshots/overview_dark.png)
<figcaption>Overview</figcaption>
</figure>
<figure markdown>
![Every server in a rack, dark](screenshots/overview_rack_dark.png)
<figcaption>Rack</figcaption>
</figure>
<figure markdown>
![Server, dark](screenshots/server_detail_dark.png)
<figcaption>Server</figcaption>
</figure>
<figure markdown>
![Stack, dark](screenshots/stack_detail_dark.png)
<figcaption>Stack</figcaption>
</figure>
<figure markdown>
![Deployment, dark](screenshots/deployment_detail_dark.png)
<figcaption>Deployment</figcaption>
</figure>
<figure markdown>
![Containers, dark](screenshots/containers_dark.png)
<figcaption>Containers</figcaption>
</figure>
<figure markdown>
![Container, dark](screenshots/container_detail_dark.png)
<figcaption>Container</figcaption>
</figure>
</div>

## Why it exists

Komodo has a web interface, and it works on a phone browser. But when a deploy fails at night or a container falls over while you are away from a desk, you want something quicker: open an app, see what is wrong, read the log, restart the thing, and go back to what you were doing.

Komodo Hub is that app. It talks to the Komodo Core API directly. There is no server of its own in between, and no account to create.

## Why a rewrite

The first version, Komodo Manager 1.x, was a React app wrapped for Android with Capacitor. Version 2 is a new app written in Flutter, for Android only, for Komodo Core v2. It was tested against the v2.4 API.

The rewrite had two goals:

- **Keep up with Komodo.** Komodo v2 brought Docker Swarm support and two-factor sign-in, and v2.4 added signing keys. The new app is built against the v2 API.
- **A stricter security model.** An app that holds keys to your servers should protect them. Credentials are encrypted with a key in the Android Keystore, backups are off, only system certificate authorities are trusted, a self-signed certificate is accepted only after you pin it, and release builds are obfuscated. See [Security model](security.md).

Version 2 has a new app ID, `com.morpheuslord.komodohub`, so it installs next to the 1.x app instead of replacing it. Add your server again in the new app, then uninstall the old one.

## What you can do with it

- See servers, stacks and deployments at a glance, with what needs attention.
- See your servers, stacks and deployments as live drawings.
- Watch a server's CPU, memory, disk, network and load, now and over time.
- Deploy, restart, stop, start, pause and pull stacks and deployments.
- Read and follow container logs, and open a terminal on a server or container.
- Run builds, procedures, actions and resource syncs.
- Follow updates as they run, and read open and resolved alerts.
- Keep several Komodo Cores and switch between them.

[Features](features.md) lists every screen.

## Credits

Komodo Hub uses the API of [Komodo](https://komo.do), by the Komodo team. The app is by [Chiranjeevi G (Morpheuslord)](https://github.com/morpheuslord). Version 2.0.0, the Flutter rewrite, was built with help from [Claude Code](https://claude.com/claude-code) by Anthropic, with Chiranjeevi G directing, reviewing and maintaining it. The main commits Claude Code helped write carry a `Co-Authored-By: Claude Code` line.

## Where to go next

- [Install](install.md) the APK.
- [Connect to Komodo](connect.md) with an API key, a password or a signing key.
- [Build from source](build.md) if you want to build it yourself.
