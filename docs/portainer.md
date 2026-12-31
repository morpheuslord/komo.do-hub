---
title: "Android app for Portainer: Docker and Kubernetes"
description: "Manage Portainer from an Android phone: containers, stacks, images, logs, a terminal, Docker Swarm and Kubernetes. Free, open source, no account."
social: portainer
---

# Android app for Portainer

Rack Hub is a free, open source Android app that manages Portainer from your phone. Restart a container, read its log, open a terminal in it, change a Compose file and redeploy the stack, or scale an app on Kubernetes. The app connects straight to your Portainer, with no account to create and nothing in between.

[Install the app](install.md){ .md-button .md-button--primary }
[Connect Portainer](connect-systems.md){ .md-button }

<div class="screens" markdown>
<figure markdown>
![Portainer environments in Rack Hub, each with its state](screenshots/portainer_home_light.png){ .only-light }
![Portainer environments in Rack Hub, each with its state, dark theme](screenshots/portainer_home_dark.png){ .only-dark }
<figcaption>Environments</figcaption>
</figure>
<figure markdown>
![A Docker host managed through Portainer in Rack Hub, with its stacks and containers](screenshots/portainer_docker_light.png){ .only-light }
![A Docker host managed through Portainer in Rack Hub, with its stacks and containers, dark theme](screenshots/portainer_docker_dark.png){ .only-dark }
<figcaption>Docker host</figcaption>
</figure>
<figure markdown>
![A Kubernetes cluster managed through Portainer in Rack Hub](screenshots/portainer_kube_light.png){ .only-light }
![A Kubernetes cluster managed through Portainer in Rack Hub, dark theme](screenshots/portainer_kube_dark.png){ .only-dark }
<figcaption>Kubernetes</figcaption>
</figure>
</div>

It manages every environment in Portainer: **Docker**, **Docker Swarm**, **Podman** and **Kubernetes**, whether Portainer reaches them directly, through its agent or through an edge agent.

## What you need

- A phone or tablet with Android 8.0 or later.
- A Portainer that the phone can reach. The app was tested against Portainer 2.45, Community Edition.
- A Portainer account or an access token.

## Set it up

1. [Install the APK](install.md) from GitHub.
2. In the app, tap **Get started**, choose **Portainer** and enter its address, such as `https://portainer.example.com:9443`.
3. If Portainer uses its own self-signed certificate, compare the fingerprint the app shows with the one on your server, then trust it.
4. Sign in with your username and password, or with an access token. You make a token in Portainer under **My account**, **Access tokens**. An account that signs in through OAuth needs one.

[Connect to Proxmox and Portainer](connect-systems.md) has the details.

## What you can do

### Docker and Podman

- **Stacks:** write or load a Compose file, take one from git or from a template, change it, redeploy, stop, start, move, duplicate and remove. Stacks made outside Portainer are listed too.
- **Containers:** create, change every setting, duplicate, make again with the newest image, rename, limit, start, stop, pause, kill and remove. Logs, live figures, processes, a terminal, and the files inside.
- **Images:** pull, build from a Dockerfile, an archive or an address, name, push, save to the phone, import and clean up.
- **Volumes:** local, NFS and SMB, with the files in them. **Networks** of every kind, with IPv4 and IPv6.
- **App templates and your own templates.**
- **The host:** its figures, devices, files and events.

When a container has volumes without a name, the app asks before it removes them: databases often keep their data in one.

### Docker Swarm

Services with all their settings, scaling, rolling back and webhooks, the copies of each service and their logs, configs, secrets, the machines with their labels, and what may run where.

### Kubernetes

- **Apps:** from a form, YAML, a Helm chart, git, an address or a template. Scale, restart, go back to an earlier version, publish, and set limits and rules for more pods when busy.
- **Pods** with logs and a terminal, **jobs** and **cron jobs**.
- **Helm:** install, change, go back, and compare two versions line by line.
- **Services, ingresses, config maps, secrets, volume claims, volumes and storage classes.**
- **Namespaces** with limits, registries and who may use them, **nodes** with drain and cordon, access rules and events.
- **YAML** of any object, to read and change.
- **kubectl shell** and a **kubeconfig** for your computer.

### Portainer itself

Users, teams and who may use what, registries, environments with groups and tags, git sources, edge stacks, jobs and groups, authentication with LDAP and OAuth, the certificate, settings, activity, and backup and restore.

## Common questions

### Is there an official Portainer app for Android?

Yes. Portainer.io publishes [Portainer Mobile](https://play.google.com/store/apps/details?id=io.portainer.app) on Google Play. Rack Hub is an independent project and is not affiliated with Portainer.io. It is open source, installs from GitHub, and manages Proxmox and Komodo in the same app.

### Can I edit a stack's Compose file on my phone?

Yes. Open the stack, change its Compose file or environment variables, and redeploy it. You can also create a stack from a file, from git or from a template.

### Can I open a shell in a container?

Yes, if the image has one. A row above the keyboard has Esc, Tab, Ctrl, Alt and the arrow keys. For Kubernetes there is a terminal in pods and a kubectl shell.

### Does it work with the Business Edition?

It was built and tested with the free Community Edition. Pages that only the paid Business Edition has aren't in the app.

### Do I need Portainer to manage Docker with this app?

You need Portainer or [Komodo](komodo.md) on the server. The app talks to them and not to Docker itself.

More answers, such as what the app costs and where it stores your sign-in, are on the [home page](index.md#common-questions).
