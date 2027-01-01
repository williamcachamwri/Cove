#ifndef DK_TYPES_H
#define DK_TYPES_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Exact DockBar barOrientation values observed in Dock.app (0x1000127f4, 0x10007fb3c):
// 0 = Bottom, 1 = Left, 2 = Right
typedef enum DKOrientation {
    DKOrientationBottom = 0,
    DKOrientationLeft   = 1,
    DKOrientationRight  = 2,
} DKOrientation;

// Persisted Dock themes. Zero preserves the original system material.
// Themes 1-5 are living scenes painted in and above the Dock floor.
typedef enum DKDockFinish {
    DKDockFinishGlass = 0,
    DKDockFinishSnow = 1,
    DKDockFinishBloom = 2,
    DKDockFinishDusk = 3,
    DKDockFinishTide = 4,
    DKDockFinishMinecraft = 5,
} DKDockFinish;

// Minimize effects from DockMenus.plist (1030 Genie, 1031 Scale) + hidden Dock Suck effect (WASuckAnimation)
typedef enum DKMinimizeEffect {
    DKMinimizeEffectGenie = 0,
    DKMinimizeEffectScale = 1,
    DKMinimizeEffectSuck  = 2,
} DKMinimizeEffect;

// Tile categories mirroring Tile subclasses in Dock.app
typedef enum DKTileKind {
    DKTileKindApplication     = 0, // DOCKFileTile (app) / DOCKProcessTile (running)
    DKTileKindRecentApp       = 1, // Recent unpinned app between separators
    DKTileKindSeparator       = 2, // DOCKSeparatorTile (main apps | others, scale 0.45)
    DKTileKindRecentSeparator = 3, // DOCKSeparatorTile (pinned apps | recent apps, scale 0.45)
    DKTileKindFolder          = 4, // DOCKFolderTile / DOCKSmartFolderTile
    DKTileKindFile            = 5, // DOCKFileTile (document)
    DKTileKindURL             = 6, // DOCKURLTile
    DKTileKindMinimizedWindow = 7, // DOCKWindowTile
    DKTileKindSpacer          = 8, // DOCKSpacerTile (scale 1.0 or 0.5)
    DKTileKindTrash           = 9, // DOCKTrashTile
    DKTileKindMiniPlayer      = 10, // Inline Liquid Glass Now Playing Mini Player card
    DKTileKindAppGroup        = 11, // iOS-style App Group tile (2x2 Liquid Glass preview, 9 apps/page)
} DKTileKind;

// App Group popup presentation styles (Image 1: Liquid Glass Tile Grid, Image 2: Curved Radial Arc)
typedef enum DKAppGroupOpenStyle {
    DKAppGroupOpenStyleDefault   = 0, // Follow global preference (DKPreferences.appGroupStyle)
    DKAppGroupOpenStyleGlassGrid = 1, // Liquid Glass container + frosted sub-cards (9 apps/page)
    DKAppGroupOpenStyleRadialArc = 2, // Curved radial fan beams + angled icons + title pill beak
} DKAppGroupOpenStyle;

// Calendar Dock integration presentation styles
typedef enum DKCalendarDisplayStyle {
    DKCalendarDisplayStylePopover    = 0, // Floating 1:1 Liquid Glass Quick-Peek popover on hover / scroll
    DKCalendarDisplayStyleInlineDock = 1, // Inline Liquid Glass capsule right inside the Dock (like Messages & Mini Player)
} DKCalendarDisplayStyle;

// Weather Dock integration presentation styles
typedef enum DKWeatherDisplayStyle {
    DKWeatherDisplayStylePopover    = 0, // Floating 1:1 Liquid Glass Weather popover on Weather.app hover / scroll
    DKWeatherDisplayStyleInlineDock = 1, // Creative inline Liquid Glass Weather pill right inside the Dock
} DKWeatherDisplayStyle;

// Weather temperature unit preference
typedef enum DKWeatherTempUnit {
    DKWeatherTempUnitAuto       = 0, // Follow macOS system measurement locale
    DKWeatherTempUnitCelsius    = 1,
    DKWeatherTempUnitFahrenheit = 2,
} DKWeatherTempUnit;

// Multi-monitor Dock placement modes
typedef enum DKDisplayPlacementMode {
    DKDisplayPlacementPrimary        = 0,
    DKDisplayPlacementRoamBottomEdge = 1,
    DKDisplayPlacementActiveDisplay  = 2,
    DKDisplayPlacementPinnedDisplay  = 3,
} DKDisplayPlacementMode;

// Screen-share & streamer Privacy Shield modes
typedef enum DKPrivacyShieldMode {
    DKPrivacyShieldModeOff                  = 0,
    DKPrivacyShieldModeAutoWhenScreenShared = 1,
    DKPrivacyShieldModeAlwaysOn             = 2,
} DKPrivacyShieldMode;

// Exact DockMenus.plist showas / displayas / arrangement values
typedef enum DKStackShowAs {
    DKStackShowAsAutomatic = 0, // 6001
    DKStackShowAsFan       = 1, // 6002
    DKStackShowAsGrid      = 2, // 6003
    DKStackShowAsList      = 3, // 6004
} DKStackShowAs;

typedef enum DKStackDisplayAs {
    DKStackDisplayAsStack  = 0, // 7002
    DKStackDisplayAsFolder = 1, // 7001
} DKStackDisplayAs;

typedef enum DKStackSortBy {
    DKStackSortByName         = 1, // 3001
    DKStackSortByDateAdded    = 2, // 3002
    DKStackSortByDateModified = 3, // 3004
    DKStackSortByDateCreated  = 4, // 3003
    DKStackSortByKind         = 5, // 3006
} DKStackSortBy;

// Exact DockMenus.plist command IDs (verified from ev_89cc609d9b883c0e...)
typedef enum DKMenuCommand {
    DKMenuCommandOpen               = 1000,
    DKMenuCommandEmptyTrash         = 1001,
    DKMenuCommandKeepInDock         = 1002,
    DKMenuCommandQuit               = 1003,
    DKMenuCommandRemoveFromDock     = 1004,
    DKMenuCommandShowInFinder       = 1005,
    DKMenuCommandHide               = 1006,
    DKMenuCommandHideOthers         = 1007,
    DKMenuCommandTurnHidingOn       = 1009,
    DKMenuCommandTurnHidingOff      = 1010,
    DKMenuCommandTurnMagOn          = 1011,
    DKMenuCommandTurnMagOff         = 1012,
    DKMenuCommandPositionOnScreen   = 1013,
    DKMenuCommandDockSettings       = 1015,
    DKMenuCommandPositionBottom     = 1017,
    DKMenuCommandPositionLeft       = 1018,
    DKMenuCommandPositionRight      = 1019,
    DKMenuCommandForceQuitOrRelaunch = 1024,
    DKMenuCommandRestoreMinWindow   = 1025,
    DKMenuCommandMinimizeUsing      = 1029,
    DKMenuCommandGenieEffect        = 1030,
    DKMenuCommandScaleEffect        = 1031,
    DKMenuCommandEject              = 1033,
    DKMenuCommandOpenAtLogin        = 1034,
    DKMenuCommandShow               = 1036,
    DKMenuCommandShowAllWindows     = 1043,
    DKMenuCommandSeparator          = 2000,
    DKMenuCommandAppNotResponding   = 2002,
    DKMenuCommandSortHeader         = 3000,
    DKMenuCommandSortName           = 3001,
    DKMenuCommandSortDateAdded      = 3002,
    DKMenuCommandSortDateCreated    = 3003,
    DKMenuCommandSortDateModified   = 3004,
    DKMenuCommandSortKind           = 3006,
    DKMenuCommandShowAsHeader       = 6000,
    DKMenuCommandShowAsAutomatic    = 6001,
    DKMenuCommandShowAsFan          = 6002,
    DKMenuCommandShowAsGrid         = 6003,
    DKMenuCommandShowAsList         = 6004,
    DKMenuCommandDisplayAsHeader    = 7000,
    DKMenuCommandDisplayAsFolder    = 7001,
    DKMenuCommandDisplayAsStack     = 7002,
    DKMenuCommandOptions            = 10000,
    // DockClone-specific non-conflicting commands (>= 20000)
    DKMenuCommandImportFromDock     = 20001,
    DKMenuCommandToggleRecents      = 20002,
    DKMenuCommandToggleIndicators   = 20003,
    DKMenuCommandToggleLaunchAnim   = 20004,
    DKMenuCommandAddSpacer          = 20005,
    DKMenuCommandToggleMiniPlayer   = 20006,
    DKMenuCommandSuckEffect         = 20007,
    DKMenuCommandMinimizeWindow     = 20008,
    DKMenuCommandOpenAccessibility  = 20009,
    DKMenuCommandOpenScreenCapture  = 20010,
    DKMenuCommandToggleMessagesPill = 20011,
    DKMenuCommandOpenCoveSettings   = 20012,
    DKMenuCommandOpenOnboarding     = 20013,
    DKMenuCommandToggleWindowPreviews = 20014,
    DKMenuCommandToggleDropShelf    = 20015,
    DKMenuCommandToggleStackHover   = 20016,
    DKMenuCommandPinDownloadsStack  = 20017,
    DKMenuCommandOpenAppGroup       = 20018,
    DKMenuCommandGroupStyleDefault  = 20019,
    DKMenuCommandGroupStyleGlassGrid = 20020,
    DKMenuCommandGroupStyleRadialArc = 20021,
    DKMenuCommandUngroupApps        = 20022,
    DKMenuCommandRenameAppGroup     = 20023,
    DKMenuCommandEditAppGroups      = 20024,
    DKMenuCommandToggleFestiveFinder = 20025,
    DKMenuCommandLoadHiddenAppMenu  = 20026,
    DKMenuCommandRecentsApplications = 20027,
    DKMenuCommandRecentsDocuments   = 20028,
    DKMenuCommandRecentsServers     = 20029,
    DKMenuCommandRecentsVolumes     = 20030,
    DKMenuCommandRecentsItems       = 20031,
    DKMenuCommandTogglePrivacyShield = 20032,
    DKMenuCommandSelectProfile      = 20033,
    DKMenuCommandQuitDockClone      = 20099,
} DKMenuCommand;

// Exact FloatRect struct observed in DockBar (myRect) and DockFloatRectAnimatedProperty
typedef struct DKFloatRect {
    float x0; // left
    float y0; // bottom (AppKit) or top (screen coords, consistent per layout context)
    float x1; // right
    float y1; // top
} DKFloatRect;

static inline float DKFloatRectWidth(DKFloatRect r) {
    return r.x1 - r.x0;
}

static inline float DKFloatRectHeight(DKFloatRect r) {
    return r.y1 - r.y0;
}

// Indicator size tier from -[DOCKIndicatorLayer updateIndicatorForSize:] @ 0x10000ab48
typedef enum DKIndicatorTier {
    DKIndicatorTierNormal  = 2, // tileSize >= 33.0f
    DKIndicatorTierCompact = 3, // tileSize <  33.0f
} DKIndicatorTier;

// Bounce mode mirroring Tile _bouncing / _notifyBounce flags (+0x68)
typedef enum DKBounceMode {
    DKBounceModeNone          = 0,
    DKBounceModeLaunch        = 1, // 350ms half-period, 700ms period, max 120000ms
    DKBounceModeInformational = 2, // 1 cycle of 500/326/212ms damped attention bounce
    DKBounceModeCritical      = 3, // repeating 500/326/212ms attention bounce until acknowledged
} DKBounceMode;

// Exact constants from Dock.app arm64e binary
#define DK_MOVE_SPEED_MS             270.0f  // -[DockBar moveSpeed] @ 0x1001b566c
#define DK_FISH_SPEED_MS             42.0f   // -[DockBar fishSpeed] @ 0x1001b5684
#define DK_FISHEYE_RADIUS_TILES      3.0f    // -[DockBar fSize] @ 0x1001b5690
#define DK_SEPARATOR_SCALE           0.45f   // -[DOCKSeparatorTile initWithDock:] @ 0x1000989fc
#define DK_MINI_PLAYER_SCALE_H       3.58f   // Compact native macOS 27 horizontal Mini Player width in tile units
#define DK_MINI_PLAYER_SCALE_V       2.25f   // Compact vertical Mini Player card height in tile units
#define DK_CALENDAR_PILL_SCALE_H     2.35f   // Compact inline Dock Calendar capsule width beside Calendar icon (tile units)
#define DK_CALENDAR_PILL_SCALE_V     1.65f   // Compact vertical Dock Calendar capsule height (tile units)
#define DK_WEATHER_PILL_SCALE_H      2.55f   // Compact inline Dock Weather capsule width beside Weather icon (tile units)
#define DK_WEATHER_PILL_SCALE_V      1.65f   // Compact vertical Dock Weather capsule height (tile units)
#define DK_PRESS_SCALE_TARGET        1.20f   // -[Tile beginPressScale] @ 0x10002e56c
#define DK_PRESS_SCALE_DURATION_MS   250.0   // -[Tile beginPressScale] @ 0x10002e5d0
#define DK_LAUNCH_BOUNCE_HALF_MS     350.0f  // -[DockBar handleDockEventAppLaunch:...] @ 0x10008e140
#define DK_LAUNCH_BOUNCE_MAX_MS      120000.0 // -[DockBar handleDockEventAppLaunch:...] @ 0x10008e15c
#define DK_APP_LAUNCH_ANIM_MS        350.0   // -[DockBar handleDockEventAppLaunch:...] @ 0x10008e0a0 (0x100258680)
#define DK_APP_LAUNCH_START_SCALE    0.1f    // -[DockBar handleDockEventAppLaunch:...] @ 0x10008e098 (0x100258268)
#define DK_APP_DEATH_ANIM_MS         500.0   // -[DockBar handleDockEventAppDeath:...] @ 0x10008ead8 (0x100258068)
#define DK_INDICATOR_SIZE_THRESHOLD  33.0f   // -[DOCKIndicatorLayer updateIndicatorForSize:] @ 0x10000ab48
#define DK_FLOOR_EDGE_GAP            5.0f    // -[_TtC8DockCore16ModernFloorLayer ...] @ 0x1000ea28c
#define DK_FAN_ARC_RADIUS            3000.0  // -[DOCKStackFanLayer layout] @ 0x100072230
#define DK_FAN_SLOT_HEIGHT           64.0    // -[DOCKStackFanLayer expandedFrameForStage:] @ 0x100071fa0 (1/64)
#define DK_FAN_ICON_RATIO            0.875   // -[DOCKStackFanItemLayer layoutSublayers] @ 0x100042e4c
#define DK_FAN_LABEL_GAP             15.0    // -[DOCKStackFanItemLayer layoutSublayers] @ 0x100042ed4
#define DK_FAN_LABEL_CORNER_RADIUS   13.0    // -[DOCKStackFanItemLayer _setText:] @ 0x100042568
#define DK_FAN_EXPAND_DURATION       0.25    // -[DOCKStackFanAnimator expand:] @ 0x100063ec8
#define DK_FAN_COLLAPSE_DURATION     0.20    // -[DOCKStackFanAnimator collapse:] @ 0x100064eb4
#define DK_GRID_DEFAULT_ICON_SIZE    128.0   // -[DOCKStackGridLayer _sizeForStage:] @ 0x10001b580
#define DK_GRID_MIN_ICON_SIZE        80.0    // -[DOCKStackGridLayer _sizeForStage:] @ 0x10001b570
#define DK_GRID_MAX_ICON_SIZE        512.0   // -[DOCKStackGridLayer _sizeForStage:] @ 0x10001b594
#define DK_GRID_CELL_PADDING         28.0    // -[DOCKStackGridLayer _sizeForStage:] @ 0x10001b5ac
#define DK_TILE_SIZE_MIN             16.0f
#define DK_TILE_SIZE_MAX             128.0f
#define DK_LARGE_SIZE_MAX            128.0f
#define DK_APP_GROUP_PAGE_SIZE       9

#ifdef __cplusplus
}
#endif

#endif // DK_TYPES_H
