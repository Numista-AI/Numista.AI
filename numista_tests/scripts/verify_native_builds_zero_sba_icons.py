"""Verify native Android/iOS/Windows assets & build trees contain zero SBA icons."""

from __future__ import annotations

import hashlib
import os
import sys

VOSB_SHA256 = "61505b6902a89fdd1d16fcc34bcedd0277f86d3273d532fd317eeeefeaea5cd6"
SDVOSB_SHA256 = "20ac370c29590e5aa8a384a8d5c781d191034db1dca8e46122b1b9a25e71e3bc"
BANNED_SHA256 = {VOSB_SHA256, SDVOSB_SHA256}


def main() -> int:
    repo_root = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
    mobile_root = os.path.join(repo_root, "numista_mobile")
    pubspec_path = os.path.join(mobile_root, "pubspec.yaml")
    pubspec = open(pubspec_path, "r", encoding="utf-8").read()
    if "sba-icons" in pubspec.lower() or "sba_vosb" in pubspec.lower() or "sba_sdvosb" in pubspec.lower():
        print("FAIL: pubspec.yaml references SBA icon assets")
        return 1

    # Check web-only icon presence & exact SHA-256
    web_vosb = os.path.join(mobile_root, "web", "sba-icons", "sba_vosb_certified.png")
    web_sdvosb = os.path.join(mobile_root, "web", "sba-icons", "sba_sdvosb_certified.png")
    for p, exp in ((web_vosb, VOSB_SHA256), (web_sdvosb, SDVOSB_SHA256)):
        if not os.path.isfile(p):
            print(f"FAIL: missing web icon {p}")
            return 1
        actual = hashlib.sha256(open(p, "rb").read()).hexdigest()
        if actual != exp:
            print(f"FAIL: SHA mismatch for {p}: {actual} != {exp}")
            return 1

    # Scan native & non-web asset trees (plus any built native asset manifests)
    scan_dirs = [
        os.path.join(mobile_root, "assets"),
        os.path.join(mobile_root, "android"),
        os.path.join(mobile_root, "ios"),
        os.path.join(mobile_root, "windows"),
        os.path.join(mobile_root, "web", "icons"),
    ]
    checked = 0
    for sd in scan_dirs:
        if not os.path.isdir(sd):
            continue
        for dp, _, fns in os.walk(sd):
            for fn in fns:
                fp = os.path.join(dp, fn)
                fl = fn.lower()
                if "sba_" in fl or "vetcert" in fl or "vosb" in fl or "sdvosb" in fl:
                    print(f"FAIL: banned SBA filename in native/icon tree: {fp}")
                    return 1
                try:
                    h = hashlib.sha256(open(fp, "rb").read()).hexdigest()
                    checked += 1
                    if h in BANNED_SHA256:
                        print(f"FAIL: SBA icon bytes found outside web/sba-icons: {fp}")
                        return 1
                except OSError:
                    pass

    print(f"PASS: web/sba-icons SHA-256 verified; {checked} native/icon files clean (0 SBA icons).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
