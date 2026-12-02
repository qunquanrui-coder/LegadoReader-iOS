#!/usr/bin/env python3
"""Generate and update AltStore / AllSign (全能签) / ESign (轻松签) compatible app source JSON files.

Outputs:
  - apps-duo.json : iPhone Duo edition (LegadoReader-iPhoneDuo-unsigned.ipa)
  - apps.json     : Standard iPhone edition (LegadoReader-unsigned.ipa)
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
        return "风读小说最新版本更新。"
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

    versions = [new_version_entry] + previous_versions[:9]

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
                "tintColor": "#4F46E5",
                "version": version,
                "versionDate": release_date,
                "versionDescription": changelog,
                "downloadURL": download_url,
                "size": int(size),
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
    parser.add_argument("--tag", required=True, help="Release tag, e.g. v4.3.1")
    parser.add_argument("--build-version", required=True, help="CFBundleVersion, e.g. 49")
    parser.add_argument("--standard-size", type=int, required=True, help="Byte size of LegadoReader-unsigned.ipa")
    parser.add_argument("--duo-size", type=int, required=True, help="Byte size of LegadoReader-iPhoneDuo-unsigned.ipa")
    parser.add_argument("--date", default=dt.date.today().isoformat(), help="Release date YYYY-MM-DD")
    parser.add_argument("--notes", default="RELEASE_NOTES.md", help="Path to RELEASE_NOTES.md")
    parser.add_argument("--root", default=".", help="Repository root directory")
    args = parser.parse_args()

    root = pathlib.Path(args.root).resolve()
    changelog = extract_release_summary(root / args.notes)

    editions = [
        (
            "apps-duo.json",
            "风读小说 Duo 专属源",
            "风读小说 Duo",
            "iPhone Duo 折叠双屏专享版 · 原生 SwiftUI 书源阅读器",
            "纯原生 SwiftUI 打造的 iOS 小说阅读器（iPhone Duo 双屏专享版），支持内屏横展双页对开、外屏及竖屏单页自适应、书架下拉追更、10 主播多角色剧场听书、起点/纵横实时新书热榜与全量备份恢复。",
            "LegadoReader-iPhoneDuo-unsigned.ipa",
            args.duo_size,
        ),
        (
            "apps.json",
            "风读小说 官方源",
            "风读小说",
            "标准 iPhone 版 · 原生 SwiftUI 书源阅读器",
            "纯原生 SwiftUI 打造的 iOS 小说阅读器（标准 iPhone 版），支持 Legado 3.0 书源规则、书架下拉追更、10 主播多角色剧场听书、起点/纵横实时新书热榜、离线缓存与全量备份恢复。",
            "LegadoReader-unsigned.ipa",
            args.standard_size,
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
