---
title: Security model
description: "How Rack Hub protects the keys to your servers: Android Keystore encryption, certificate pinning, app lock and no analytics."
---

# Security model

Rack Hub holds credentials that can deploy, stop and delete things on your servers, and open shells on them. This page describes what the app does to protect them. It describes the code as it is; where something is outside the app's control, it says so.

To report a problem, see the [Security policy](security-policy.md).

## What is stored, and where

The app keeps its saved servers, their credentials and its settings in [`flutter_secure_storage`](https://pub.dev/packages/flutter_secure_storage). On Android the values are encrypted with a key held in the Android Keystore. The app has no database and no plain settings file of its own. The one other thing it keeps is the description a Proxmox server gives of its API, in the app's cache: one for each server, without secrets, and removed with the server.

What each sign-in method stores:

| Method | Stored |
| --- | --- |
| API key | The key and the secret |
| Username and password | The username, the password and the session token Komodo returns. The password is kept so the app can start a new session when one ends. During a TOTP sign-in, Komodo's login cookie is held in memory only. |
| Signing key | The 32 byte Ed25519 private key. Komodo has only the public key. |
| Proxmox: username and password | The username, the password and the session ticket. A one-time code or recovery key is sent once and never stored. |
| Proxmox: outside login | The session ticket. The provider's page opens in the phone's own browser, so the app never sees what you enter there. |
| Proxmox: API token | The token's ID and secret |
| Portainer: username and password | The username, the password and the session token |
| Portainer: access token | The token |

The password is sent only to the sign-in address of the server it belongs to, and never appears in error messages. The app writes no logs. Anyone who can unlock the phone and open the app can use a saved server, as with an API key, so turn on **App lock** on a phone you share. If you would rather not keep your Komodo password on the phone, use a signing key: it can be revoked in Komodo without changing your password.

Signing out ends the session in the app and deletes its token, but keeps the saved sign-in. Removing a connection in the [control center](control-center.md) deletes its credentials. **Settings**, then **Erase everything on this device** deletes all of it.

### Tokens the app makes

On an account with a second factor, the app can make an API token for itself on a Proxmox system, so that you aren't asked for a code each time. It does that only when you agree, shows what the token may do before it is made, lets you limit it, and names it after the app so that you recognise it on the server. It ends after a year unless you choose something else. A password that was saved before stays saved, because a few steps are refused to every token. The secret of an authenticator app is never asked for.

You can delete the token on the server from the app, and the app offers to when you remove the connection. When you sign in to the same server with a new password or token instead, the app deletes the one it made, or tells you that it couldn't. If the phone is lost, delete the token in the system's own web interface.

## No backups

Android backups and device-to-device transfers are turned off:

- `android:allowBackup="false"` in the manifest.
- Backup rules that exclude every data domain, for Android 11 and older.
- Data extraction rules that exclude every domain from cloud backup and from device transfer, for Android 12 and later.

So credentials never leave the phone in a backup. The other side of this: uninstalling the app or moving to a new phone means adding your servers again. A signing key you made on the phone can be exported first (see [Back up a signing key](connect.md#back-up-a-signing-key)).

## Network

### TLS and certificates

Release builds trust only Android's system certificate authorities. Authorities that you or a device management profile install on the phone are not trusted (`network_security_config.xml`). Debug builds also trust user-installed authorities, so a local test proxy works during development.

When Android does not trust a server's certificate, the app refuses to connect and offers to pin it: it shows the certificate's SHA-256 fingerprint, subject, issuer and expiry, and you decide. Once trusted, the fingerprint is saved with that server, and the app accepts that one certificate for that server only. This is trust on first use. If the certificate changes, the app refuses it, warns that someone may be intercepting the connection, and sends nothing until you review and trust the new one.

Once a certificate is pinned, no authority counts for that server, not even one Android trusts. When you move the server to a certificate from a public authority, review and trust it once, and the app drops the pin.

### Plain HTTP

Android's network config permits cleartext traffic, because these systems often run on a home or office network at an address nobody can list in advance. The app itself refuses plain HTTP and unencrypted websockets for a server unless you turn on **Allow unencrypted HTTP** for that server, after a warning. The check runs before every API request, sign-in request, terminal command and websocket.

### Requests

- Credentials go only to the address of the server they belong to.
- HTTP API calls, sign-in requests and one-at-a-time terminal commands never follow redirects. A redirect answer is shown as an error, so credentials can't be forwarded to another address.
- A signing key signs each request right before it is sent, over the host, method, path, a timestamp, a random nonce and the SHA-256 of the body. Komodo accepts each signature within a short time window and each nonce once, so a captured request can't be replayed later.
- Answers larger than 32 MiB are refused, and sign-in answers larger than 1 MiB.
- Error messages never repeat what you entered. A key with a character that can't be sent is reported without showing it.
- Terminal output can't resize the terminal or ask it for unbounded work, so a program on a server can't freeze the app with it. The screen of a virtual machine has limits too: on its size, its pointer, its clipboard and what a compressed picture may unpack to.
- A name that a server sends can't lead a request to another place on it: an address with `..` in it is refused.
- The forms for a Proxmox server come from that server's own description, and never from another one's.

## On the screen

- **Screen privacy** is on by default. The app sets Android's `FLAG_SECURE` before its first frame, which blocks screenshots and screen recording and hides the app's content in recent apps. On Android 13 and later it also turns off the recent apps screenshot. You can turn it off in **Settings**, after a warning.
- **App lock** asks for your fingerprint, face or device PIN, pattern or password when the app opens, and again after it was in the background for the time you choose. It is off by default and needs a screen lock on the phone. While locked, nothing typed on a connected keyboard and no screen reader reaches the screen underneath. Setting the phone's clock back does not put off the lock.
- On the sign-in pages, text fields turn off autocorrect and keyboard learning, and the fields for keys, secrets and passwords also turn off suggestions.
- Detail screens show values that usually hold secrets as `hidden`: environment variables, build arguments, file contents, webhook URLs, and fields whose names contain `secret`, `token`, `password`, `key` or `credential`.
- A container's inspect output hides the same values until you tap **Show secrets**. So do environment values, Cloud-Init passwords, registry logins, kubeconfigs, Kubernetes secrets, encryption keys and join tokens of Proxmox and Portainer, and passwords inside a command line or an address.
- Text that a server sends is shown as plain text, never as a web page. Links in it open only after you have seen the address.
- Exporting a signing key asks for your fingerprint, face or device PIN first. A copied key is marked as sensitive, so Android 13 and later don't show it in the clipboard preview. It is cleared from the clipboard after a minute, unless something else was copied since. Android lets an app do that only while it is on screen, so if you left the app, the key is cleared when you come back to it.
- Destructive steps ask first, and those that delete data ask you to type the name. Removing a single backup or snapshot asks without that. The question names the server it is about, since several can be open side by side.

## The app itself

- The manifest asks for the `INTERNET` permission and nothing else of its own. Libraries the app uses can add their own entries when the app is built, such as the biometric permission that app lock needs.
- The app's own manifest exports only the launcher activity.
- Release builds are not debuggable.
- **Obfuscation:** Dart code is built with `--obfuscate --split-debug-info`. Java and Kotlin code is shrunk and obfuscated by R8, which also removes Android verbose, debug, info and warning log calls. The symbol files and the R8 mapping needed to read crash traces are kept out of releases.
- Release APKs are signed with APK Signature Scheme v2 and v3. The old v1 (JAR) scheme is off.
- The dependency report that Google Play reads is not embedded in the APK or the bundle.
- The app does not log credentials, tokens or terminal contents.

## No analytics

There are no analytics, crash reporting, ads or tracking libraries in the app, and no server of its own. The app connects only to the servers you add. The fonts and icons are bundled in the APK, so nothing is fetched from font or icon services.

## Limits

Some things are outside what the app can protect against:

- **A rooted or compromised phone.** Keystore encryption protects data at rest, but malware with root, or a phone that is unlocked in someone else's hands while the app is open, can act as you.
- **What the credentials can do.** An API key or signing key acts with the permissions of its Komodo user. Give the phone a user or key with only the access it needs, set an expiry, and use Komodo's source IP whitelist if you always connect over a VPN. The same goes for Proxmox and Portainer: an administrator's token on a phone can do everything the administrator can.
- **Plain HTTP.** With **Allow unencrypted HTTP** on, anyone on the network can read your credentials and everything you see.
- **The servers themselves.** The security of Komodo, Proxmox and Portainer and their configuration is out of scope here.
