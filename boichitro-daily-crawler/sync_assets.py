#!/usr/bin/env python3
"""Copy the crawled catalogue JSON files into the Flutter app's assets.

Run this after any crawler (or let the daily GitHub Actions workflow run it):

    python boichitro-daily-crawler/sync_assets.py

Every ``<name>-crawler/<name>.json`` is copied to
``assets/catalogues/<name>.json`` so the app bundles the same data.
"""
from __future__ import annotations

import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
REPO = ROOT.parent
ASSETS = REPO / "assets" / "catalogues"


def main() -> int:
    ASSETS.mkdir(parents=True, exist_ok=True)

    updated: list[str] = []
    unchanged: list[str] = []
    for source in sorted(ROOT.glob("*-crawler/*.json")):
        if source.name.startswith("."):
            # Skip caches such as .patrabharati_cache.json.
            continue
        target = ASSETS / source.name
        if target.exists() and target.read_bytes() == source.read_bytes():
            unchanged.append(source.name)
            continue
        shutil.copy2(source, target)
        updated.append(source.name)

    if updated:
        print(f"Synced into {ASSETS}: {', '.join(updated)}")
    if unchanged:
        print(f"Already up to date: {', '.join(unchanged)}")
    if not updated and not unchanged:
        print("No catalogue JSON files found.", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
