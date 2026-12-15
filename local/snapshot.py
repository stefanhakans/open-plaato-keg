#!/usr/bin/env python3
"""Writes a snapshot of a running server's user setup to a JSON file.

Usage: snapshot.py <server-url> <output.json>

Used by deploy-mac.sh to prove an update changed nothing: kegs' user fields,
taps, tap handles, beverages and settings. Secrets (Grainfather) are left out.
"""
import json
import sys
import urllib.request


def get(base, path):
    with urllib.request.urlopen(base + path, timeout=10) as response:
        return json.load(response)


def main():
    base, out = sys.argv[1].rstrip("/"), sys.argv[2]
    keep = {"id", "max_keg_volume", "empty_keg_weight", "measure_unit", "unit", "keg_mode_c02_beer"}
    kegs = sorted(
        ({k: v for k, v in keg.items() if k in keep or k.startswith(("my_", "desired_"))} for keg in get(base, "/api/kegs")),
        key=lambda keg: keg["id"],
    )
    snapshot = {
        "kegs": kegs,
        "taps": get(base, "/api/taps"),
        "tap_handles": get(base, "/api/tap-handles"),
        "beverages": get(base, "/api/beverages"),
        "config": {k: v for k, v in get(base, "/api/config").items() if not k.startswith("grainfather")},
    }
    with open(out, "w") as f:
        json.dump(snapshot, f, indent=1, sort_keys=True)
    print({k: (len(v) if isinstance(v, list) else "obj") for k, v in snapshot.items()})


if __name__ == "__main__":
    main()
