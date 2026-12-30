# Features

The app has five tabs at the bottom: **Overview**, **Servers**, **Stacks**, **Containers** and **More**. Everything else opens from those. On a wide screen, such as a tablet in landscape, the tabs move to a rail on the side.

The app reads and runs things on Komodo, and creates and edits stacks and deployments. For the config of anything else, such as a build, use Komodo's web interface.

## Overview

<div class="screens" markdown>
<figure markdown>
![Overview](screenshots/overview_light.png){ .only-light }
![Overview, dark](screenshots/overview_dark.png){ .only-dark }
</figure>
</div>

- Servers, stacks and deployments: how many are running, how many are unhealthy (red), and how many are down or stopped without a problem (grey). See [Down or unhealthy](#down-or-unhealthy).
- **Needs attention:** servers, stacks, deployments and builds with an outage, in one list. What you took down on purpose isn't in it.
- Every server with its CPU, memory and disk use.
- Recent updates, with a link to all of them.
- A dot in the app bar that shows whether live updates are coming in.

## Servers

<div class="screens" markdown>
<figure markdown>
![Server](screenshots/server_detail_light.png){ .only-light }
![Server, dark](screenshots/server_detail_dark.png){ .only-dark }
</figure>
</div>

The list shows each server and its state. A server's screen has:

- **Now:** CPU, memory, disk and swap use, network in and out, and load over 1, 5 and 15 minutes.
- **History:** CPU and memory over 1 hour, 6 hours, 1 day or 1 week.
- **Disks** and **System** information.
- The stacks, deployments and containers on the server.
- A terminal on the server (see [Terminal](#terminal)), unless terminals are disabled for that server in Komodo.
- Steps for all its containers: start, restart, pause, unpause and stop.
- Prune containers, images, networks, volumes or the whole system.

## Stacks

<div class="screens" markdown>
<figure markdown>
![Stack](screenshots/stack_detail_light.png){ .only-light }
![Stack, dark](screenshots/stack_detail_dark.png){ .only-dark }
</figure>
</div>

A stack's screen shows where it runs, whether what is deployed is current (image updates and commits not yet deployed), its services and its recent updates.

- Steps for the whole stack: deploy, deploy if changed, restart, start, stop, pause, unpause, pull images and destroy.
- Steps for one service: restart, start, stop, and deploy that service.
- Logs for each service, and a terminal for each running service.

### Edit a stack

**Edit** opens the compose file, the environment and the settings of a stack. To replace the whole compose file or environment, tap **Replace with a file** above the editor and pick the file on your phone, such as a `.yaml` or `.env`. **Undo** brings the old text back, and nothing reaches Komodo until you save.

Android's file picker hides files whose name starts with a dot. To pick a file named `.env`, open the picker's menu and turn on **Show hidden files**.

The file can be up to 1 MB and has to be saved as UTF-8. The app gets access to that one file only. The number of lines and the size above the editor tell you whether a long paste arrived whole.

### Down or unhealthy

Komodo reports a stack without containers as down, whatever the reason. The app looks up the reason, for stacks and deployments:

| Shown as | When |
| --- | --- |
| Grey | The last step in Komodo stopped it, took it down or cancelled its deploy |
| Grey | It was never deployed, or its containers were removed on the server, outside Komodo |
| Grey | Its containers ended without an error, or were told to stop |
| Grey | Its server is disabled in Komodo |
| Red | Its server, or Docker on it, can't be reached |
| Red | The last deploy, start or restart failed |
| Red | A container ended with an error, such as exit code 1, or 255 after a power cut |

Komodo doesn't record who removes containers on a server directly, so the app can't tell why that was done and shows it in grey, with that reason.

## Deployments

Open **More**, then **Deployments**. A deployment's screen shows its state, its details and its container.

Steps: deploy, restart, start, stop, pause, unpause, pull the image and destroy.

## Containers

<div class="screens" markdown>
<figure markdown>
![Containers](screenshots/containers_light.png){ .only-light }
![Containers, dark](screenshots/containers_dark.png){ .only-dark }
</figure>
<figure markdown>
![Container](screenshots/container_detail_light.png){ .only-light }
![Container, dark](screenshots/container_detail_dark.png){ .only-dark }
</figure>
</div>

Every container on every server, grouped by server. Filter by all, running or stopped, and search by name, image, server, compose project or state. A long press on a container opens its quick steps.

A container's screen shows its status and health, live CPU and memory, ports, networks, volumes, labels, and the full inspect output as JSON. Steps: start, restart, pause, unpause, stop and destroy. Logs and a terminal open from here too.

## Logs

Logs of containers, stack services and deployments open in one log viewer:

- The last 100, 500, 1000 or 5000 lines.
- **Follow** to keep loading new lines.
- **Timestamps** on or off, and line wrapping on or off.
- Search, where Komodo supports it for that log.
- stdout comes first, then stderr.

## Terminal

A shell on a server, a container, a stack service or a deployment.

- With an API key or a password sign-in, it is a live, interactive terminal over Komodo's websocket. A row above the keyboard has keys a phone keyboard lacks: Esc, Tab, Ctrl, Alt, the arrow keys, and `|`, `~`, `/` and `-`. Ctrl and Alt apply to the next key you press.
- With a signing key, it runs one command at a time and shows its output. Tap a past command to put it back in the input field.

Komodo attaches only to a terminal that already runs on the server, so the app looks first. One terminal opens straight away. With several, you pick one. With none yet, the app asks you to create one: give it a name and, if you like, a shell command, or leave the command empty for the server's default shell. The terminal button in the top bar goes back to the list.

Container terminals open only for running containers, and only where the server allows them in Komodo. Nothing typed into the terminal or shown in it is logged by the app.

## Other resources

**More** lists the other kinds of Komodo resources: builds, repos, procedures, actions, resource syncs, swarms, builders and alerters. Each has a list and a detail screen with its state and settings, and the main steps of its kind:

| Resource | Steps in the app |
| --- | --- |
| Build | Build, cancel a running build |
| Repo | Clone, pull, build, cancel a running build |
| Procedure | Run |
| Action | Run |
| Resource sync | Sync |
| Alerter | Test |
| Swarm, Builder | None: details only |

On detail screens, values that usually hold secrets, such as environment variables, build arguments, file contents, webhook URLs, and fields with names like `secret`, `token`, `password` or `key`, are shown as `hidden`.

## Updates

**More**, then **Updates**: everything that ran on Komodo, newest first, grouped by day. Filter by type, and load older pages as you scroll. With live updates on, new entries appear at the top as they happen.

An update's screen shows each stage with its log. Long logs are folded; tap to show every line.

## Alerts

**More**, then **Alerts**: open or resolved alerts, newest first, each with its level, what it is about, the figures behind it and when it fired.

## Search

**More**, then **Search**: find servers, stacks, deployments, builds, repos, procedures, actions, syncs and containers by name, tag, repo or image. It searches what the app has already loaded, on the phone.

## Running steps

When you start a step, such as a deploy or a build, the app follows it to the end, even if you leave the screen. A message at the bottom of the screen tells you when it started and when it finished or failed, with a **Details** link to its update.

The app has no push notifications. It follows a step only while it is open.

Destructive steps ask first. Steps that delete data, such as destroying a stack, a deployment or a container, or pruning volumes or the whole system, ask you to type the name before they run.

## Several Komodo Cores

You can save more than one Komodo Core and switch between them. Open **More** and tap the server card at the top, or use **Settings**, then **Servers**. There you can also rename a server, change whether it may use plain HTTP, forget its pinned certificate, export its signing key, or remove it.

## Settings

| Setting | What it does |
| --- | --- |
| Theme | System, light or dark. Both themes are black and white; colour only marks state: healthy, busy, warning, failed. |
| Automatic refresh | How often open screens load fresh data: off, 5, 10, 30 or 60 seconds. 10 seconds by default. |
| Live updates | Keep a websocket open so builds and deploys show as they happen. Not available with a signing key. On by default. |
| App lock | Ask for your fingerprint, face or device PIN to open the app. Off by default. Needs a screen lock on the phone. |
| Lock after | How long the app can be in the background before it asks again: 0 seconds, 30 seconds, 1 minute or 5 minutes. |
| Screen privacy | Hide the app in recent apps and block screenshots and screen recording. On by default. |
| Sign out | Disconnect from the current server. Its sign-in stays saved, encrypted, so you can pick the server again without entering it. To delete it, remove the server under **Servers**. |
| Erase everything on this device | Remove every server, password, key, session and setting. You type `erase` to confirm. |

The **About** section shows the app version and the version of the Komodo Core you are connected to, and lists the open source licences.
