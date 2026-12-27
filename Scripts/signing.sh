# Shared by build.sh and install.sh, both run from the repository root.
signing_error() {
  echo "error: $*" >&2
  exit 1
}

resolve_identity() {
  local identities candidates name
  sign_id=${CODESIGN_IDENTITY:-}
  if [[ -z "$sign_id" && -f .codesign-identity ]]; then
    sign_id=$(head -n 1 .codesign-identity | tr -d '\r\n')
  fi
  identities=$(security find-identity -v -p codesigning) || signing_error "Cannot read signing identities."
  candidates=$(awk -F'"' '$2 ~ /^(Developer ID Application|Apple Development):/ { print $2 }' <<< "$identities" | LC_ALL=C sort)
  if [[ -z "$sign_id" ]]; then
    sign_id=$(awk '/^Developer ID Application:/ {print; exit}' <<< "$candidates")
    [[ -n "$sign_id" ]] || sign_id=$(head -n 1 <<< "$candidates")
  fi
  [[ -n "$sign_id" && "$sign_id" != "-" ]] || signing_error "No stable codesigning identity found. Refusing ad-hoc signing to protect TCC permissions."
  # Resolve a pinned fingerprint to its certificate type for runtime options.
  name=$(awk -F'"' -v pin="$sign_id" '
    $2 ~ /^(Developer ID Application|Apple Development):/ {
      split($1, fields, " ")
      if ($2 == pin || fields[2] == pin) {name=$2; count++}
    }
    END {if (count == 1) print name}
  ' <<< "$identities")
  [[ -n "$name" ]] || signing_error "Signing identity unavailable or ambiguous. Pin a valid certificate fingerprint in .codesign-identity."
  sign_opts=(--force --sign "$sign_id")
  if [[ "$name" == "Developer ID Application:"* ]]; then
    sign_opts+=(--options runtime --timestamp)
  fi
  if [[ -z "${CODESIGN_IDENTITY:-}" && ! -s .codesign-identity && "$candidates" == *$'\n'* ]]; then
    printf '%s\n' "$sign_id" > .codesign-identity
  fi
}

verify_cove() {
  local bundle=$1 output dr
  codesign --verify --deep --strict "$bundle" || signing_error "Invalid signature on $bundle"
  [[ $(plutil -extract CFBundleIdentifier raw "$bundle/Contents/Info.plist") == com.william.cove ]] ||
    signing_error "Unexpected Cove bundle identifier."
  output=$(codesign -dr - "$bundle" 2>&1) || signing_error "Cannot read designated requirement for $bundle"
  dr=$(sed -n 's/^designated => //p' <<< "$output")
  [[ "$dr" == 'identifier "com.william.cove" and anchor apple generic and certificate '* && "$dr" != *cdhash* ]] ||
    signing_error "Missing or unstable designated requirement for $bundle"
  printf '%s\n' "$dr"
}
