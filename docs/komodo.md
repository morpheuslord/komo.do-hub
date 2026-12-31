---
title: Android app for Komodo, the Docker deploy manager
description: "Manage Komodo (komo.do) from an Android phone: servers, stacks, deployments, containers, builds, logs, alerts and a terminal. Free and open source."
social: komodo
---

# Android app for Komodo

Rack Hub is a free, open source Android app for [Komodo](https://komo.do), the self-hosted tool that builds and deploys Docker containers and Compose stacks across your servers. See what needs attention, read the log behind it, and redeploy from wherever you are.

It began as an app for Komodo alone, called Komodo Hub up to version 2.1.0.

[Install the app](install.md){ .md-button .md-button--primary }
[Connect to Komodo](connect.md){ .md-button }

<div class="screens" markdown>
<figure markdown>
![The Komodo overview in Rack Hub, with servers, stacks and deployments and what needs attention](screenshots/overview_light.png){ .only-light }
![The Komodo overview in Rack Hub, with servers, stacks and deployments and what needs attention, dark theme](screenshots/overview_dark.png){ .only-dark }
<figcaption>Overview</figcaption>
</figure>
<figure markdown>
![A Komodo server in Rack Hub, with live CPU, memory and disk use](screenshots/server_detail_light.png){ .only-light }
![A Komodo server in Rack Hub, with live CPU, memory and disk use, dark theme](screenshots/server_detail_dark.png){ .only-dark }
<figcaption>Server</figcaption>
</figure>
<figure markdown>
![A Komodo stack in Rack Hub, with its services and deploy buttons](screenshots/stack_detail_light.png){ .only-light }
![A Komodo stack in Rack Hub, with its services and deploy buttons, dark theme](screenshots/stack_detail_dark.png){ .only-dark }
<figcaption>Stack</figcaption>
</figure>
<figure markdown>
![Every container on every Komodo server in Rack Hub](screenshots/containers_light.png){ .only-light }
![Every container on every Komodo server in Rack Hub, dark theme](screenshots/containers_dark.png){ .only-dark }
<figcaption>Containers</figcaption>
</figure>
</div>

## What you need

- A phone or tablet with Android 8.0 or later.
- Komodo Core v2 that the phone can reach. The app was tested against the v2.4 API.
- An API key, a local Komodo user with a password, or a signing key.

## Set it up

1. [Install the APK](install.md) from GitHub.
2. In Komodo's web interface, open your profile page and make an **API key**.
3. In the app, tap **Get started**, choose **Komodo**, enter the address you open Komodo at, and paste the key and its secret.

[Connect to Komodo](connect.md) explains the other ways to sign in, self-signed certificates and plain HTTP on a home network.

## What you can do

- **Overview:** servers, stacks and deployments at a glance, with everything that has an outage in one list.
- **Servers:** live CPU, memory, disk, network and load, the history of CPU and memory for up to a week, a terminal, and pruning.
- **Stacks:** deploy, deploy if changed, restart, stop, pull and destroy. Edit the Compose file and the environment, or load them from a file on the phone.
- **Deployments and containers:** every container on every server, with logs, ports, volumes, live figures and a terminal.
- **Builds, repos, procedures, actions and resource syncs:** see their state and run them.
- **Updates and alerts:** follow a deploy as it runs, and see what is open or resolved.
- **Several Komodo Cores**, with quick switching.

[Features for Komodo](features.md) describes every screen.

## Common questions

### Is this an official Komodo app?

No. Rack Hub is an independent project that uses Komodo's API. It is not affiliated with the Komodo team.

### Which versions of Komodo does it work with?

Komodo Core v2. It was tested against the v2.4 API, and signing keys need v2.4 or later. It hasn't been tested with v1.

### Why does a stack that is down show in grey and not in red?

Grey means that someone stopped it or that it was never deployed. Red means an outage, such as a server that can't be reached or a failed deploy. [Down or unhealthy](features.md#down-or-unhealthy) lists every case.

### Can I sign in with OIDC or GitHub?

Not directly. Make an API key in Komodo for that account and use it in the app.

### I use Komodo Hub. Do I have to do anything?

Rack Hub installs as a new app and starts empty. [Move to it](install.md#moving-from-komodo-hub-or-komodo-manager) by adding your servers again.

More answers are on the [home page](index.md#common-questions).
