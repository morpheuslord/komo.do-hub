# Proxmox

The app manages three products: **Proxmox VE** (tested against the API of 9.3), **Proxmox Backup Server** (4.2) and **Proxmox Datacenter Manager** (1.1). Their web interfaces were gone through page by page, so what you find there is here too, arranged for a phone.

Forms come from the description the server itself gives of its API. They have every setting that your version knows, and none that it doesn't. **All functions**, at the end of each system's settings, opens any other call of the API with a form of its own.

## Proxmox VE

<div class="screens" markdown>
<figure markdown>
![A cluster](screenshots/pve_home_light.png){ .only-light }
![A cluster, dark](screenshots/pve_home_dark.png){ .only-dark }
</figure>
<figure markdown>
![A virtual machine](screenshots/pve_guest_light.png){ .only-light }
![A virtual machine, dark](screenshots/pve_guest_dark.png){ .only-dark }
</figure>
<figure markdown>
![Storage](screenshots/pve_storage_light.png){ .only-light }
![Storage, dark](screenshots/pve_storage_dark.png){ .only-dark }
</figure>
</div>

- **Overview:** the nodes in a rack, the guests of each node, CPU, memory and storage of the cluster, and what needs a look.
- **Virtual machines and containers:** create, clone, convert to a template, restore and delete. Start, shut down, reboot, pause, hibernate, reset and stop. Hardware, Cloud-Init, options, resources, network, DNS, snapshots, backups, replication, firewall, permissions, notes and the guest agent. Migrate to another node.
- **Console:** the terminal of a node or container, and the screen of a virtual machine, see [Terminals and screens](#terminals-and-screens).
- **Many at once:** start, shut down, suspend or migrate guests by name, tag, pool or node.
- **Nodes:** figures and history, services, network, DNS, hosts, time, certificates and ACME, updates and repositories, firewall, system log, tasks and the subscription.
- **Drives:** each disk with its health and wear, its SMART values, and what reads and writes right now. Create ZFS pools, LVM, LVM-Thin and directories, wipe a disk or set it up with GPT.
- **Storage:** add, change and remove storages of every kind. Upload and download images and templates, look into a backup and take single files out of it.
- **Backups:** jobs, backups of one guest, restore, protect, notes, and which guests no job covers.
- **Cluster:** create or join one, high availability, replication, Ceph with its monitors, OSDs, pools and CephFS, software defined networks, and mappings of hardware.
- **Rights:** users, groups, tokens, two-factor, pools, roles, realms and permissions.
- **Notifications and metric servers.**

## Proxmox Backup Server

<div class="screens" markdown>
<figure markdown>
![Backup Server](screenshots/pbs_home_light.png){ .only-light }
![Backup Server, dark](screenshots/pbs_home_dark.png){ .only-dark }
</figure>
</div>

- **Datastores:** how full each one is and when it will be, how much is saved by deduplication, and damaged data.
- **Backups:** by namespace and group, with their contents. Take single files out, verify, protect, change the owner, copy, prune and forget.
- **Jobs:** pruning, freeing space, verifying and copying, with their schedules and last results.
- **The server:** drives, ZFS and directories, network, updates, certificates, services, logs, tasks and a terminal.
- **Tape:** drives, changers, media pools, media, jobs and restores.
- **Settings:** access, remotes, S3 endpoints, encryption keys, traffic control, notifications and metric servers.

## Proxmox Datacenter Manager

<div class="screens" markdown>
<figure markdown>
![Datacenter Manager](screenshots/pdm_home_light.png){ .only-light }
![Datacenter Manager, dark](screenshots/pdm_home_dark.png){ .only-dark }
</figure>
</div>

- **Overview:** every server it manages, what uses most, and how tasks ended.
- **Servers:** add, change and remove them, and open their nodes, storages and datastores.
- **Guests across servers:** start, stop, snapshots, settings, and moves to another cluster.
- **Views, folders, networks across servers, subscriptions and automatic installation.**
- **The manager itself:** updates, certificates, network, logs and a terminal.

It has no call to create a guest. Connect the Proxmox VE server itself for that.

## Terminals and screens

A terminal opens on a node and in a container. A virtual machine shows its screen, and its serial console where it has one.

- Type with the phone's keyboard. A row above it has Esc, Tab, Ctrl, Alt, the arrow keys and more, so commands and editors such as `nano` and `vi` work.
- On the screen of a virtual machine, tap to click, drag to drag, and pinch to zoom. The menu can turn the screen into a touchpad. The row of keys also sends Ctrl+Alt+Del, and types text you paste.

## Before something is deleted

Every step that changes something names the server it runs on. Steps that destroy data, such as deleting a guest, wiping a disk or destroying a pool, say what is lost and ask you to type the name. Deleting one backup or snapshot asks too, without the typing.

## What the app can't do

- Set up a passkey or a security key: that works only on the server's own web address.
- Repair ZFS pools, resize partitions and start SMART self tests: the API has no call for them. The terminal does it.
