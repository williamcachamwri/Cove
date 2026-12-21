#!/usr/bin/env python3
"""
Regression tests for Cove release workflow security, SemVer validation,
XML escaping, and monotonic Sparkle build numbering.
"""

import os
import re
import struct
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET

REPO_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
SCRIPTS_DIR = os.path.join(REPO_ROOT, "Scripts")
RELEASE_YML = os.path.join(REPO_ROOT, ".github", "workflows", "release.yml")
sys.path.insert(0, SCRIPTS_DIR)

import update_appcast  # noqa: E402


class TestReleaseSecurity(unittest.TestCase):
    def test_valid_semver_accepted(self):
        cases = [
            ("1.0.0", "1.0.0"),
            ("v1.0.0", "1.0.0"),
            ("0.1.0", "0.1.0"),
            ("1.2.3-beta.1", "1.2.3-beta.1"),
            ("v2.10.4-rc.1.exp", "2.10.4-rc.1.exp"),
            ("10.0.0-alpha-1", "10.0.0-alpha-1"),
        ]
        for raw, expected in cases:
            self.assertEqual(update_appcast.validate_semver(raw), expected, raw)

    def test_malicious_and_invalid_inputs_rejected(self):
        marker = os.path.join(tempfile.gettempdir(), f"cove-inj-test-{os.getpid()}")
        if os.path.exists(marker):
            os.unlink(marker)

        bad_inputs = [
            "",
            "   ",
            "1.0",
            "1",
            "vv1.0.0",
            "01.2.3",
            "1.02.3",
            "1.2.03",
            "1.0.0+build.1",
            "1.0.0 ",
            f'1.0.0"; touch {marker}; echo "',
            f"1.0.0' ; touch {marker} ; '",
            f"1.0.0; touch {marker}",
            f"1.0.0 && touch {marker}",
            f"1.0.0 | touch {marker}",
            f"$(touch {marker})",
            f"`touch {marker}`",
            f"1.0.0\nVERSION=9.9.9\n",
            "1.0.0\r\nmalicious=true",
            "../1.0.0",
            "1.0.0/../../etc/passwd",
            "<script>alert(1)</script>",
        ]
        for bad in bad_inputs:
            with self.assertRaises(ValueError, msg=f"Should reject: {bad!r}"):
                update_appcast.validate_semver(bad)

            # Verify CLI wrapper in bash never executes injected commands
            res = subprocess.run(
                [
                    "/bin/bash",
                    "-euo",
                    "pipefail",
                    "-c",
                    'python3 "$1" --validate-version --version "$2"',
                    "_",
                    os.path.join(SCRIPTS_DIR, "update_appcast.py"),
                    bad,
                ],
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
            )
            self.assertNotEqual(res.returncode, 0, f"CLI must reject: {bad!r}")
            self.assertFalse(os.path.exists(marker), f"Shell injection executed for: {bad!r}")

    def test_release_workflow_has_no_direct_run_interpolation_and_is_hardened(self):
        with open(RELEASE_YML, "r", encoding="utf-8") as f:
            content = f.read()

        # No ${{ inputs.* }} or ${{ steps.*.outputs.* }} anywhere inside a `run:` block
        lines = content.splitlines()
        in_run = False
        run_indent = 0
        for idx, line in enumerate(lines, 1):
            stripped = line.lstrip()
            indent = len(line) - len(stripped)
            if re.match(r"^(-\s+)?run:\s*\|?", stripped):
                in_run = True
                run_indent = indent
                if "${{" in line:
                    self.fail(f"release.yml:{idx}: direct expression in run line: {line}")
                continue
            if in_run:
                if stripped and indent <= run_indent:
                    in_run = False
                elif "${{" in line:
                    self.fail(f"release.yml:{idx}: direct expression inside run block: {line}")

        # Workflow-level permissions locked down; job-level contents: write present
        self.assertIn("permissions: {}", content)
        self.assertIn("contents: write", content)

        # Third-party actions pinned to 40-char commit SHAs
        for m in re.finditer(r"uses:\s*([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)@([^\s#]+)", content):
            action, ref = m.group(1), m.group(2)
            self.assertRegex(ref, r"^[0-9a-f]{40}$", f"{action} must be pinned to a commit SHA, got {ref}")

        # Ensure bash 3.2 unsafe empty array expansion isn't present
        self.assertNotIn('"${PRE_ARGS[@]}"', content)

    def test_create_dmg_rejects_injection_version(self):
        with tempfile.TemporaryDirectory() as tmp:
            fake_app = os.path.join(tmp, "Cove.app")
            os.makedirs(fake_app)
            for bad in ['1.0.0" & do shell script "id', "1.0.0;id", "1.0.0\n2.0.0", "$(id)"]:
                res = subprocess.run(
                    [os.path.join(SCRIPTS_DIR, "create_dmg.sh"), fake_app, os.path.join(tmp, "out.dmg"), bad],
                    stdout=subprocess.PIPE,
                    stderr=subprocess.PIPE,
                    text=True,
                )
                self.assertNotEqual(res.returncode, 0, f"create_dmg.sh must reject {bad!r}")

    def test_update_changelog_rejects_invalid_version(self):
        with tempfile.TemporaryDirectory() as tmp:
            notes = os.path.join(tmp, "notes.md")
            with open(notes, "w", encoding="utf-8") as f:
                f.write("### Bug Fixes\n- fix\n")
            res = subprocess.run(
                [
                    sys.executable,
                    os.path.join(SCRIPTS_DIR, "update_changelog.py"),
                    "--version",
                    "1.0.0\n## [9.9.9]",
                    "--notes-file",
                    notes,
                    "--changelog",
                    os.path.join(tmp, "CHANGELOG.md"),
                ],
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
            )
            self.assertNotEqual(res.returncode, 0)

    def test_update_appcast_validation_and_xml_escaping(self):
        with tempfile.TemporaryDirectory() as tmp:
            dmg = os.path.join(tmp, "Cove-v1.0.1-arm64.dmg")
            with open(dmg, "wb") as f:
                f.write(b"fake-dmg-bytes")
            notes = os.path.join(tmp, "notes.html")
            with open(notes, "w", encoding="utf-8") as f:
                f.write("<h3>Fix</h3><p>safe ]]> text</p>")
            appcast = os.path.join(tmp, "appcast.xml")

            # Reject bad signature / build / channel
            for extra in [
                ["--signature", 'abc" onload="evil'],
                ["--build", "0"],
                ["--build", "abc"],
                ["--build", "-5"],
                ["--channel", "beta</sparkle:channel><evil/>"],
                ["--repo", "org/repo?x=1"],
            ]:
                cmd = [
                    sys.executable,
                    os.path.join(SCRIPTS_DIR, "update_appcast.py"),
                    "--version", "1.0.1",
                    "--build", "245",
                    "--dmg", dmg,
                    "--signature", "QUJDRA==",
                    "--appcast", appcast,
                ]
                # Override matching arg
                flag = extra[0]
                if flag in cmd:
                    idx = cmd.index(flag)
                    cmd[idx + 1] = extra[1]
                else:
                    cmd.extend(extra)
                res = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
                self.assertNotEqual(res.returncode, 0, f"update_appcast must reject {extra}")

            # Valid update produces parseable XML and preserves CDATA safety
            res = subprocess.run(
                [
                    sys.executable,
                    os.path.join(SCRIPTS_DIR, "update_appcast.py"),
                    "--version", "1.0.1",
                    "--build", "245",
                    "--dmg", dmg,
                    "--signature", "QUJDRA==",
                    "--notes-html-file", notes,
                    "--appcast", appcast,
                ],
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
            )
            self.assertEqual(res.returncode, 0, res.stderr)
            ET.parse(appcast)

    def test_monotonic_build_number_handles_repeated_release_same_commit(self):
        with tempfile.TemporaryDirectory() as tmp:
            appcast = os.path.join(tmp, "appcast.xml")
            plist = os.path.join(tmp, "Info.plist")
            with open(appcast, "w", encoding="utf-8") as f:
                f.write(
                    '<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">'
                    "<channel><item><sparkle:version>244</sparkle:version></item></channel></rss>"
                )
            with open(plist, "w", encoding="utf-8") as f:
                f.write(
                    '<?xml version="1.0" encoding="UTF-8"?>'
                    '<plist version="1.0"><dict><key>CFBundleVersion</key><string>244</string></dict></plist>'
                )

            # Same commit count (244) must strictly increment to 245
            b1 = update_appcast.compute_next_build_number(244, appcast, plist)
            self.assertEqual(b1, 245)

            # Re-release from same commit after appcast moved to 245 must increment to 246
            extra_xml = (
                '<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">'
                "<channel><item><sparkle:version>245</sparkle:version></item></channel></rss>"
            )
            b2 = update_appcast.compute_next_build_number(244, appcast, plist, extra_appcast_xml=extra_xml)
            self.assertEqual(b2, 246)

            # Higher commit count wins when strictly greater than existing + 1
            b3 = update_appcast.compute_next_build_number(300, appcast, plist, extra_appcast_xml=extra_xml)
            self.assertEqual(b3, 300)

    def test_fallback_app_icon_icns_has_full_resolutions(self):
        icns_path = os.path.join(REPO_ROOT, "Resources", "AppIcon.icns")
        with open(icns_path, "rb") as f:
            data = f.read()
        self.assertGreaterEqual(len(data), 16)
        magic, total = struct.unpack(">4sI", data[:8])
        self.assertEqual(magic, b"icns")
        self.assertEqual(total, len(data))
        chunks = set()
        off = 8
        while off + 8 <= len(data):
            tag, sz = struct.unpack(">4sI", data[off : off + 8])
            self.assertGreaterEqual(sz, 8)
            chunks.add(tag.decode("latin1"))
            off += sz
        # macOS 14/15 fallback AppIcon.icns must include full Retina resolutions up to 1024px (ic10).
        for required in ("ic07", "ic08", "ic09", "ic10", "ic11", "ic12", "ic13", "ic14"):
            self.assertIn(required, chunks, f"Resources/AppIcon.icns missing {required} chunk")


if __name__ == "__main__":
    unittest.main()
