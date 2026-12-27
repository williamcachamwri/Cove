#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/signing.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
unset CODESIGN_IDENTITY
security() { printf '%s\n' "$fixtures"; }
fixtures=''
if (resolve_identity) 2>/dev/null; then exit 1; fi
fixtures='  1) ABC "Apple Development: Team"
  2) DEF "Developer ID Application: Z"
  3) FED "Developer ID Application: A"'
resolve_identity
[[ "$sign_id" == 'Developer ID Application: A' && $(cat .codesign-identity) == "$sign_id" ]]
[[ "${sign_opts[*]}" == *'--options runtime --timestamp' ]]
echo ABC > .codesign-identity
resolve_identity
[[ "$sign_id" == ABC && ${#sign_opts[@]} == 3 ]]
CODESIGN_IDENTITY=DEF
resolve_identity
[[ "$sign_id" == DEF && "${sign_opts[*]}" == *'--options runtime --timestamp' ]]
for pin in - unavailable; do
  if (CODESIGN_IDENTITY=$pin resolve_identity) 2>/dev/null; then exit 1; fi
done
plutil() { echo com.william.cove; }
codesign() {
  if [[ "$1" == -dr ]]; then echo "designated => $dr_fixture" >&2; fi
}
dr_fixture='identifier "com.william.cove" and anchor apple generic and certificate leaf[subject.CN] = "Apple Development: Team"'
[[ $(verify_cove example) == "$dr_fixture" ]]
dr_fixture="$dr_fixture and cdhash H\"abc\""
if (verify_cove example) 2>/dev/null; then exit 1; fi
echo "Signing safeguards passed"
