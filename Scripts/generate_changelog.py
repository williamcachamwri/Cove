#!/usr/bin/env python3
"""
Generates Snapzy-style release notes (Markdown + Sparkle HTML) from conventional commits
between tags, including per-commit short SHAs and @mention contributor attribution.

Usage:
  python3 Scripts/generate_changelog.py --version 1.0.0 [--prev-tag v0.9.0] [--head HEAD]
      [--format markdown|html|release] [--repo williamcachamwri/Cove]
"""

import argparse
import html
import json
import os
import re
import subprocess
import sys
import urllib.error
import urllib.request

NOISE_RE = re.compile(
    r"^chore:\s*(bump version|release v|update appcast|update changelog|sync release)",
    re.IGNORECASE,
)
TYPE_RE = re.compile(r"^([a-z]+)(\([^)]*\))?(!)?:\s*(.*)$")
BREAKING_RE = re.compile(r"^BREAKING[ -]CHANGE:", re.MULTILINE)
COAUTHOR_RE = re.compile(r"^Co-authored-by:\s*([^<\n]+?)(?:\s*<([^>\n]+)>)?\s*$", re.IGNORECASE | re.MULTILINE)
GH_NOREPLY_RE = re.compile(r"^(?:[0-9]+\+)?([^@]+)@users\.noreply\.github\.com$", re.IGNORECASE)


def run_git(args):
    res = subprocess.run(
        ["git", *args],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        errors="replace",
    )
    if res.returncode != 0:
        return ""
    return res.stdout.rstrip("\r\n")


def is_bot(name: str, email: str = "") -> bool:
    n = (name or "").strip().lower()
    e = (email or "").strip().lower()
    return n.endswith("[bot]") or "[bot]" in e or n in ("github-actions", "dependabot", "renovate")


def find_previous_tag(head_ref: str, exclude_tag: str = "") -> str:
    tags = [t.strip() for t in run_git(["tag", "--sort=-v:refname", "--merged", head_ref]).splitlines() if t.strip()]
    for tag in tags:
        if tag == exclude_tag:
            continue
        if tag.startswith("v"):
            return tag
    return ""


def lookup_github_login(repo: str, sha: str, token: str) -> str:
    if not repo or not token:
        return ""
    url = f"https://api.github.com/repos/{repo}/commits/{sha}"
    req = urllib.request.Request(
        url,
        headers={
            "Accept": "application/vnd.github+json",
            "Authorization": f"Bearer {token}",
            "User-Agent": "Cove-Release-Bot",
        },
    )
    try:
        with urllib.request.urlopen(req, timeout=8) as resp:
            data = json.loads(resp.read().decode("utf-8"))
            author = data.get("author") or {}
            login = (author.get("login") or "").strip()
            if login and not is_bot(login):
                return login
    except (urllib.error.URLError, TimeoutError, ValueError, KeyError):
        return ""
    return ""


def resolve_handle(name: str, email: str, sha: str, repo: str, token: str, email_cache: dict) -> str:
    if is_bot(name, email):
        return ""
    key = (email or name).strip().lower()
    if key in email_cache:
        return email_cache[key]

    m = GH_NOREPLY_RE.match((email or "").strip())
    if m:
        handle = m.group(1).strip()
        if handle and not is_bot(handle):
            email_cache[key] = handle
            return handle

    login = lookup_github_login(repo, sha, token) if sha else ""
    if login:
        email_cache[key] = login
        return login

    cleaned = re.sub(r"[^A-Za-z0-9-]", "", (name or "").strip())
    if cleaned and " " not in (name or "").strip():
        email_cache[key] = cleaned
        return cleaned

    email_cache[key] = ""
    return ""


def collect_commits(prev_tag: str, head_ref: str, repo: str, token: str):
    rev_range = f"{prev_tag}..{head_ref}" if prev_tag else head_ref
    sep = "\x1f"
    rec_sep = "\x1e"
    fmt = f"%H{sep}%h{sep}%s{sep}%an{sep}%ae{sep}%b{rec_sep}"
    raw = run_git(["log", "--no-merges", f"--pretty=format:{fmt}", rev_range])
    if not raw:
        return {"breaking": [], "feat": [], "perf": [], "fix": [], "other": []}, []

    sections = {"breaking": [], "feat": [], "perf": [], "fix": [], "other": []}
    seen_subjects = set()
    contributors = []
    seen_handles = set()
    email_cache = {}

    for rec in raw.split(rec_sep):
        rec = rec.strip("\r\n")
        if not rec:
            continue
        parts = rec.split(sep)
        if len(parts) < 6:
            continue
        full_sha, short_sha, subject, author_name, author_email, body = parts[:6]
        subject = subject.strip()
        if not subject or NOISE_RE.match(subject):
            continue

        norm_key = re.sub(r"\s+", " ", subject).lower()
        if norm_key in seen_subjects:
            continue
        seen_subjects.add(norm_key)

        m = TYPE_RE.match(subject)
        ctype = ""
        is_breaking = bool(BREAKING_RE.search(body))
        desc = subject
        if m:
            ctype = m.group(1).lower()
            if m.group(3) == "!":
                is_breaking = True
            desc = m.group(4).strip()

        entry = (desc, short_sha, full_sha)
        if is_breaking:
            sections["breaking"].append(entry)
        elif ctype == "feat":
            sections["feat"].append(entry)
        elif ctype == "perf":
            sections["perf"].append(entry)
        elif ctype == "fix":
            sections["fix"].append(entry)
        elif ctype in ("refactor", "docs", "chore", "build", "ci", "style", "test"):
            sections["other"].append(entry)
        else:
            sections["other"].append(entry)

        # Credit primary author + every Co-authored-by trailer with GitHub @mention
        identities = [(author_name, author_email, full_sha)]
        for cm in COAUTHOR_RE.finditer(body):
            identities.append((cm.group(1).strip(), (cm.group(2) or "").strip(), ""))

        for nm, em, sha in identities:
            handle = resolve_handle(nm, em, sha, repo, token, email_cache)
            if handle:
                low = handle.lower()
                if low not in seen_handles:
                    seen_handles.add(low)
                    contributors.append(f"@{handle}")
            elif nm and not is_bot(nm, em):
                low = nm.lower()
                if low not in seen_handles:
                    seen_handles.add(low)
                    contributors.append(nm)

    return sections, contributors


def render_markdown(sections, contributors, repo: str, prev_tag: str, version: str, include_compare: bool) -> str:
    order = [
        ("breaking", "Breaking Changes"),
        ("feat", "Features"),
        ("perf", "Performance"),
        ("fix", "Bug Fixes"),
        ("other", "Other Changes"),
    ]
    lines = []
    for key, title in order:
        items = sections[key]
        if not items:
            continue
        lines.append(f"### {title}")
        for desc, short_sha, full_sha in items:
            if include_compare and repo:
                lines.append(f"- {desc} ([{short_sha}](https://github.com/{repo}/commit/{full_sha}))")
            else:
                lines.append(f"- {desc} ({short_sha})")
        lines.append("")

    if contributors:
        lines.append("### Contributors")
        for c in contributors:
            lines.append(f"- {c}")
        lines.append("")

    if include_compare and repo and prev_tag and version:
        tag = version if version.startswith("v") else f"v{version}"
        lines.append(f"**Full Changelog**: https://github.com/{repo}/compare/{prev_tag}...{tag}")
        lines.append("")

    if include_compare and version:
        tag = version if version.startswith("v") else f"v{version}"
        dmg_name = f"Cove-{tag}-arm64.dmg"
        lines.extend([
            "### Installation",
            "If macOS blocks the installer because this build is not notarized, remove the quarantine attribute before opening:",
            "```bash",
            f"xattr -d com.apple.quarantine ~/Downloads/{dmg_name}",
            f"open ~/Downloads/{dmg_name}",
            "```",
            "If Cove is already in `/Applications` and still blocked:",
            "```bash",
            "xattr -dr com.apple.quarantine /Applications/Cove.app",
            "open /Applications/Cove.app",
            "```",
            "",
        ])

    return "\n".join(lines).strip() + "\n"


def render_html(sections, contributors) -> str:
    order = [
        ("breaking", "⚠️ Breaking Changes"),
        ("feat", "✨ Features"),
        ("perf", "⚡ Performance"),
        ("fix", "🐛 Bug Fixes"),
        ("other", "🔧 Other Changes"),
    ]
    chunks = []
    for key, title in order:
        items = sections[key]
        if not items:
            continue
        lis = "".join(
            f"<li>{html.escape(desc)} ({html.escape(short_sha)})</li>"
            for desc, short_sha, _ in items
        )
        chunks.append(f"<h3>{html.escape(title)}</h3><ul>{lis}</ul>")
    if contributors:
        lis = "".join(f"<li>{html.escape(c)}</li>" for c in contributors)
        chunks.append(f"<h3>Contributors</h3><ul>{lis}</ul>")
    return "".join(chunks)


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--version", default="")
    p.add_argument("--prev-tag", default="")
    p.add_argument("--head", default="HEAD")
    p.add_argument("--repo", default=os.environ.get("GITHUB_REPOSITORY", "williamcachamwri/Cove"))
    p.add_argument("--format", choices=["markdown", "release", "html"], default="markdown")
    args = p.parse_args()

    exclude_tag = args.version if args.version.startswith("v") else (f"v{args.version}" if args.version else "")
    prev_tag = args.prev_tag.strip() or find_previous_tag(args.head, exclude_tag=exclude_tag)
    token = os.environ.get("GITHUB_TOKEN", os.environ.get("GH_TOKEN", ""))

    sections, contributors = collect_commits(prev_tag, args.head, args.repo, token)
    if args.format == "html":
        sys.stdout.write(render_html(sections, contributors))
    elif args.format == "release":
        sys.stdout.write(render_markdown(sections, contributors, args.repo, prev_tag, args.version, include_compare=True))
    else:
        sys.stdout.write(render_markdown(sections, contributors, args.repo, prev_tag, args.version, include_compare=False))


if __name__ == "__main__":
    main()
