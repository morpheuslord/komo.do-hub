---
title: Releasing
description: "How a Rack Hub release is versioned, built, signed and published on GitHub."
---

# Releasing

Releases are built by GitHub Actions, not on a maintainer's computer. Publishing a GitHub release runs `.github/workflows/release.yml`, which builds the signed, obfuscated APKs and the app bundle from the release's tag and attaches them to the release.

## Before the first release

Add the four signing secrets described in [Build from source](build.md#in-github-actions): `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS` and `ANDROID_KEY_PASSWORD`.

The release workflow stops with an error if any of them is missing. It never signs a release with a debug key: CI makes a new debug key on every run, so phones could never install the next release over it.

## Cut a release

1. Set the version in `pubspec.yaml`, for example `version: 3.0.0+24`. The part before `+` is the version people see; the number after `+` is Android's version code and must go up with every release.
2. In `CHANGELOG.md`, move the entries under **Unreleased** into a new section for the version, with today's date, and add its link at the bottom.
3. Merge those changes to `main`.
4. On GitHub, open **Releases**, then **Draft a new release**.
5. Create a tag that matches the version: `v3.0.0` for `version: 3.0.0+24`. The leading `v` is optional, but keep to one style.
6. Write the title and notes. The version's changelog section makes a good start. Tick **Set as a pre-release** for a test release.
7. Publish it.

The workflow then runs. GitHub sends the same `published` event for releases and pre-releases, so both are built the same way.

### The tag must match `pubspec.yaml`

The workflow checks out the tag and compares it with the version in `pubspec.yaml` at that commit. They must match exactly, apart from an optional leading `v`, and the build number after `+` is not part of the tag:

| Tag | `pubspec.yaml` |
| --- | --- |
| `v2.0.0` | `version: 2.0.0+20` |
| `v3.1.0-beta.1` | `version: 3.1.0-beta.1+25` |

If they don't match, or the tag isn't a version like `v2.0.0`, the workflow stops without building anything.

## What the workflow does

1. Checks the tag, and that it matches `pubspec.yaml`.
2. Installs Flutter 3.50.4 and runs the tests.
3. Writes `android/key.properties` from the secrets.
4. Builds the APKs and the bundle with `--obfuscate --split-debug-info`.
5. Deletes the signing material from the runner.
6. Names the files and writes `SHA256SUMS`.
7. Signs each file with Sigstore, keyless, into a `.sigstore.json` bundle, and records SLSA build provenance for the APKs and the bundle in GitHub's attestation store.
8. Uploads them to the release, replacing files of the same name.
9. Keeps the Dart symbols and the R8 mapping as a private workflow artifact for 90 days. They are never attached to the release.

A release ends up with these files, for version `3.0.0`:

```text
rack-hub-3.0.0-arm64-v8a.apk
rack-hub-3.0.0-armeabi-v7a.apk
rack-hub-3.0.0-x86_64.apk
rack-hub-3.0.0.aab
SHA256SUMS
```

Files up to version 2.1.0 start with `komodo-hub-` instead. Each of them also has a Sigstore bundle beside it, like `rack-hub-3.0.0-arm64-v8a.apk.sigstore.json`.

## Check a download

Anyone can check that an APK came from this repository's Release workflow, with [cosign](https://docs.sigstore.dev/cosign/system_config/installation/) or the GitHub CLI:

```bash
cosign verify-blob rack-hub-3.0.0-arm64-v8a.apk \
  --bundle rack-hub-3.0.0-arm64-v8a.apk.sigstore.json \
  --certificate-identity-regexp '^https://github\.com/morpheuslord/(komo\.do-hub|rack-hub)/\.github/workflows/release\.yml@refs/' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com

gh attestation verify rack-hub-3.0.0-arm64-v8a.apk --repo morpheuslord/rack-hub
```

The repository was called `komo.do-hub` up to version 2.1.0, and the signatures of those releases keep that name. The `cosign` command accepts both names.

## Build an existing release again

If a run failed, for example because the secrets were not set yet, or you want to rebuild the files of a release:

1. Open the **Actions** tab and pick the **Release** workflow.
2. Choose **Run workflow**.
3. Enter the tag of the existing release, for example `v2.0.0`, and run it.

The release must already exist on GitHub; the workflow attaches files to it and does not create it. Files with the same names are replaced.

## After a release

- Download one APK and check it against `SHA256SUMS` and its Sigstore bundle (see above).
- Install it over the previous release on a phone, to make sure the update installs and your servers are still there.
