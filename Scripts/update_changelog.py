#!/usr/bin/env python3
"""
Prepends (or idempotently replaces) a release section in CHANGELOG.md right under ## [Unreleased].
"""

import argparse
import datetime
import os
import re
import sys

SEMVER_RE = re.compile(
    r"^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)"
    r"(?:-((?:0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*)"
    r"(?:\.(?:0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*))*))?$"
)


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--version", required=True)
    p.add_argument("--notes-file", required=True)
    p.add_argument("--changelog", default="CHANGELOG.md")
    p.add_argument("--date", default=datetime.date.today().isoformat())
    args = p.parse_args()

    raw_ver = args.version
    if "\n" in raw_ver or "\r" in raw_ver:
        sys.exit(f"Invalid version: {raw_ver!r}")
    version = raw_ver
    if version.startswith("v"):
        version = version[1:]
    if not SEMVER_RE.fullmatch(version):
        sys.exit(f"Invalid SemVer version: {raw_ver!r}")
    with open(args.notes_file, "r", encoding="utf-8") as f:
        notes = f.read().strip()

    section = f"## [{version}] - {args.date}\n\n{notes}\n"

    if os.path.isfile(args.changelog):
        with open(args.changelog, "r", encoding="utf-8") as f:
            content = f.read()
    else:
        content = (
            "# Changelog\n\n"
            "All notable changes to Cove will be documented in this file.\n\n"
            "The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),\n"
            "and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).\n\n"
            "## [Unreleased]\n\n"
        )

    # Remove existing section for same version if re-running
    dup_re = re.compile(
        r"## \[" + re.escape(version) + r"\][^\n]*\n.*?(?=\n## \[|\Z)",
        re.DOTALL,
    )
    content = dup_re.sub("", content).rstrip() + "\n"

    marker = "## [Unreleased]"
    if marker in content:
        idx = content.index(marker) + len(marker)
        head = content[:idx]
        tail = content[idx:].lstrip("\n")
        content = f"{head}\n\n{section}\n{tail}"
    else:
        content = f"{content}\n{section}"

    with open(args.changelog, "w", encoding="utf-8") as f:
        f.write(content.rstrip() + "\n")
    print(f"[Changelog] Updated {args.changelog} with [{version}] - {args.date}")


if __name__ == "__main__":
    main()
