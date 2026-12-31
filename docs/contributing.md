---
title: Contributing
description: "How to report a problem, suggest a change or send code for the Rack Hub Android app."
---

# Contributing

Contributions are welcome: bug fixes, code improvements and refactors, interface improvements, documentation, and feature ideas or small features. The full guide is [CONTRIBUTING.md](https://github.com/morpheuslord/komo.do-hub/blob/main/CONTRIBUTING.md) in the repository, and the project follows its [Code of Conduct](https://github.com/morpheuslord/komo.do-hub/blob/main/CODE_OF_CONDUCT.md).

## Getting started

1. Fork the repository.
2. Create a branch from `main`:

    ```bash
    git checkout -b feature/your-feature-name
    ```

3. Make your changes. See [Build from source](build.md) to set up Flutter and run the app.
4. Commit with a clear message.
5. Push your branch and open a pull request.

## Guidelines

- Keep changes focused and small.
- Follow the existing project structure and naming.
- Talk about breaking changes in an issue before you make them.
- Run the same checks as CI before you open a pull request:

    ```bash
    dart format lib test
    flutter analyze --fatal-infos
    flutter test
    ```

- Keep the interface black and white. Colour is only for state: healthy, busy, warning, failed.
- Never log credentials, tokens or terminal contents.
- For security fixes, also read the [Security policy](security-policy.md).

## Pull requests

Include:

- A short description of what you changed.
- Why you changed it.
- Screenshots or a screen recording if the interface changes.

## Documentation

The docs are Markdown files under `docs/`, with the navigation in `mkdocs.yml`. A pull request that changes them is built with `mkdocs build --strict`, so a broken link or a page missing from the navigation fails the check. See [Build from source](build.md#docs) to preview your change.

## Adding another system

Everything but Komodo lives in `lib/systems/`. A system is one class that extends `SystemType` and one line in `lib/systems/registry.dart`. It also picks a mark from `lib/ui/drawings/systems.dart`, so that it looks like the others where people choose a system. Draw an object of your own there, not the maker's logo. The control center, the editor, encrypted storage, certificate pinning, token handling and app lock then work for it by themselves.

| Part | What it gives |
| --- | --- |
| `core/system_type.dart` | What a system has to say about itself: its name, its ways to sign in, its home screen |
| `core/system_client.dart` | Requests, uploads, downloads and websockets with the server's certificate pin, limits on sizes, and no redirects |
| `forms/` | Forms made from a description of an API |
| `areas/` | A list, a detail page and the steps of one kind of thing, from a few lines of description |
| `ui/drawings/` (in `lib/`) | The drawings, fed with figures |

`FakeAnswers` in `test/support/fake_system.dart` answers a screen from a map of paths, so a test needs no server. `SCREENSHOTS=1 flutter test --update-goldens test/systems/screens_test.dart` writes pictures of the screens to `test/goldens/`.

Send everything through `SystemClient`: a request made any other way skips the checks described in the [Security model](security.md).

## Issues

Found a bug or have an idea? Open an [issue](https://github.com/morpheuslord/komo.do-hub/issues) with a clear title and description. Questions and suggestions are welcome there too. Security problems are the exception: report those privately, as the [Security policy](security-policy.md) says.

## Thanks

Thanks to NiXTheDev for finding UI issues and layout bugs and for interaction testing, and to phil9309 for finding logic and state issues and for functional testing.
