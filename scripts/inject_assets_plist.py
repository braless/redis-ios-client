#!/usr/bin/env python3
"""Merge actool's partial Info.plist (icons / accent color) into the built app."""
import plistlib
import sys
from pathlib import Path


def main() -> None:
    if len(sys.argv) != 3:
        raise SystemExit(
            "usage: inject_assets_plist.py <app-Info.plist> <actool-partial.plist>"
        )

    app_plist_path = Path(sys.argv[1])
    partial_path = Path(sys.argv[2])

    with app_plist_path.open("rb") as handle:
        info = plistlib.load(handle)
    with partial_path.open("rb") as handle:
        partial = plistlib.load(handle)

    for key in ("CFBundleIcons", "CFBundleIcons~ipad", "NSAccentColorName"):
        if key in partial:
            info[key] = partial[key]

    with app_plist_path.open("wb") as handle:
        plistlib.dump(info, handle)


if __name__ == "__main__":
    main()
