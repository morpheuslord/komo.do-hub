---
title: Android app for Proxmox Backup Server
description: "Check Proxmox Backup Server from an Android phone: datastores, backups, verify, prune and sync jobs, tape, and single files out of a backup."
social: proxmox-backup-server
---

# Android app for Proxmox Backup Server

Rack Hub is a free, open source Android app that manages Proxmox Backup Server from your phone. See whether last night's jobs ran, how full a datastore is and when it will be full, and take a single file out of a backup without going to a desk.

[Install the app](install.md){ .md-button .md-button--primary }
[Connect your server](connect-systems.md){ .md-button }

<div class="screens" markdown>
<figure markdown>
![Proxmox Backup Server in Rack Hub, with its datastores and how full they are](screenshots/pbs_home_light.png){ .only-light }
![Proxmox Backup Server in Rack Hub, with its datastores and how full they are, dark theme](screenshots/pbs_home_dark.png){ .only-dark }
<figcaption>Backup Server</figcaption>
</figure>
<figure markdown>
![Proxmox, Portainer and Komodo servers side by side in the control center of Rack Hub](screenshots/control_center_light.png){ .only-light }
![Proxmox, Portainer and Komodo servers side by side in the control center of Rack Hub, dark theme](screenshots/control_center_dark.png){ .only-dark }
<figcaption>Control center</figcaption>
</figure>
</div>

## What you need

- A phone or tablet with Android 8.0 or later.
- A Proxmox Backup Server that the phone can reach. The app was built for the API of version 4.2. Not every other version has been tried.
- An account or an API token on that server. A token always needs permissions of its own here.

To set it up, [install the APK](install.md), tap **Get started**, choose **Proxmox Backup Server** and enter its address, such as `https://pbs.example.com:8007`. [Connect to Proxmox and Portainer](connect-systems.md) explains the certificate and each way to sign in.

## What you can do

- **Datastores:** how full each one is and when it will be, how much is saved by deduplication, and damaged data.
- **Backups:** by namespace and group, with their contents. Take single files out, verify, protect, change the owner, copy, prune and forget.
- **Jobs:** pruning, freeing space, verifying and copying, with their schedules and last results.
- **The server:** drives, ZFS and directories, network, updates, certificates, services, logs, tasks and a terminal.
- **Tape:** drives, changers, media pools, media, jobs and restores.
- **Settings:** access, remotes, S3 endpoints, encryption keys, traffic control, notifications and metric servers.

Steps that destroy data say what is lost and ask you to type the name. Deleting one backup asks too, without the typing.

## Common questions

### Can I restore a backup from my phone?

Single files, yes. Open the backup of a container or a computer, find the file and save it to the phone. For a file inside a virtual machine's backup, or to restore a whole guest, connect [Proxmox VE](proxmox.md) as well and open the backup there: that is the system that reads the disk or creates the guest again.

### Can I see which guests have no backup?

Yes, on the Proxmox VE side. Its backup page lists the guests that no job covers.

### Does the app tell me when a backup fails?

Not by itself. The app has no push notifications, so you see a failed job when you open it. Proxmox Backup Server can send notifications by email, Gotify or a webhook, and you can set those up in the app.

### Is this an official Proxmox app?

No. Rack Hub is an independent project and is not affiliated with Proxmox Server Solutions.

More answers are on the [home page](index.md#common-questions).
