---
title: Android app for Proxmox VE
description: "Manage Proxmox VE from an Android phone: virtual machines, containers, snapshots, backups, storage and the console. Free, open source, no account."
social: proxmox
---

# Android app for Proxmox VE

Rack Hub is a free, open source Android app that manages Proxmox VE from your phone. Start or stop a virtual machine, take a snapshot before an update, open the console of a container, restore a backup, or change the settings of the whole cluster. The app connects straight to your server, with no account to create and nothing in between.

[Install the app](install.md){ .md-button .md-button--primary }
[Connect your server](connect-systems.md){ .md-button }

<div class="screens" markdown>
<figure markdown>
![A Proxmox VE cluster in Rack Hub, with its nodes in a rack and the use of CPU, memory and storage](screenshots/pve_home_light.png){ .only-light }
![A Proxmox VE cluster in Rack Hub, with its nodes in a rack and the use of CPU, memory and storage, dark theme](screenshots/pve_home_dark.png){ .only-dark }
<figcaption>Cluster</figcaption>
</figure>
<figure markdown>
![A virtual machine in Rack Hub, with its live figures and power buttons](screenshots/pve_guest_light.png){ .only-light }
![A virtual machine in Rack Hub, with its live figures and power buttons, dark theme](screenshots/pve_guest_dark.png){ .only-dark }
<figcaption>Virtual machine</figcaption>
</figure>
<figure markdown>
![A Proxmox VE storage in Rack Hub, with how full it is and what it holds](screenshots/pve_storage_light.png){ .only-light }
![A Proxmox VE storage in Rack Hub, with how full it is and what it holds, dark theme](screenshots/pve_storage_dark.png){ .only-dark }
<figcaption>Storage</figcaption>
</figure>
</div>

It also manages [Proxmox Backup Server](proxmox-backup-server.md) and [Proxmox Datacenter Manager](#proxmox-datacenter-manager), next to [Portainer](portainer.md) and [Komodo](komodo.md).

## What you need

- A phone or tablet with Android 8.0 or later.
- A Proxmox VE server that the phone can reach, at home, over a VPN or on the internet. The app was built for the API of Proxmox VE 9.3. Not every other version has been tried.
- An account or an API token on that server.

## Set it up

1. [Install the APK](install.md) from GitHub.
2. In the app, tap **Get started**, choose **Proxmox VE** and enter the address you open its web interface at, such as `https://pve.example.com:8006`. For a cluster, one node is enough.
3. Proxmox VE usually comes with a self-signed certificate. Compare the fingerprint the app shows with the one on your server, then trust it.
4. Sign in with a password, an API token or OpenID. [Connect to Proxmox and Portainer](connect-systems.md) explains each way, and which rights to give a token.

## What you can do

The web interface was gone through page by page, so what you find there is here too, arranged for a phone. Forms come from the description the server itself gives of its API. They have every setting that your version knows, and none that it doesn't. **All functions**, at the end of the settings, opens any other call of the API with a form of its own.

- **Overview:** the nodes in a rack, the guests of each node, CPU, memory and storage of the cluster, and what needs a look.
- **Virtual machines and containers:** create, clone, convert to a template, restore and delete. Start, shut down, reboot, pause, hibernate, reset and stop. Hardware, Cloud-Init, options, resources, network, DNS, snapshots, backups, replication, firewall, permissions, notes and the guest agent. Migrate to another node.
- **Console:** the terminal of a node or container, and the screen of a virtual machine, see [Terminals and screens](#terminals-and-screens).
- **Many at once:** start, shut down, suspend or migrate guests by name, tag, pool or node.
- **Nodes:** figures and history, services, network, DNS, hosts, time, certificates and ACME, updates and repositories, firewall, system log, tasks and the subscription.
- **Drives:** each disk with its health and wear, its SMART values, and what reads and writes right now. Create ZFS pools, LVM, LVM-Thin and directories, wipe a disk or set it up with GPT.
- **Storage:** add, change and remove storages of every kind. Upload and download images and templates, look into a backup and take single files out of it.
- **Backups:** jobs, backups of one guest, restore, protect, notes, and which guests no job covers.
- **Cluster:** create or join one, high availability, replication, Ceph with its monitors, OSDs, pools and CephFS, software defined networks, and mappings of hardware.
- **Tasks:** what ran, with its log. From version 3.0.1 a failure says how long ago it was, and turns grey once the server shows that it is settled, such as when the same step worked later.
- **Rights:** users, groups, tokens, two-factor, pools, roles, realms and permissions.
- **Notifications and metric servers.**

## Terminals and screens

A terminal opens on a node and in a container. A virtual machine shows its screen, and its serial console where it has one.

- Type with the phone's keyboard. A row above it has Esc, Tab, Ctrl, Alt, the arrow keys and more, so commands and editors such as `nano` and `vi` work.
- On the screen of a virtual machine, tap to click, drag to drag, and pinch to zoom. The menu can turn the screen into a touchpad. The row of keys also sends Ctrl+Alt+Del, and types text you paste.

## Proxmox Datacenter Manager

<div class="screens" markdown>
<figure markdown>
![Proxmox Datacenter Manager in Rack Hub, with every server it manages](screenshots/pdm_home_light.png){ .only-light }
![Proxmox Datacenter Manager in Rack Hub, with every server it manages, dark theme](screenshots/pdm_home_dark.png){ .only-dark }
<figcaption>Datacenter Manager</figcaption>
</figure>
</div>

The app was built for the API of Datacenter Manager 1.1.

- **Overview:** every server it manages, what uses most, and how tasks ended.
- **Servers:** add, change and remove them, and open their nodes, storages and datastores.
- **Guests across servers:** start, stop, snapshots, settings, and moves to another cluster.
- **Views, folders, networks across servers, subscriptions and automatic installation.**
- **The manager itself:** updates, certificates, network, logs and a terminal.

It has no call to create a guest. Connect the Proxmox VE server itself for that.

## Before something is deleted

Every step that changes something names the server it runs on. Steps that destroy data, such as deleting a guest, wiping a disk or destroying a pool, say what is lost and ask you to type the name. Deleting one backup or snapshot asks too, without the typing.

## What the app can't do

- Set up a passkey or a security key: that works only on the server's own web address.
- Repair ZFS pools, resize partitions and start SMART self tests: the API has no call for them. The terminal does it.

## Common questions

### Is there an official Proxmox app for Android?

Yes. Proxmox publishes its own app, [Proxmox Virtual Environment](https://play.google.com/store/apps/details?id=com.proxmox.app.pve_flutter_frontend), on Google Play. Its listing names a dashboard, power controls, migration, backups, storage content and task history. Rack Hub is an independent project and is not affiliated with Proxmox Server Solutions. It covers the settings of guests, nodes and clusters as well, and manages Backup Server, Portainer and Komodo in the same app.

### Can I open the console of a virtual machine on my phone?

Yes. The app shows the screen of a virtual machine and sends your taps and keys to it, and it opens a terminal on nodes and containers. You don't need a second app for it. See [Terminals and screens](#terminals-and-screens).

### Can I take a snapshot from my phone?

Yes. Open the virtual machine or container, then **Snapshots**. You can take one, go back to it and delete it, if its storage supports snapshots.

### Does it work with two-factor sign-in?

Yes, with one-time codes, Yubico keys and recovery keys. After the first sign-in the app can make an API token for itself, so that it doesn't ask for a code each time. Passkeys work only on the server's own web address.

### Can I join a cluster when root uses two-factor sign-in?

Yes, from version 3.0.1. Proxmox VE takes the code only in a shell, so a join from its web interface or from an app stops with "TFA-enabled login currently works only with a TTY". On the page **Join a cluster**, choose **Join in the shell**. The app gets the `pvecm add` command ready and opens the shell of the node that joins. Press Enter there yourself, then type the root password of the other node and the code. One-time codes, recovery keys and Yubico keys work in the shell, passkeys and security keys don't.

As with every join, the settings of the node are replaced by those of the cluster, and a node with guests can't join.

### How do I reach Proxmox VE away from home?

Use a VPN to your network, such as WireGuard or Tailscale, and connect to the address your server has on it. Your server then stays off the public internet.

More answers, such as what the app costs and where it stores your sign-in, are on the [home page](index.md#common-questions).
