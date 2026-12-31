"""MkDocs hooks for the documentation site. mkdocs.yml loads this file.

Every address is made from site_url and repo_url, so moving the site means changing mkdocs.yml.
"""

import re
import struct
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def _png_size(path):
    with path.open("rb") as file:
        head = file.read(24)
    if head[:8] != b"\x89PNG\r\n\x1a\n":
        return None
    return struct.unpack(">II", head[16:24])


def on_page_content(html, page, config, files):
    """Give pictures their size, so text doesn't jump, and load them only when they are needed.

    A lazy picture that the light or dark theme hides is never downloaded.
    """
    here = (Path(config["docs_dir"]) / page.file.src_uri).parent
    built = Path(config["docs_dir"]) / page.file.dest_uri

    def add(match):
        tag = match.group(0)
        source = re.search(r'src="([^":]+\.png)"', tag)
        if not source or "loading=" in tag:
            return tag
        path = (built.parent / source.group(1)).resolve()
        if not path.is_file():
            path = (here / source.group(1)).resolve()
        size = _png_size(path) if path.is_file() else None
        if not size:
            return tag
        extra = f' width="{size[0]}" height="{size[1]}" loading="lazy" decoding="async"'
        return tag.replace("<img", "<img" + extra, 1)

    return re.sub(r"<img\b[^>]*>", add, html)


def _version():
    text = (ROOT / "pubspec.yaml").read_text(encoding="utf-8")
    return re.search(r"^version:\s*([^+\s]+)", text, re.MULTILINE).group(1)


def on_page_context(context, page, config, nav):
    """Describe the app and the page to search engines, with facts only."""
    site = config["site_url"]
    repo = config["repo_url"]
    app = {
        "@type": "SoftwareApplication",
        "@id": site + "#app",
        "name": config["site_name"],
        "alternateName": "Komodo Hub",
        "description": config["site_description"],
        "url": site,
        "image": site + "assets/social/rack-hub.png",
        "applicationCategory": "UtilitiesApplication",
        "operatingSystem": "Android 8.0 or later",
        "softwareVersion": _version(),
        "downloadUrl": repo + "/releases/latest",
        "license": "https://www.apache.org/licenses/LICENSE-2.0",
        "isAccessibleForFree": True,
        "offers": {"@type": "Offer", "price": 0, "priceCurrency": "USD"},
        "author": {
            "@type": "Person",
            "name": config["site_author"],
            "url": "https://github.com/morpheuslord",
        },
        "sameAs": repo,
    }
    meta = page.meta or {}
    if page.is_homepage:
        graph = [{"@type": "WebSite", "@id": site + "#site", "name": config["site_name"], "url": site}, app]
    else:
        graph = [
            {
                "@type": "WebPage",
                "@id": page.canonical_url,
                "url": page.canonical_url,
                "name": meta.get("title") or page.title,
                "description": meta.get("description") or config["site_description"],
                "about": {"@id": site + "#app"},
            },
            {
                "@type": "BreadcrumbList",
                "itemListElement": [
                    {"@type": "ListItem", "position": 1, "name": config["site_name"], "item": site},
                    {"@type": "ListItem", "position": 2, "name": page.title, "item": page.canonical_url},
                ],
            },
        ]
        if meta.get("social"):
            graph.append(app)
    context["structured_data"] = {"@context": "https://schema.org", "@graph": graph}
    return context
