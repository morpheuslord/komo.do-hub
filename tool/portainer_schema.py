#!/usr/bin/env python3
"""Makes assets/api/portainer.json: which calls Portainer has and what each
one takes, for the forms and the list of all functions.

    tool/portainer_schema.py portainer/api/docs/openapi.yaml moby/api/swagger.yaml

The first file is in Portainer's source, the second in the Docker Engine's.
Unlike the Proxmox products, Portainer doesn't serve its own description.
"""

import json
import re
import sys
from pathlib import Path

import yaml

TEXT, INTEGER, NUMBER, BOOLEAN, CHOICE, PROPS, LIST = range(7)


class Loader(yaml.SafeLoader):
    """Without dates, which examples in the files are full of."""


Loader.yaml_implicit_resolvers = {
    k: [r for r in v if r[0] != "tag:yaml.org,2002:timestamp"]
    for k, v in yaml.SafeLoader.yaml_implicit_resolvers.items()
}

# Where the description names another path than the server's router has.
ROUTES = {
    "clusterrolebindings": "cluster_role_bindings",
    "clusterroles": "cluster_roles",
    "rolebindings": "role_bindings",
    "serviceaccounts": "service_accounts",
    "metrics/pods/{namespace}/{name}": "metrics/pods/namespace/{namespace}/{name}",
}
# Not for a client: agents, first setup, the paid edition.
SKIP = re.compile(
    r"^/(status$|system/upgrade|websocket|users/admin|auth|endpoints/global-key|endpoints/\{env\}/edge|restore)"
)


# What the numbers in a field name.
NAMES = {
    "TagIDs": "tag", "TagIds": "tag", "tagIds": "tag",
    "AssociatedEndpoints": "environment", "Endpoints": "environment", "EndpointID": "environment",
    "EdgeGroups": "edge-group", "Registries": "registry", "RegistryID": "registry", "RegistryId": "registry",
    "TeamLeaders": "user", "UserID": "user", "TeamID": "team", "GroupID": "environment-group", "SourceID": "source",
    "Users": "user", "Teams": "team", "users": "user", "teams": "team",
}
# Docker checks these itself; Portainer lets only administrators through.
ADMIN = re.compile(r"/(\w+/prune|swarm/\w+|nodes/\{id\}(/update)?|plugins.*)$")


def sentence(text):
    text = re.sub(r"<[^>]+>|\*\*|`", "", str(text or "")).strip().split("\n\n")[0]
    text = re.sub(r"\s+", " ", text)
    cut = re.match(r"(.{20,180}?[.!?])(\s|$)", text)
    return (cut[1] if cut else text[:180]).rstrip(".")


def main(portainer, moby):
    out = []
    doc = yaml.load(Path(portainer).read_text(), Loader)
    out += calls(doc, portainer_path)
    doc = yaml.load(Path(moby).read_text(), Loader)
    out += calls(doc, lambda p: "/endpoints/{env}/docker" + p, docker=True)
    out.sort(key=lambda m: (m["p"], m["v"]))
    target = Path(__file__).parent.parent / "assets/api/portainer.json"
    target.parent.mkdir(exist_ok=True)
    target.write_text(json.dumps(out, separators=(",", ":"), ensure_ascii=False))
    print(len(out), "calls,", target.stat().st_size // 1024, "KB")


def portainer_path(path):
    for wrong, right in ROUTES.items():
        if path.startswith("/kubernetes/") and path.endswith("/" + wrong):
            path = path[: -len(wrong)] + right
    path = re.sub(r"^/(docker|kubernetes)/\{\w+\}", r"/\1/{env}", path)
    path = re.sub(r"^/endpoints/\{id\}(?=/)", "/endpoints/{env}", path)
    return None if SKIP.match(path) else path


def calls(doc, rename, docker=False):
    def deref(s):
        seen = 0
        while isinstance(s, dict) and "$ref" in s and seen < 9:
            at = doc
            for part in s["$ref"].lstrip("#/").split("/"):
                at = at[part.replace("~1", "/")]
            s, seen = at, seen + 1
        if isinstance(s, dict) and "allOf" in s:
            whole = {k: v for k, v in s.items() if k != "allOf"}
            for part in s["allOf"]:
                part = deref(part)
                whole.setdefault("properties", {})
                whole["properties"] = {**part.get("properties", {}), **whole["properties"]}
                whole["required"] = whole.get("required", []) + part.get("required", [])
                for k in ("type", "enum", "description"):
                    if k in part:
                        whole.setdefault(k, part[k])
            s = whole
        return s or {}

    def field(name, raw, required, where=""):
        s = deref(raw)
        kind = s.get("type")
        f = {"n": name, "k": TEXT}
        words = sentence(raw.get("description") or s.get("description"))
        if words:
            f["h"] = words
        if kind == "string" and s.get("format") == "binary":
            return None
        if s.get("enum") and not (docker and kind == "boolean"):
            f["k"] = CHOICE
            f["o"] = [str(e) for e in s["enum"] if str(e) != ""]
            if kind == "integer":
                f["f"] = "number"
                names = s.get("x-enum-varnames")
                if names and len(names) == len(s["enum"]):
                    f["h"] = (f.get("h", "") + " " + ", ".join(f"{a}: {b}" for a, b in zip(s["enum"], names))).strip()
        elif kind == "integer":
            f["k"] = INTEGER
        elif kind == "number":
            f["k"] = NUMBER
        elif kind == "boolean":
            f["k"] = BOOLEAN
        elif kind == "array":
            item = deref(s.get("items", {}))
            if item.get("type") in ("string", "integer"):
                f["k"] = LIST
                if item["type"] == "integer":
                    f["e"] = {"n": name, "k": INTEGER}
            else:
                f["f"], f["l"] = "json", 1
        elif kind == "object" or "properties" in s or "additionalProperties" in s:
            f["f"], f["l"] = "json", 1
        elif where == "body" and not kind:
            f["f"], f["l"] = "json", 1
        if required:
            f["r"] = 1
        if name in NAMES and f["k"] in (INTEGER, LIST):
            f["f"] = NAMES[name]
        if re.search("password|secret|rawapikey|privatekey", name, re.I) and f["k"] == TEXT and f.get("f") != "json":
            f["s"] = 1
        if name in ("StackFileContent", "FileContent", "fileContent", "values", "content", "Note", "cert", "key"):
            f["l"] = 1
        return f

    found = []
    for path, verbs in doc["paths"].items():
        to = rename(path)
        if to is None:
            continue
        shared = verbs.get("parameters", [])
        for verb, op in verbs.items():
            if verb not in ("get", "post", "put", "patch", "delete", "head") or verb == "head":
                continue
            m = {"v": verb.upper(), "p": to, "h": sentence(op.get("summary") or op.get("description"))}
            fields, query, multipart = [], [], False
            body = None
            for p in shared + op.get("parameters", []):
                p = deref(p)
                if p["in"] == "path":
                    continue
                if p["in"] == "body":
                    body = p["schema"]
                    continue
                if p["in"] == "header":
                    continue
                spec = {**p.get("schema", {}), "description": p.get("description", "")} if "schema" in p else p
                f = field(p["name"], spec, p.get("required", False))
                if not f:
                    continue
                if docker and p["name"] == "filters":
                    f["f"], f["l"] = "json", 1
                fields.append(f)
                query.append(p["name"])
            content = (op.get("requestBody") or {}).get("content", {})
            if content:
                multipart = "multipart/form-data" in content
                body = next(iter(content.values())).get("schema")
            if body is not None:
                s = deref(body)
                if "properties" in s:
                    for name, raw in s["properties"].items():
                        f = field(name, raw, name in s.get("required", []), "body")
                        if f and not any(x["n"] == name for x in fields):
                            fields.append(f)
                elif s.get("type") == "array" or s.get("type") == "object":
                    m["w"] = 1  # The body is one value, not fields.
                    fields.append({"n": "body", "k": TEXT, "f": "json", "l": 1, "r": 1})
            policy = re.search(r"Access policy\**:?\**\s*(\w+)", str(op.get("description", "")))
            if policy and policy[1].lower().startswith("admin"):
                m["r"] = ["perm", "/", ["admin"]]
            if docker and verb != "get" and ADMIN.search(path):
                m["r"] = ["perm", "/", ["admin"]]
            if query:
                m["u"] = query
            if multipart:
                m["b"] = 1
            m["f"] = fields
            found.append(m)
    return found


if __name__ == "__main__":
    main(*sys.argv[1:])
