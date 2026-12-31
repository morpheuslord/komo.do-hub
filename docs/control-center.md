---
title: All your servers in one control center
description: "See every Proxmox, Portainer and Komodo server side by side on your Android phone, with its state and figures, and change how each one connects."
---

# Control center

The control center lists every server and system the app knows: Komodo, Proxmox and Portainer. Each one has its state, its figures and its own steps, and they stay connected side by side.

<div class="screens" markdown>
<figure markdown>
![Control center](screenshots/control_center_light.png){ .only-light }
![Control center, dark](screenshots/control_center_dark.png){ .only-dark }
</figure>
</div>

The app opens on it. Back leads to it from every system, and so do **More** in a Komodo server and **Settings**. If Komodo servers are all you have, the app opens the last one straight away instead.

## What you see

- Every connection as a slot in the rack, with its CPU, memory and disk where the system reports them. Tap a slot to pull it out, and tap it again to open the system.
- Under the rack, one card for each connection: its state, its address, who you are signed in as, the version, and a line on what runs there.

| Shown as | What it means |
| --- | --- |
| Green | Connected |
| Amber | Connected, and something needs a look, or you have to sign in again |
| Red | The system can't be reached, or something on it is down without anyone having stopped it |
| Grey | You turned the connection off, or it hasn't been read yet |

## Add a connection

Tap **Add a connection** and choose the system. You can add several of each kind, for example two Portainers and three Proxmox clusters. See [Connect to Komodo](connect.md) and [Connect to Proxmox and Portainer](connect-systems.md).

## Change a connection

Open the menu of a card and choose **Edit**. Every detail can be changed: the name, the address, how you sign in, the user, the password or token, and whether plain HTTP is allowed. When you change the address and keep the saved password or token, the app asks whether it is still the same system before it sends them there.

The app tests the new details against the server first. The old ones stay in use until the new ones work, so a typing mistake never costs you a connection that worked.

The menu has these steps too:

| Step | What it does |
| --- | --- |
| Open its web page | Opens the system's own web interface in your browser |
| Use a token made for this app | Signs in without a one-time code from then on, see [Sign in without a code](connect-systems.md#sign-in-without-a-code) |
| Delete this app's token | Deletes that token on the server and goes back to your own sign-in |
| Turn off, Turn on | The app doesn't contact a connection that is turned off |
| Forget pinned certificate | The app asks again before it trusts the server's certificate |
| Export signing key | For a Komodo server with a signing key |
| Remove | Deletes the connection and its sign-in from the phone, and offers to delete the app's token on the server |
