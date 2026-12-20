#!/usr/bin/env python3
"""
Prepends (or idempotently updates) a Sparkle 2 <item> entry in appcast.xml.

Usage:
  python3 Scripts/update_appcast.py \
    --version 1.0.0 --build 1000000 --dmg build/Cove-v1.0.0-arm64.dmg \
    --signature "<edSignature>" --notes-html-file notes.html \
    [--channel beta] [--appcast appcast.xml] [--repo williamcachamwri/Cove]
"""

import argparse
import datetime
import os
import plistlib
import re
import subprocess
import sys
import xml.etree.ElementTree as ET
from xml.sax.saxutils import escape as xml_escape, quoteattr as xml_quoteattr

SEMVER_RE = re.compile(
    r"^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)"
    r"(?:-((?:0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*)"
    r"(?:\.(?:0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*))*))?$"
)
POS_INT_RE = re.compile(r"^[1-9][0-9]*$")
REPO_RE = re.compile(r"^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$")
MIN_OS_RE = re.compile(r"^[0-9]+(?:\.[0-9]+){0,2}$")
CHANNEL_RE = re.compile(r"^(?:beta)?$")
ED_SIG_RE = re.compile(r"^[A-Za-z0-9+/=]+$")

STYLE_BLOCK = (
    '<style>:root { color-scheme: light dark; } '
    'body { font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Helvetica, Arial, sans-serif; '
    'font-size: 13px; line-height: 1.5; padding: 8px 16px; } '
    'h3 { font-size: 14px; margin: 12px 0 6px; } '
    'ul { padding-left: 20px; margin: 4px 0; } '
    'li { margin: 3px 0; }</style>'
)


def validate_semver(raw: str) -> str:
    if raw is None or "\n" in raw or "\r" in raw:
        raise ValueError("Version must not contain newlines")
    cleaned = raw
    if cleaned.startswith("v"):
        cleaned = cleaned[1:]
    if not SEMVER_RE.fullmatch(cleaned):
        raise ValueError(f"Invalid SemVer version: {raw!r}")
    return cleaned


def validate_build_number(raw: str) -> int:
    s = (raw or "").strip()
    if not POS_INT_RE.fullmatch(s):
        raise ValueError(f"Build number must be a positive integer: {raw!r}")
    return int(s)


def validate_repo(raw: str) -> str:
    s = (raw or "").strip()
    if not REPO_RE.fullmatch(s) or ".." in s:
        raise ValueError(f"Invalid GitHub repository slug: {raw!r}")
    return s


def validate_signature(raw: str) -> str:
    s = (raw or "").strip()
    if not s or not ED_SIG_RE.fullmatch(s):
        raise ValueError("Invalid Sparkle EdDSA signature format")
    return s


def max_build_in_appcast_xml(xml_text: str) -> int:
    max_build = 0
    if not xml_text:
        return 0
    try:
        root = ET.fromstring(xml_text)
    except ET.ParseError:
        return 0
    ns = {"sparkle": "http://www.andymatuschak.org/xml-namespaces/sparkle"}
    for elem in root.findall(".//sparkle:version", ns):
        txt = (elem.text or "").strip()
        if POS_INT_RE.fullmatch(txt):
            max_build = max(max_build, int(txt))
    return max_build


def max_build_in_info_plist(path: str) -> int:
    if not path or not os.path.isfile(path):
        return 0
    try:
        with open(path, "rb") as f:
            data = plistlib.load(f)
        val = str(data.get("CFBundleVersion", "")).strip()
        if POS_INT_RE.fullmatch(val):
            return int(val)
    except Exception:
        return 0
    return 0


def compute_next_build_number(
    commit_count: int,
    appcast_path: str = "appcast.xml",
    info_plist_path: str = "Info.plist",
    extra_appcast_xml: str = "",
) -> int:
    existing_max = 0
    if appcast_path and os.path.isfile(appcast_path):
        with open(appcast_path, "r", encoding="utf-8") as f:
            existing_max = max(existing_max, max_build_in_appcast_xml(f.read()))
    if extra_appcast_xml:
        existing_max = max(existing_max, max_build_in_appcast_xml(extra_appcast_xml))
    existing_max = max(existing_max, max_build_in_info_plist(info_plist_path))
    return max(max(1, int(commit_count)), existing_max + 1)


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--version", required=False, default="")
    p.add_argument("--build", required=False, default="")
    p.add_argument("--dmg", required=False, default="")
    p.add_argument("--signature", required=False, default="")
    p.add_argument("--notes-html-file", default="")
    p.add_argument("--min-os", default="26.0")
    p.add_argument("--channel", default="")
    p.add_argument("--appcast", default="appcast.xml")
    p.add_argument("--repo", default=os.environ.get("GITHUB_REPOSITORY", "williamcachamwri/Cove"))
    p.add_argument("--validate-version", action="store_true")
    p.add_argument("--compute-next-build", action="store_true")
    p.add_argument("--commit-count", type=int, default=0)
    p.add_argument("--info-plist", default="Info.plist")
    args = p.parse_args()

    if args.validate_version:
        try:
            print(validate_semver(args.version))
        except ValueError as exc:
            sys.exit(str(exc))
        return

    if args.compute_next_build:
        extra_xml = ""
        res = subprocess.run(
            ["git", "show", "origin/main:appcast.xml"],
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=True,
        )
        if res.returncode == 0:
            extra_xml = res.stdout
        print(compute_next_build_number(args.commit_count, args.appcast, args.info_plist, extra_xml))
        return

    try:
        version = validate_semver(args.version)
        build_num = validate_build_number(args.build)
        repo = validate_repo(args.repo)
        signature = validate_signature(args.signature)
    except ValueError as exc:
        sys.exit(str(exc))

    min_os = (args.min_os or "").strip()
    if not MIN_OS_RE.fullmatch(min_os):
        sys.exit(f"Invalid min-os version: {args.min_os!r}")
    channel = (args.channel or "").strip()
    if not CHANNEL_RE.fullmatch(channel):
        sys.exit(f"Invalid Sparkle channel: {args.channel!r}")

    if not args.dmg or not os.path.isfile(args.dmg):
        sys.exit(f"DMG not found: {args.dmg}")
    file_size = os.path.getsize(args.dmg)
    dmg_name = os.path.basename(args.dmg)
    tag = f"v{version}"
    download_url = f"https://github.com/{repo}/releases/download/{tag}/{dmg_name}"
    pub_date = datetime.datetime.now(datetime.timezone.utc).strftime("%a, %d %b %Y %H:%M:%S +0000")

    notes_html = ""
    if args.notes_html_file and os.path.isfile(args.notes_html_file):
        with open(args.notes_html_file, "r", encoding="utf-8") as f:
            notes_html = f.read().strip().replace("]]>", "]]]]><![CDATA[>")

    channel_line = f"      <sparkle:channel>{xml_escape(channel)}</sparkle:channel>\n" if channel else ""
    item_xml = (
        f"    <item>\n"
        f"      <title>Version {xml_escape(version)}</title>\n"
        f"{channel_line}"
        f"      <sparkle:version>{build_num}</sparkle:version>\n"
        f"      <sparkle:shortVersionString>{xml_escape(version)}</sparkle:shortVersionString>\n"
        f"      <sparkle:minimumSystemVersion>{xml_escape(min_os)}</sparkle:minimumSystemVersion>\n"
        f"      <pubDate>{xml_escape(pub_date)}</pubDate>\n"
        f"      <description><![CDATA[\n"
        f"        {STYLE_BLOCK}\n"
        f"        {notes_html}\n"
        f"      ]]></description>\n"
        f"      <enclosure\n"
        f"        url={xml_quoteattr(download_url)}\n"
        f"        sparkle:edSignature={xml_quoteattr(signature)}\n"
        f"        length=\"{file_size}\"\n"
        f"        type=\"application/octet-stream\"/>\n"
        f"    </item>"
    )

    if os.path.isfile(args.appcast):
        with open(args.appcast, "r", encoding="utf-8") as f:
            content = f.read()
    else:
        content = (
            '<?xml version="1.0" encoding="utf-8"?>\n'
            '<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" '
            'xmlns:dc="http://purl.org/dc/elements/1.1/">\n'
            '  <channel>\n'
            '    <title>Cove Updates</title>\n'
            f'    <link>{xml_escape(f"https://github.com/{repo}/releases")}</link>\n'
            '    <description>Cove native macOS Liquid Glass Dock updates</description>\n'
            '    <language>en</language>\n'
            '  </channel>\n'
            '</rss>\n'
        )

    # Remove existing item for the exact same version so re-runs stay idempotent
    existing_re = re.compile(
        r"\s*<item>\s*<title>Version " + re.escape(version) + r"</title>.*?</item>",
        re.DOTALL,
    )
    content = existing_re.sub("", content)

    anchor = "<language>en</language>"
    if anchor in content:
        content = content.replace(anchor, f"{anchor}\n{item_xml}", 1)
    else:
        content = content.replace("</channel>", f"{item_xml}\n  </channel>", 1)

    with open(args.appcast, "w", encoding="utf-8") as f:
        f.write(content)
    print(f"[Appcast] Updated {args.appcast} with v{version} (build {build_num}, {file_size} bytes)")


if __name__ == "__main__":
    main()
