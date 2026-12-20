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
import re
import sys

STYLE_BLOCK = (
    '<style>:root { color-scheme: light dark; } '
    'body { font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Helvetica, Arial, sans-serif; '
    'font-size: 13px; line-height: 1.5; padding: 8px 16px; } '
    'h3 { font-size: 14px; margin: 12px 0 6px; } '
    'ul { padding-left: 20px; margin: 4px 0; } '
    'li { margin: 3px 0; }</style>'
)


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--version", required=True)
    p.add_argument("--build", required=True)
    p.add_argument("--dmg", required=True)
    p.add_argument("--signature", required=True)
    p.add_argument("--notes-html-file", default="")
    p.add_argument("--min-os", default="26.0")
    p.add_argument("--channel", default="")
    p.add_argument("--appcast", default="appcast.xml")
    p.add_argument("--repo", default=os.environ.get("GITHUB_REPOSITORY", "williamcachamwri/Cove"))
    args = p.parse_args()

    if not os.path.isfile(args.dmg):
        sys.exit(f"DMG not found: {args.dmg}")
    file_size = os.path.getsize(args.dmg)
    dmg_name = os.path.basename(args.dmg)
    version = args.version.lstrip("v")
    tag = f"v{version}"
    download_url = f"https://github.com/{args.repo}/releases/download/{tag}/{dmg_name}"
    pub_date = datetime.datetime.now(datetime.timezone.utc).strftime("%a, %d %b %Y %H:%M:%S +0000")

    notes_html = ""
    if args.notes_html_file and os.path.isfile(args.notes_html_file):
        with open(args.notes_html_file, "r", encoding="utf-8") as f:
            notes_html = f.read().strip()

    channel_line = f"      <sparkle:channel>{args.channel}</sparkle:channel>\n" if args.channel else ""
    item_xml = (
        f"    <item>\n"
        f"      <title>Version {version}</title>\n"
        f"{channel_line}"
        f"      <sparkle:version>{args.build}</sparkle:version>\n"
        f"      <sparkle:shortVersionString>{version}</sparkle:shortVersionString>\n"
        f"      <sparkle:minimumSystemVersion>{args.min_os}</sparkle:minimumSystemVersion>\n"
        f"      <pubDate>{pub_date}</pubDate>\n"
        f"      <description><![CDATA[\n"
        f"        {STYLE_BLOCK}\n"
        f"        {notes_html}\n"
        f"      ]]></description>\n"
        f"      <enclosure\n"
        f"        url=\"{download_url}\"\n"
        f"        sparkle:edSignature=\"{args.signature.strip()}\"\n"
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
            f'    <link>https://github.com/{args.repo}/releases</link>\n'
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
    print(f"[Appcast] Updated {args.appcast} with v{version} (build {args.build}, {file_size} bytes)")


if __name__ == "__main__":
    main()
