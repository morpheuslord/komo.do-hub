---
title: Connect the app to Komodo Core
description: "Sign in to Komodo from Android with an API key, a password or a signing key, and trust a self-signed certificate by its fingerprint."
---

# Connect to Komodo

Tap **Get started** on the welcome screen, or **Add a connection** in the [control center](control-center.md), and choose **Komodo**. The page asks for three things: the address of Komodo Core, an optional name, and how to sign in.

<div class="screens" markdown>
<figure markdown>
![Welcome](screenshots/welcome_light.png){ .only-light }
![Welcome, dark](screenshots/welcome_dark.png){ .only-dark }
</figure>
<figure markdown>
![Choose a system](screenshots/choose_system_light.png){ .only-light }
![Choose a system, dark](screenshots/choose_system_dark.png){ .only-dark }
</figure>
<figure markdown>
![Connect to Komodo](screenshots/login_light.png){ .only-light }
![Connect to Komodo, dark](screenshots/login_dark.png){ .only-dark }
</figure>
</div>

## The address

Enter the address you open Komodo's web interface at, for example `https://komodo.example.com` or `https://example.com/komodo`.

- With no `http://` or `https://` in front, the app uses `https://`.
- A port and a path are kept, so Komodo behind a reverse proxy on a sub-path works.
- A username or password inside the address is refused.

The name is only a label in the app. Without one, the app uses the host name.

## Sign-in methods

Pick one of three methods. Each one is set up in Komodo first.

| Method | What the phone keeps | Live updates and live terminal |
| --- | --- | --- |
| API key | The key and its secret | Yes |
| Username and password | The username, the password and the session token | Yes |
| Signing key | The Ed25519 private key | No: the app refreshes on a timer and runs terminal commands one at a time |

Whatever you pick, it is stored encrypted on the phone (see [Security model](security.md)) and sent only to that Komodo Core.

### API key

An API key is a key and a secret. The app sends both with every request.

In Komodo's web interface:

1. Open your profile page.
2. Under **API Keys**, choose **New API Key**.
3. Give it a name, such as `Rack Hub on my phone`, and pick when it expires.
4. Optional: fill in **Source IP whitelist** to accept the key only from certain addresses or networks. Leave it empty to accept it from anywhere. A phone moves between networks, so a whitelist fits best if you always reach Komodo over a VPN.
5. Create it, and copy the **API key** and **API secret**.

In the app, choose **API key**, paste the key and the secret, and tap **Connect**.

The key acts as your user, with your permissions. To stop the phone from using it, disable or delete the key in Komodo.

### Username and password

This signs in the way the web interface does, with a Komodo local user.

- Komodo Core must have local login turned on (`local_auth = true` in the Core config, or `KOMODO_LOCAL_AUTH=true`). It is off by default.
- If the account has a TOTP second factor, the app asks for the six digit code from your authenticator app after the password.
- If the account confirms sign-ins with a passkey, the app can't complete the sign-in. Use an API key or a signing key for that account.
- Sign-ins through OIDC or GitHub are not supported. Use an API key for those accounts.

The app keeps the username, the password and the session token that Komodo returns, encrypted. When the session ends (Komodo's `jwt_ttl`, one day by default), the app starts a new one with them. With a TOTP second factor it asks you for a new code, since only you have it.

Servers saved by a version of the app that didn't keep the password ask for it once more.

!!! note
    TOTP recovery codes can't be entered in the app. If you have lost your authenticator, sign in on the web interface with a recovery code first.

### Signing key

A signing key is an Ed25519 key pair. The app signs every request with the private key, and Komodo checks the signature with the public key. The private key is never sent to Komodo. This needs Komodo Core v2.4 or later.

There are two ways to set one up.

**Create the key on the phone** (the private key never leaves the phone):

1. In the app, choose **Signing key**, then **Create on this phone**, then **Create a key pair**.
2. Tap the public key the app shows to copy it.
3. In Komodo's web interface, open your profile page. Under **Signing Keys**, choose **New Signing Key**.
4. Paste the public key into **Public key**. Pick an expiry, and optionally a **Source IP whitelist**.
5. Create it, go back to the app and tap **Connect**.

**Create the key in Komodo** and paste it into the app:

1. In Komodo, choose **New Signing Key** and leave **Public key** empty.
2. Turn off **Post-quantum enrolled**. This matters: see the warning below.
3. Create it, and copy the private key Komodo shows. It is shown only once.
4. In the app, choose **Signing key**, then **Paste a key**, paste it, and tap **Connect**.

The app reads a private key as one line of base64 (the way Komodo shows it), as a PEM file without a passphrase, or as a bare base64 32 byte seed. You can also make a key with OpenSSL (`openssl genpkey -algorithm ed25519`) and give Komodo its public key.

<!-- markdownlint-disable MD046 -- MkDocs admonition bodies are indented, not code -->
!!! warning "Post-quantum signatures"
    Komodo can require each request to carry a second, post-quantum (ML-DSA-65) signature as well as the Ed25519 one. The app signs with Ed25519 only. So:

    - A key that is enrolled for post-quantum signatures does not work in the app. A key Komodo makes with **Post-quantum enrolled** on is enrolled from the start.
    - A public key pasted into Komodo without a post-quantum fingerprint, like the one the app shows, is not enrolled.
    - If Core's `signed_request_post_quantum_signatures` is `required`, no signing key works in the app. The default, `enrolled`, works with keys that are not enrolled.
<!-- markdownlint-enable MD046 -->

!!! tip "Keep the phone's clock right"
    A signed request carries the time it was signed. Komodo accepts it for 10 seconds by default (`signed_request_timestamp_tolerance_ms`). If the phone's clock is off, requests are refused. Leave automatic date and time on.

What a signing key can't do: Komodo's websockets can't be signed in with a signing key from the app. With a signing key, screens refresh on the timer set in **Settings** instead of live, and the terminal runs one command at a time instead of an interactive shell.

#### Back up a signing key

A key created on the phone exists only on the phone. To keep a copy, open the [control center](control-center.md), open the server's menu and choose **Export signing key**. The app asks for your fingerprint, face or device PIN, then shows the key as PEM. If you copy it, the app clears the clipboard again after a minute, unless something else was copied since.

Removing a server that uses a signing key asks you to type its name, because the key is gone for good unless you exported it.

## Plain HTTP on a local network

The app refuses `http://` addresses unless you allow it for that server. When you type an `http://` address, an **Allow unencrypted HTTP** box appears, with a warning: anyone on the network can read your credentials. Tick it only for a network you trust, such as your home network or a VPN.

The choice is kept per server. To change it later, open the [control center](control-center.md) and choose **Edit** in the server's menu. Live updates and terminals to that server then use unencrypted websockets too.

## Self-signed certificates

The app trusts only the certificate authorities that come with Android. A certificate from a public authority, such as Let's Encrypt, works with no extra step.

For a self-signed certificate, or one from your own authority:

1. Tap **Connect**. Android does not trust the certificate, so the app connects once more to read it, without sending anything.
2. The app shows the certificate's SHA-256 fingerprint, subject, issuer and expiry date, and warns if it has expired.
3. Compare the fingerprint with the one on your server, for example with:

    ```bash
    openssl x509 -in cert.pem -noout -fingerprint -sha256
    ```

4. If they match, tap **Trust this certificate**.

From then on the app accepts that one certificate for that server. This is trust on first use: the app pins the certificate you approved.

When the server's certificate changes, for example after a renewal, it no longer matches the pin, so requests fail. Screens then show **Review certificate**, which says that the certificate changed and shows the new one so you can check and trust it. If you didn't change it, don't trust it: someone may be intercepting the connection.

To drop a pin, open the [control center](control-center.md) and choose **Forget pinned certificate** in the server's menu.

!!! note
    With a pin, only that certificate counts, even if the server later presents one from an authority Android trusts. Review and trust the new one once, and the app drops the pin and checks the server as it would any other.

Certificate authorities you install on the phone yourself, or that a device management profile installs, are not trusted by release builds. Pin the certificate instead.

## Several servers

You can add more than one Komodo Core, and Proxmox and Portainer beside them. Open the [control center](control-center.md) and tap **Add a connection**. A server you signed out of stays in that list, so one tap opens it again.

## Staying signed in

You enter a server's details once. After that the app signs in with what is saved for that server, whichever method it uses:

| What happens | What the app does |
| --- | --- |
| You open the app, or tap a saved server, also after signing out | Signs in with the saved details. |
| The session ends while you use the app | Signs in again and repeats the request. An API key or signing key has no session that ends. |
| Komodo can't be reached | Keeps you signed in, shows the error, and carries on when Komodo is back. Tapping a saved server offers a retry. |
| Komodo refuses the saved details | Asks for the missing part only, with the rest filled in. It doesn't repeat a refused sign-in until you tap the server. |
| You remove the server | Deletes its saved details. |
