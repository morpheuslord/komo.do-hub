---
title: "Rack Hub: Android app for Proxmox, Portainer and Komodo"
description: "Free, open source Android app to manage Proxmox VE, Proxmox Backup Server, Portainer and Komodo from your phone: consoles, containers, backups, logs."
---

# Rack Hub, an Android app for Proxmox, Portainer and Komodo

Rack Hub is a free, open source Android app for the servers you run yourself. It manages [Proxmox VE](proxmox.md), [Proxmox Backup Server](proxmox-backup-server.md), [Portainer](portainer.md) and [Komodo](komodo.md) from your phone, all in one place.

[Install the app](install.md){ .md-button .md-button--primary }
[See the source](https://github.com/morpheuslord/komo.do-hub){ .md-button }

<div class="screens" markdown>
<figure markdown>
![The page where you choose a system in Rack Hub: Komodo, Proxmox or Portainer](screenshots/choose_system_light.png){ .only-light }
![The page where you choose a system in Rack Hub: Komodo, Proxmox or Portainer, dark theme](screenshots/choose_system_dark.png){ .only-dark }
<figcaption>Choose a system</figcaption>
</figure>
<figure markdown>
![Proxmox, Portainer and Komodo servers side by side in the control center of Rack Hub](screenshots/control_center_light.png){ .only-light }
![Proxmox, Portainer and Komodo servers side by side in the control center of Rack Hub, dark theme](screenshots/control_center_dark.png){ .only-dark }
<figcaption>Control center</figcaption>
</figure>
<figure markdown>
![A Proxmox VE cluster in Rack Hub](screenshots/pve_home_light.png){ .only-light }
![A Proxmox VE cluster in Rack Hub, dark theme](screenshots/pve_home_dark.png){ .only-dark }
<figcaption>Proxmox VE</figcaption>
</figure>
<figure markdown>
![A virtual machine on Proxmox VE in Rack Hub](screenshots/pve_guest_light.png){ .only-light }
![A virtual machine on Proxmox VE in Rack Hub, dark theme](screenshots/pve_guest_dark.png){ .only-dark }
<figcaption>Virtual machine</figcaption>
</figure>
<figure markdown>
![Proxmox Backup Server in Rack Hub](screenshots/pbs_home_light.png){ .only-light }
![Proxmox Backup Server in Rack Hub, dark theme](screenshots/pbs_home_dark.png){ .only-dark }
<figcaption>Backup Server</figcaption>
</figure>
<figure markdown>
![A Docker host managed through Portainer in Rack Hub](screenshots/portainer_docker_light.png){ .only-light }
![A Docker host managed through Portainer in Rack Hub, dark theme](screenshots/portainer_docker_dark.png){ .only-dark }
<figcaption>Portainer</figcaption>
</figure>
<figure markdown>
![A Kubernetes cluster managed through Portainer in Rack Hub](screenshots/portainer_kube_light.png){ .only-light }
![A Kubernetes cluster managed through Portainer in Rack Hub, dark theme](screenshots/portainer_kube_dark.png){ .only-dark }
<figcaption>Kubernetes</figcaption>
</figure>
<figure markdown>
![The Komodo overview in Rack Hub](screenshots/overview_light.png){ .only-light }
![The Komodo overview in Rack Hub, dark theme](screenshots/overview_dark.png){ .only-dark }
<figcaption>Komodo</figcaption>
</figure>
</div>

It was called Komodo Hub up to version 2.1.0. Rack Hub installs as a new app, so [add your servers again](install.md#moving-from-komodo-hub-or-komodo-manager) when you move to it.

## Pick your system

| You run | What the app does with it |
| --- | --- |
| [Proxmox VE](proxmox.md) | Virtual machines and containers, snapshots, backups, storage, drives, clusters and the console. [Datacenter Manager](proxmox.md#proxmox-datacenter-manager) too. |
| [Proxmox Backup Server](proxmox-backup-server.md) | Datastores, backups and the files in them, jobs, tape and settings. |
| [Portainer](portainer.md) | Docker, Swarm, Podman and Kubernetes: stacks, containers, images, logs, a terminal and Helm. |
| [Komodo](komodo.md) | Servers, stacks, deployments, builds, updates and alerts, live as they happen. |

You can connect several of each. The [control center](control-center.md) shows them side by side.

## Why it exists

Komodo, Proxmox and Portainer have web interfaces, and they open in a phone browser. But when a deploy fails at night or a container falls over while you are away from a desk, you want something quicker: open an app, see what is wrong, read the log, restart the thing, and go back to what you were doing.

Rack Hub is that app. It talks to the API of each of your systems directly. There is no server of its own in between, and no account to create.

## Common questions

### What does it cost?

Nothing. The app is free, has no ads and no paid version, and its source code is under the Apache License 2.0.

### Where do I get it, and is there an iPhone version?

You [install the APK](install.md) from the project's GitHub releases. The app is made for Android only.

### Where are my passwords and tokens stored?

On the phone, encrypted with a key in the Android Keystore. They are sent only to the server they belong to. The app has no server of its own and collects no usage data. See the [security model](security.md) and the [privacy policy](privacy.md).

### Can I use it outside my home network?

Yes, if the phone can reach your server. A VPN to your network, such as WireGuard or Tailscale, is the safest way, because your servers stay off the public internet.

### Does it send push notifications?

No. It shows alerts and failed jobs when you open it, and follows a step you started while it is open.

## Why a rewrite

The first version, Komodo Manager 1.x, was a React app wrapped for Android with Capacitor. Version 2 is a new app written in Flutter, for Android only, for Komodo Core v2. It was tested against the v2.4 API.

The rewrite had two goals:

- **Keep up with Komodo.** Komodo v2 brought Docker Swarm support and two-factor sign-in, and v2.4 added signing keys. The new app is built against the v2 API.
- **A stricter security model.** An app that holds keys to your servers should protect them. Credentials are encrypted with a key in the Android Keystore, backups are off, only system certificate authorities are trusted, a self-signed certificate is accepted only after you pin it, and release builds are obfuscated. See [Security model](security.md).

The app ID is `com.morpheuslord.rackhub`, so Rack Hub installs next to Komodo Hub 2.x and Komodo Manager 1.x instead of replacing them. See [Install](install.md#moving-from-komodo-hub-or-komodo-manager) for moving over.

## Credits

The app is by [Chiranjeevi G (Morpheuslord)](https://github.com/morpheuslord). It uses the APIs of [Komodo](https://komo.do), by the Komodo team; [Proxmox](https://www.proxmox.com), by Proxmox Server Solutions GmbH; and [Portainer](https://www.portainer.io), by Portainer.io. Rack Hub is an independent project and is not affiliated with, endorsed by or sponsored by any of them.

Version 2.0.0, the Flutter rewrite, was built with help from [Claude Code](https://claude.com/claude-code) by Anthropic, with Chiranjeevi G directing, reviewing and maintaining it. The main commits Claude Code helped write carry a `Co-Authored-By: Claude Code` line.
