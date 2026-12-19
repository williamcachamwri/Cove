# DockClone

Pure C / Objective-C macOS Dock clone built from arm64e binary analysis of Dock.app.

## Constraints
- Zero Swift files (.c, .h, .m only)
- Never modifies com.apple.dock or kills system Dock
- Strict -Wall -Wextra -Werror across Release, Debug, ASan, and TSan
