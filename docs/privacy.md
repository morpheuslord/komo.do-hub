---
title: Privacy policy
description: "Rack Hub has no account, no server of its own, no ads and no analytics. What the app handles, where it goes and how to delete it."
---

# Privacy policy

This policy is for the Android app **Rack Hub** (called Komodo Hub up to version 2.1.0), by Chiranjeevi G (Morpheuslord), referred to here as "the developer".

Last updated: 31 December 2026.

## In short

- Rack Hub has no accounts of its own, no server of its own, no ads and no analytics.
- What you enter stays on your phone, encrypted, and goes only to the servers you add.
- The developer receives none of it.

## What the app handles

| Data | Why | Where it goes |
| --- | --- | --- |
| Server addresses and the names you give them | To connect to your servers | Stays on the phone |
| Sign-in details: usernames, passwords, API keys, tokens and session tokens | To sign in to the servers you add | Saved encrypted on the phone, and sent only to the server they belong to |
| Private signing keys | To sign requests on the phone | Stay on the phone, unless you export one |
| One-time codes | To finish a sign-in that asks for one | Sent to that server once, and not saved |
| What your servers report: names, states, logs, figures and configuration | To show it to you | Held in the phone's memory while the app runs. A Proxmox server's description of its own API is also kept in the app's cache until you remove the server |
| What you change or type, such as a compose file or a terminal command | To carry it out | Sent to the server it is for |
| A file you pick to load into an editor | To replace the text in the editor | Read once, and sent to your server only when you save |
| A file you pick to upload, such as an installer image | To put it on your server | Read once, and sent to that server |
| A file you save from a server, such as a log or a backup's file | To keep it on the phone | Written where you choose in Android's file picker |
| App settings | To keep your choices | Stay on the phone |

The app doesn't ask for your location, contacts, camera, microphone or files. It reads a file only when you pick it in Android's file picker.

If a server signs people in through an outside provider, the app opens that provider's page in the phone's own browser. What you enter there goes to the provider, not to the app.

**App lock** uses Android's own fingerprint, face or screen lock prompt. Android tells the app only whether you passed. The app never sees your fingerprint, face or PIN.

## Who receives data

Only the servers you add. They belong to you or to whoever runs them, and what they log or keep is up to them. Each request carries the app's name, `RackHub-Android`, and your server sees the network address you connect from.

The app shares nothing with the developer, advertisers or anyone else. It contains no third-party tracking or crash reporting code.

If you install the app from Google Play, Google handles the download under its own privacy policy. Google also gives developers install statistics, and crash reports from people who share usage and diagnostics data with Google. These reports don't contain your servers or sign-in details.

## How it is protected

- Everything the app saves is encrypted with a key held in the Android Keystore.
- Connections use HTTPS. Plain HTTP works only for a server where you turned on **Allow unencrypted HTTP**, after a warning. On such a connection, others on the same network can read what is sent, sign-in details included.
- Android backups and transfers to another phone are turned off, so saved servers don't leave the phone that way.
- Screenshots and the recent apps preview are blocked until you turn that off in **Settings**.

The [Security model](security.md) has the details.

## How long it is kept, and how to delete it

Saved servers, sign-in details and settings stay on the phone until you delete them:

- Remove one server in the control center.
- Delete everything with **Settings**, then **Erase everything on this device**.
- Uninstalling the app also deletes everything.

The developer holds no data about you, so there is nothing to ask the developer to delete. Data on your servers stays there until you delete it there.

## Children

The app is a tool for people who run servers. It isn't meant for children.

## Changes

A change to this policy is published on this page, with a new date at the top. Earlier versions are in the [project's history](https://github.com/morpheuslord/komo.do-hub/commits/main/docs/privacy.md).

## Contact

Questions about privacy: <chiranjeevi.naidu@protonmail.com>.
