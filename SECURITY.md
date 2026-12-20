# Security Policy

## Security Posture

Cove is engineered to run entirely in macOS user space with System Integrity Protection (SIP) enabled:

- **No code injection or system modification**: Cove never patches `Dock.app`, `Finder.app`, or writes to Apple's `com.apple.dock` domain.
- **No telemetry or analytics**: Cove makes zero background network calls other than optional Sparkle 2 update checks against `appcast.xml`.
- **Cryptographically verified updates**: Every Sparkle 2 release DMG is signed with an Ed25519 private key (`SPARKLE_PRIVATE_ED_KEY` stored in GitHub Actions Secrets) and verified by Cove against `SUPublicEDKey` embedded in `Info.plist`.
- **Read-only local data access**: Optional Messages unread avatars read `~/Library/Messages/chat.db` strictly via `SQLITE_OPEN_READONLY` and never copy, mutate, or transmit message contents.
- **Ephemeral window textures**: Screen Recording snapshots used for Metal Genie minimize and Hover Window Previews stay strictly in memory and are never written to disk.

## Supported Versions

| Version | Supported |
| --- | --- |
| `1.x` (latest release) | Yes |
| `< 1.0` | No |

## Reporting a Vulnerability

If you discover a security issue (such as a memory-safety bug in C/Objective-C, privilege boundary issue, or update-verification flaw), please **do not** open a public issue.

Instead, report it privately through [GitHub Security Advisories](https://github.com/williamcachamwri/Cove/security/advisories/new). Please include:

- Steps to reproduce or a minimal proof of concept
- Affected macOS version and Cove version (`Cove -> Settings -> About`)
- Potential impact

You can expect an initial acknowledgment within 72 hours.
