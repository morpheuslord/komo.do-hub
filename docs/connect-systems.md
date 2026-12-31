---
title: Connect to Proxmox and Portainer
description: "Addresses, API tokens, access tokens, two-factor codes and OpenID: how to sign in to Proxmox VE, Backup Server and Portainer from Android."
---

# Connect to Proxmox and Portainer

Tap **Get started** on the welcome screen, or **Add a connection** in the [control center](control-center.md), and choose the system. Its page asks for the address first, reads which ways to sign in that server offers, and shows only those.

<div class="screens" markdown>
<figure markdown>
![Choose a system](screenshots/choose_system_light.png){ .only-light }
![Choose a system, dark](screenshots/choose_system_dark.png){ .only-dark }
</figure>
<figure markdown>
![Connect to Proxmox VE](screenshots/connect_pve_light.png){ .only-light }
![Connect to Proxmox VE, dark](screenshots/connect_pve_dark.png){ .only-dark }
</figure>
</div>

| System | Usual address |
| --- | --- |
| Proxmox VE | `https://pve.example.com:8006` |
| Proxmox Backup Server | `https://pbs.example.com:8007` |
| Proxmox Datacenter Manager | `https://pdm.example.com:8443` |
| Portainer | `https://portainer.example.com:9443` |

For a cluster, one node's address is enough: the app reaches the others through it.

These systems usually come with a self-signed certificate. The app shows its SHA-256 fingerprint and asks before it trusts it, as it does [for Komodo](connect.md#self-signed-certificates). Plain HTTP is refused until you allow it for that connection.

## Ways to sign in

| | Proxmox VE, Backup Server, Datacenter Manager | Portainer |
| --- | --- | --- |
| **Username and password** | Every realm that checks a password: PAM, the server's own, LDAP and Active Directory | Portainer's own accounts, LDAP and Active Directory |
| **Second factor** | One-time code, Yubico key or recovery key, after the password | Portainer has none |
| **Outside login** | OpenID Connect, in your phone's browser | OAuth works only on Portainer's own page. Make an access token there and use that |
| **Token** | API token: `root@pam!phone` and its secret | Access token, from **My account** |

A passkey or security key works only on the server's own web address, so no app can use one. For such an account, use a token, or add a one-time code as a second factor.

### Outside login

**Login page** opens your provider in the phone's own browser, never inside the app, and the app gets the answer back on the phone itself. The provider has to know the address the app shows on that screen, so add it to the allowed redirect addresses there first.

### Tokens

A token is the best fit for a phone: it works without a password, you can limit what it may do, let it end by itself, and delete it without touching your account.

- **Proxmox VE:** **Datacenter**, **Permissions**, **API Tokens**. With **Privilege Separation** on, the token needs permissions of its own.
- **Backup Server:** **Configuration**, **Access Control**, **API Token**. It always needs permissions of its own.
- **Datacenter Manager:** **Configuration**, **Access Control**, **API Tokens**. It always needs permissions of its own.
- **Portainer:** **My account**, **Access tokens**. It may do what your account may do.

## Sign in without a code

An account with a second factor would ask for a code each time its session ends. After you have signed in with a code once, the app offers to make an API token for itself on Proxmox VE, Backup Server or Datacenter Manager, and signs in with that.

- You choose what the token may do: everything your account may do, only guests, storage and backups (Proxmox VE), or view only.
- You choose its name, such as `rackhub-3f9c`, and when it ends: after a year unless you pick another time.
- The token is saved encrypted on the phone. The secret of your authenticator app is never asked for or saved.
- **Delete this app's token** in the control center deletes it on the server. The app offers that too when you remove the connection. When you sign in to the same server again in another way, the app deletes the token it made before, or tells you that it couldn't.
- A password you signed in with stays saved beside the token, encrypted, for the few steps that no token may do.
- When the token has ended, the app asks you to sign in again and offers to make a new one.

This works for accounts that sign in with a passkey or through OpenID as well, once you have signed in one time with something the app can use.

Without a token the app renews your session while you use it, so a code is asked for only after a longer break. If a server allows no tokens for an account, the app says so and asks for the code.

Some steps are refused to every token, such as changing a password on Proxmox VE. The app then says why and asks for your own sign-in for that one step.

## Which account to use

The app shows what the signed-in account may do, and leaves out pages and steps it may not use. An account with only the rights you need on the go is the safest choice for a phone.
