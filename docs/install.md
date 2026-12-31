---
title: Install Rack Hub on Android (APK download)
description: "Download the Rack Hub APK from GitHub, pick the file for your phone, check it, and install it on Android 8.0 or later. Updates keep your servers."
---

# Install

Rack Hub is not on Google Play. You install the APK from the project's GitHub Releases.

## Requirements

- Android 8.0 (API level 26) or later.
- A Komodo Core v2 that the phone can reach, on your network, over a VPN or on the internet.

## Pick the right APK

Each release has one APK per CPU type. Pick the one that matches your phone:

| File | For |
| --- | --- |
| `rack-hub-<version>-arm64-v8a.apk` | Almost every phone from the last several years. Start with this one. |
| `rack-hub-<version>-armeabi-v7a.apk` | Older 32-bit ARM phones. |
| `rack-hub-<version>-x86_64.apk` | The Android emulator and x86 devices such as some Chromebooks. |

The release also has `rack-hub-<version>.aab`, an Android App Bundle. That is for app stores, not for installing on a phone.

If you are not sure which CPU your phone has, try `arm64-v8a` first. Android refuses to install an APK that can't run on the phone's CPU, so a wrong pick does no harm.

## Download and install

1. Open the [Releases page](https://github.com/morpheuslord/komo.do-hub/releases) and pick a release. Pre-releases are marked as such; take the latest full release unless you want to test.
2. Download the APK for your phone, and `SHA256SUMS`.
3. Check the file (see below).
4. Open the APK on the phone. Android asks you to allow installs from the app you opened it with, such as your browser or file manager. Allow it, install, and turn the permission off again if you like.

## Check the download

`SHA256SUMS` lists the SHA-256 of every file in the release. On a computer, in the folder with the downloads:

```bash
grep arm64-v8a.apk SHA256SUMS | sha256sum --check
```

Put the name of the APK you downloaded in place of `arm64-v8a.apk`. The line must end in `OK`. On macOS use `shasum -a 256 --check` in place of `sha256sum --check`.

The checksum file shows the download is complete and matches what the release workflow built. It comes from the same release page as the APK, so it does not protect against someone who can change the release itself.

## Updates

Install a newer APK over the old one. Your servers and settings stay.

Android only accepts an update signed with the same key as the installed app. Release APKs are always signed with the project's release key, so this works from one release to the next. An APK you built yourself, or a test build from CI, is signed with a different key; to switch between those and a release, uninstall first.

## Moving from Komodo Hub or Komodo Manager

Rack Hub has its own app ID, `com.morpheuslord.rackhub`. It installs next to Komodo Hub 2.x and Komodo Manager 1.x, does not update them and can't read their data.

1. If you sign in with a signing key that exists only in Komodo Hub, [export it](connect.md#back-up-a-signing-key) there.
2. Install Rack Hub and add your servers again.
3. Check that they connect, then uninstall the old app.

## Uninstall

Uninstalling removes the app's encrypted data with it. Backups are turned off, so nothing comes back if you install again. If you use a signing key that only exists on the phone, [export it](connect.md#back-up-a-signing-key) first or create a new one later.
