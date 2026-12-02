#!/usr/bin/env python3
"""Compare effective local hooks with deployed definitions.

Exit codes: 0 = comparison rows printed, 2 = deployed hooks unreadable,
3 = local (assembled) hooks invalid or arguments missing.
"""

import hashlib
import json
from pathlib import Path
import sys


HOOK_DEFAULTS = {
    "type": "",
    "prompt": "",
    "command": "",
    "script": "",
    "matcher": "",
    "timeout": 30,
    "model": "",
    "failMode": "allow",
    "maxRejections": None,
    "sources": [],
}
PROPERTY_DEFAULTS = {"eventType": "Stop", "activationMode": "always", "description": ""}
CASE_INSENSITIVE = {"type", "failMode", "eventType", "activationMode"}


class DeployedHooksError(ValueError):
    pass


def index_hooks(items, error=ValueError):
    if not isinstance(items, list):
        raise error("Expected a hook array")
    indexed = {}
    for item in items:
        if not isinstance(item, dict) or not isinstance(item.get("name"), str) or not item["name"]:
            raise error("Expected named hook objects")
        if item["name"] in indexed:
            raise error("Duplicate hook name: " + item["name"])
        properties = item.get("properties")
        if not isinstance(properties, dict) or not isinstance(properties.get("hook"), dict):
            raise error("Expected hook properties and definition: " + item["name"])
        indexed[item["name"]] = properties
    return indexed


def normalize(key, value, default):
    if value is None:
        value = default
    if isinstance(value, str):
        value = value.replace("\r\n", "\n").replace("\r", "\n").rstrip("\n")
        if key in CASE_INSENSITIVE:
            value = value.lower()
    elif isinstance(value, list):
        value = [normalize(key, item, None) for item in value]
    elif isinstance(value, dict):
        value = {name: normalize(name, item, None) for name, item in value.items()}
    return value


def fingerprint(properties, hook_keys):
    hook = properties["hook"]
    payload = {key: normalize(key, properties.get(key), default) for key, default in PROPERTY_DEFAULTS.items()}
    payload["hook"] = {key: normalize(key, hook.get(key), HOOK_DEFAULTS.get(key)) for key in hook_keys}
    encoded = json.dumps(payload, sort_keys=True, separators=(",", ":"), ensure_ascii=True).encode("utf-8")
    return hashlib.sha256(encoded).hexdigest()


def compare(expected, deployed):
    if not isinstance(expected, dict) or not isinstance(expected.get("hooks", []), list):
        raise ValueError("Expected assembled extras with a hooks array")
    local = index_hooks(expected.get("hooks", []))
    if isinstance(deployed, dict):
        if "value" not in deployed:
            raise DeployedHooksError("Expected deployed hooks array or value envelope")
        deployed = deployed["value"]
    remote = index_hooks(deployed, DeployedHooksError)
    rows = []
    for name, desired in local.items():
        if name not in remote:
            action = "CREATE"
        else:
            keys = set(HOOK_DEFAULTS) | set(desired["hook"])
            action = "MATCH" if fingerprint(desired, keys) == fingerprint(remote[name], keys) else "UPDATE"
        rows.append({"name": name, "action": action})
    rows.extend({"name": name, "action": "ORPHAN"} for name in remote if name not in local)
    return rows


def main(arguments):
    if len(arguments) != 2:
        print("Usage: compare-hooks.py <assembled-extras.json> <deployed-hooks.json>", file=sys.stderr)
        return 3
    try:
        expected = json.loads(Path(arguments[0]).read_text(encoding="utf-8-sig"))
        compare(expected, [])
    except (ValueError, OSError, TypeError, AttributeError) as error:
        print("Hook comparison failed: invalid assembled extras: " + str(error), file=sys.stderr)
        return 3
    try:
        deployed = json.loads(Path(arguments[1]).read_text(encoding="utf-8-sig"))
    except (ValueError, OSError) as error:
        print("Hook comparison failed: unreadable deployed hooks: " + str(error), file=sys.stderr)
        return 2
    try:
        print(json.dumps(compare(expected, deployed)))
    except DeployedHooksError as error:
        print("Hook comparison failed: unexpected deployed hooks: " + str(error), file=sys.stderr)
        return 2
    except (ValueError, TypeError, AttributeError) as error:
        print("Hook comparison failed: invalid assembled hooks: " + str(error), file=sys.stderr)
        return 3
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
