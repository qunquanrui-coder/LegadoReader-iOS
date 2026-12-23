#!/usr/bin/env python3
"""Generate and update AltStore / AllSign / ESign compatible app source JSON files.

Outputs (both pointing to the single universal IPA so existing subscribers upgrade seamlessly):
  - apps.json     : Universal edition (LegadoReader-unsigned.ipa)
  - apps-duo.json : Universal edition alias for existing Duo subscribers (LegadoReader-unsigned.ipa)
"""

from __future__ import annotations

import argparse
import datetime as dt
import json
import pathlib
import re

REPO = "qunquanrui-coder/LegadoReader-iOS"
BUNDLE_ID = "com.qunquanrui.LegadoReader"
DEVELOPER = "qunquanrui-coder"
ICON_URL = f"https://raw.githubusercontent.com/{REPO}/main/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
WEBSITE = f"https://github.com/{REPO}"


def extract_release_summary(notes_path: pathlib.Path, max_chars: int = 900) -> str:
    if not notes_path.is_file():
        return "云卷最新版本更新。"
    raw = notes_path.read_text(encoding="utf-8").strip()
    lines = []
    in_changes = False
    for line in raw.splitlines():
        stripped = line.strip()
        if stripped.startswith("## 本版变化"):
            in_changes = True
            continue
        if in_changes and stripped.startswith("## "):
            break
        if in_changes and stripped:
            cleaned = re.sub(r"\*\*(.+?)\*\*", r"\1", stripped)
            cleaned = re.sub(r"`([^`]+)`", r"\1", cleaned)
            lines.append(cleaned)
    summary = "\n".join(lines).strip() if lines else raw
    if len(summary) > max_chars:
        summary = summary[: max_chars - 1].rstrip() + "…"
    return summary


def _semver_key(version_str: str) -> tuple[int, ...]:
    nums = [int(part) for part in re.findall(r"\d+", version_str)]
    return tuple(nums) if nums else (0,)


def build_source_payload(
    *,
    filename: str,
    source_name: str,
    app_name: str,
    subtitle: str,
    description: str,
    ipa_name: str,
    tag: str,
    build_version: str,
    size: int,
    release_date: str,
    changelog: str,
    existing_path: pathlib.Path,
) -> dict:
    version = tag.lstrip("v")
    download_url = f"https://github.com/{REPO}/releases/download/{tag}/{ipa_name}"
    source_url = f"https://raw.githubusercontent.com/{REPO}/main/{filename}"

    new_version_entry = {
        "version": version,
        "buildVersion": str(build_version),
        "date": release_date,
        "localizedDescription": changelog,
        "downloadURL": download_url,
        "size": int(size),
        "minOSVersion": "16.0",
    }

    previous_versions: list[dict] = []
    if existing_path.is_file():
        try:
            old_data = json.loads(existing_path.read_text(encoding="utf-8"))
            old_apps = old_data.get("apps", [])
            if old_apps and isinstance(old_apps[0].get("versions"), list):
                previous_versions = [
                    item
                    for item in old_apps[0]["versions"]
                    if isinstance(item, dict) and item.get("version") != version
                ]
        except Exception:
            previous_versions = []

    versions = sorted([new_version_entry] + previous_versions, key=lambda v: _semver_key(str(v.get("version", ""))), reverse=True)[:10]
    latest_entry = versions[0]

    return {
        "name": source_name,
        "subtitle": subtitle,
        "description": description,
        "iconURL": ICON_URL,
        "website": WEBSITE,
        "sourceURL": source_url,
        "apps": [
            {
                "name": app_name,
                "bundleIdentifier": BUNDLE_ID,
                "developerName": DEVELOPER,
                "subtitle": subtitle,
                "localizedDescription": description,
                "iconURL": ICON_URL,
                "tintColor": "#9B2335",
                "version": latest_entry["version"],
                "versionDate": latest_entry["date"],
                "versionDescription": latest_entry["localizedDescription"],
                "downloadURL": latest_entry["downloadURL"],
                "size": int(latest_entry["size"]),
                "versions": versions,
                "appPermissions": {
                    "entitlements": [],
                    "privacy": {},
                },
            }
        ],
        "news": [],
    }


def main() -> None:
    parser = argparse.ArgumentParser(description="Update apps.json and apps-duo.json for AllSign/AltStore.")
    parser.add_argument("--tag", required=True, help="Release tag, e.g. v6.0.0")
    parser.add_argument("--build-version", required=True, help="CFBundleVersion, e.g. 64")
    parser.add_argument("--ipa-size", type=int, default=None, help="Byte size of universal LegadoReader-unsigned.ipa")
    parser.add_argument("--standard-size", type=int, default=None, help="Legacy alias for --ipa-size")
    parser.add_argument("--duo-size", type=int, default=None, help="Legacy alias for --ipa-size")
    parser.add_argument("--date", default=dt.date.today().isoformat(), help="Release date YYYY-MM-DD")
    parser.add_argument("--notes", default="RELEASE_NOTES.md", help="Path to RELEASE_NOTES.md")
    parser.add_argument("--root", default=".", help="Repository root directory")
    args = parser.parse_args()

    ipa_size = args.ipa_size or args.standard_size or args.duo_size
    if not ipa_size or ipa_size <= 0:
        parser.error("Provide --ipa-size (or legacy --standard-size / --duo-size) with a positive byte size.")

    root = pathlib.Path(args.root).resolve()
    notes_path = pathlib.Path(args.notes)
    if not notes_path.is_absolute():
        notes_path = root / notes_path
    changelog = extract_release_summary(notes_path)

    universal_subtitle = "iPhone & iPhone Duo 通用版 · 原生 SwiftUI 阅读器"
    universal_description = (
        "纯原生 SwiftUI 与 CoreText 打造的 iOS 阅读器「云卷」（iPhone / iPhone Duo 通用版），"
        "自动适配单页与折叠双页对开排版，支持本地 .txt/.epub 阅读、Legado 规则解析、多角色听书与 WebDAV 同步。"
    )

    editions = [
        (
            "apps.json",
            "云卷 官方源",
            "云卷",
            universal_subtitle,
            universal_description,
            "LegadoReader-unsigned.ipa",
            ipa_size,
        ),
        (
            "apps-duo.json",
            "云卷 通用源",
            "云卷",
            universal_subtitle,
            universal_description,
            "LegadoReader-unsigned.ipa",
            ipa_size,
        ),
    ]

    for filename, source_name, app_name, subtitle, description, ipa_name, size in editions:
        target = root / filename
        payload = build_source_payload(
            filename=filename,
            source_name=source_name,
            app_name=app_name,
            subtitle=subtitle,
            description=description,
            ipa_name=ipa_name,
            tag=args.tag,
            build_version=args.build_version,
            size=size,
            release_date=args.date,
            changelog=changelog,
            existing_path=target,
        )
        target.write_text(json.dumps(payload, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        print(f"Updated {filename}: {app_name} {args.tag} (build {args.build_version}, {size:,} bytes)")


if __name__ == "__main__":
    main()
