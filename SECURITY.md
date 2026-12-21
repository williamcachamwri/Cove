# Security Policy

## Security Posture

Cove is engineered to run entirely in macOS user space with System Integrity Protection (SIP) enabled:

- **No code injection or system modification**: Cove never patches `Dock.app`, `Finder.app`, or writes to Apple's `com.apple.dock` domain.
- **No telemetry or analytics**: Sparkle can check `appcast.xml` for updates. Weather does not fetch data until enabled. Upgrades from builds that saved Weather on by default require enabling it again to record consent.
- **Opt-in Weather network access**: When enabled, forecast requests send coordinates to Open-Meteo (`api.open-meteo.com`), and custom city search uses `geocoding-api.open-meteo.com`. Automatic location uses CoreLocation if already authorized and may send coordinates to `api.bigdatacloud.net` for a locality name. If CoreLocation is unavailable, `get.geojs.io` and `ipwho.is` may be used to estimate location from the public IP address.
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
