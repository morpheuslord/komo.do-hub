---
title: Security policy
description: "Which versions of Rack Hub get security fixes, and how to report a vulnerability in private."
---

# Security policy

The project is developed and maintained on a best-effort basis. Only the latest code on the `main` branch is supported. The policy is also in [SECURITY.md](https://github.com/morpheuslord/komo.do-hub/blob/main/SECURITY.md).

For how the app protects your credentials, see [Security model](security.md).

## Report a security issue

Please don't open a public issue for a security problem. Report it privately instead:

- Through GitHub's [private vulnerability reporting](https://github.com/morpheuslord/komo.do-hub/security/advisories/new), or
- By email to <chiranjeevi.naidu@protonmail.com>.

A short explanation of what is wrong and how you found it is enough.

## What happens next

- The maintainer aims to acknowledge a report within 7 days.
- A confirmed vulnerability is fixed, or a plan agreed with you, within 90 days where possible.
- Disclosure is coordinated: please keep the details private until a fix is released or 90 days have passed, whichever is first. You're credited in the advisory unless you'd rather not be.

## What it covers

- App logic and data handling.
- Interface behaviour that could affect your trust or safety.
- Build or configuration issues that introduce real risk.

## What it doesn't cover

- Cosmetic or non-exploitable issues.
- Problems caused by modified setups or third-party dependencies.

Problems in Komodo Core or Periphery belong to the [Komodo project](https://github.com/moghtech/komodo).

## Fixes and contributions

Not every security fix is announced or documented. If you contribute a security fix:

- Say what you fixed.
- Say briefly why it matters.
- Don't post exploit details publicly.

## Disclosure

Please act responsibly, and don't disclose an issue publicly before it is fixed.
