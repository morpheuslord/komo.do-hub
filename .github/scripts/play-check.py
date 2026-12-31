#!/usr/bin/env python3
"""Checks a release bundle against Google Play's technical requirements.

R8 writes how much of the code it could not shrink, optimise or obfuscate into the bundle, the
figures Play Console shows. Google Play asks for at least 25% of each from February 2027 in apps
with more than 10 MB of DEX code. This holds the app to it at any size, so a broad keep rule or a
new library can't undo it unseen. It also checks 16 KB memory pages, 64-bit
libraries, and that icon fonts hold only the icons in use.

https://support.google.com/googleplay/android-developer/answer/17492799

Usage: play-check.py app-release.aab
"""

import json
import struct
import sys
import zipfile

MINIMUM = 25.0  # percent, for each of the three
PAGE = 16 * 1024
ICON_FONT = 100_000  # bytes; a whole one has five times that
SIXTY_FOUR = {"armeabi-v7a": "arm64-v8a", "x86": "x86_64"}


def load_alignments(elf: bytes) -> list[int]:
    """The alignment of every loadable segment of a 64-bit little-endian ELF file."""
    offset = struct.unpack_from("<Q", elf, 32)[0]
    size, count = struct.unpack_from("<HH", elf, 54)
    headers = (offset + i * size for i in range(count))
    return [struct.unpack_from("<Q", elf, h + 48)[0] for h in headers if struct.unpack_from("<I", elf, h)[0] == 1]


def main(path: str) -> int:
    problems = []
    with zipfile.ZipFile(path) as bundle:
        names = bundle.namelist()

        dex = sum(bundle.getinfo(n).file_size for n in names if n.startswith("base/dex/") and n.endswith(".dex"))
        print(f"DEX code: {dex / 1e6:.2f} MB")

        stats = json.loads(bundle.read("BUNDLE-METADATA/com.android.tools/r8.json"))["stats"]
        for label, key in (
            ("Shrinking", "noShrinkingPercentage"),
            ("Optimisation", "noOptimizationPercentage"),
            ("Obfuscation", "noObfuscationPercentage"),
        ):
            share = 100 - stats[key]
            print(f"{label}: {share:.1f}% of the code (at least {MINIMUM:.0f}%)")
            if share < MINIMUM:
                problems.append(f"{label} covers only {share:.1f}% of the code")

        libraries = [n for n in names if n.startswith("base/lib/") and n.endswith(".so")]
        abis = {n.split("/")[2] for n in libraries}
        print(f"Native code: {', '.join(sorted(abis))}")
        for narrow, wide in SIXTY_FOUR.items():
            if narrow in abis and wide not in abis:
                problems.append(f"{narrow} has no 64-bit {wide} counterpart")
        for name in libraries:
            if name.split("/")[2] not in SIXTY_FOUR.values():
                continue
            smallest = min(load_alignments(bundle.read(name)))
            if smallest < PAGE:
                problems.append(f"{name} is aligned to {smallest} bytes, not 16 KB")
        print(f"16 KB pages: {len(libraries)} libraries read")

        # Flutter trims icon fonts to the icons in use, but bundles the ones the app never draws whole.
        fonts = [bundle.getinfo(n) for n in names if "/lucide_icons_flutter/" in n and n.endswith(".ttf")]
        print(f"Icon fonts: {sum(f.file_size for f in fonts) / 1e3:.0f} kB")
        problems += [f"{f.filename} was bundled whole" for f in fonts if f.file_size > ICON_FONT]

    for problem in problems:
        print(f"::error::{problem}")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
