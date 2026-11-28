#!/usr/bin/env python3
"""Generate an AltStore / SideStore compatible source JSON for Nocturne releases."""

from __future__ import annotations

import argparse
import datetime
import hashlib
import json
from pathlib import Path


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def build_source(repo: str, tag: str, version: str, ipa_path: Path) -> dict:
    owner = repo.split("/")[0] if "/" in repo else "Nocturne"
    size_bytes = ipa_path.stat().st_size
    checksum = sha256_file(ipa_path)
    release_date = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    download_url = f"https://github.com/{repo}/releases/download/{tag}/Nocturne.ipa"
    icon_url = f"https://raw.githubusercontent.com/{repo}/{tag}/App/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"

    return {
        "name": "Nocturne Camera Source",
        "identifier": "com.nocturne.camera.source",
        "subtitle": "Pro astrophotography & manual sky camera for iPhone",
        "description": "Official release feed for Nocturne, an offline pro camera and astrophotography stacking app for iOS.",
        "iconURL": icon_url,
        "website": f"https://github.com/{repo}",
        "tintColor": "#F59E0B",
        "apps": [
            {
                "name": "Nocturne",
                "bundleIdentifier": "com.nocturne.camera",
                "developerName": owner,
                "subtitle": "Pro Astro & Sky Camera",
                "localizedDescription": (
                    "Offline professional camera app for iPhone with full manual controls, "
                    "Bayer RAW / ProRAW capture, Metal frame stacking, astrophotography presets, "
                    "and an offline sky planner."
                ),
                "iconURL": icon_url,
                "tintColor": "#F59E0B",
                "category": "photo-video",
                "versions": [
                    {
                        "version": version,
                        "date": release_date,
                        "localizedDescription": f"Nocturne {tag} release build.",
                        "downloadURL": download_url,
                        "size": size_bytes,
                        "sha256": checksum,
                        "minOSVersion": "17.0",
                    }
                ],
                "appPermissions": {
                    "entitlements": [],
                    "privacy": {
                        "NSCameraUsageDescription": "Nocturne needs access to the camera to preview and capture photographs.",
                        "NSPhotoLibraryAddUsageDescription": "Nocturne saves captured photos, RAW DNGs, and stacked images to your Photos library.",
                        "NSPhotoLibraryUsageDescription": "Nocturne reads your saved captures so you can review them in the in-app gallery.",
                        "NSLocationWhenInUseUsageDescription": "Nocturne computes offline sun, moon, and Milky Way positions and optionally tags photo EXIF GPS metadata.",
                        "NSMotionUsageDescription": "Nocturne uses motion sensors for the digital horizon level, tripod stability detection, and AR sky overlay.",
                    },
                },
            }
        ],
        "news": [],
    }


def main() -> None:
    parser = argparse.ArgumentParser(description="Generate AltStore/SideStore source JSON.")
    parser.add_argument("--repo", required=True, help="GitHub repository in owner/name format")
    parser.add_argument("--tag", required=True, help="Git tag, e.g. v0.1.0")
    parser.add_argument("--version", required=True, help="Semantic version without leading v")
    parser.add_argument("--ipa", required=True, type=Path, help="Path to built Nocturne.ipa")
    parser.add_argument("--output", required=True, type=Path, help="Destination path for altstore-source.json")
    args = parser.parse_args()

    payload = build_source(args.repo, args.tag, args.version, args.ipa)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
