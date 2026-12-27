#import <Foundation/Foundation.h>
#import "DKTypes.h"

NS_ASSUME_NONNULL_BEGIN

extern NSString * const DKPreferencesDomain;
extern NSString * const DKPreferencesDidChangeNotification;

@interface DKTileRecord : NSObject <NSCopying>
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, assign) DKTileKind kind;
@property (nonatomic, copy, nullable) NSString *path;
@property (nonatomic, copy, nullable) NSString *bundleIdentifier;
@property (nonatomic, copy, nullable) NSString *label;
@property (nonatomic, copy, nullable) NSString *urlString;
@property (nonatomic, assign) DKStackShowAs showAs;
@property (nonatomic, assign) DKStackDisplayAs displayAs;
@property (nonatomic, assign) DKStackSortBy sortBy;
@property (nonatomic, assign) NSInteger recentsListType; // 0 for a folder; imported list types 1–5.
@property (nonatomic, assign) BOOL smallSpacer;
@property (nonatomic, assign) BOOL pinned;
@property (nonatomic, copy) NSArray<DKTileRecord *> *groupItems;
@property (nonatomic, assign) DKAppGroupOpenStyle groupStyle;

- (NSDictionary<NSString *, id> *)toDictionary;
+ (nullable instancetype)fromDictionary:(NSDictionary<NSString *, id> *)dict;
@end

@interface DKPreferences : NSObject

@property (nonatomic, assign) DKOrientation orientation;
@property (nonatomic, assign) float tileSize;
@property (nonatomic, assign) float largeSize;
@property (nonatomic, assign) BOOL magnification;
@property (nonatomic, assign) BOOL autohide;
@property (nonatomic, assign) BOOL suppressStockDock;       // Extreme suppression of stock macOS Dock.app bar while Cove runs (default YES)
@property (nonatomic, assign) BOOL hideInFullscreen;        // Auto-hide Cove whenever an app/video fills the screen (default YES)
@property (nonatomic, assign) float autohideDelay;        // default 0.2s
@property (nonatomic, assign) float autohideTimeModifier; // default 1.0 (maps to autoHideSpeed ~60ms)
@property (nonatomic, assign) DKMinimizeEffect minimizeEffect;
@property (nonatomic, assign) BOOL launchAnimation;
@property (nonatomic, assign) BOOL showProcessIndicators;
@property (nonatomic, assign) BOOL showRecents;
@property (nonatomic, assign) NSInteger showRecentCount;    // com.apple.dock "show-recent-count" (default 3, range 1..10)
@property (nonatomic, assign) BOOL showMiniPlayer;        // Inline Now Playing Mini Player (auto-hides when idle)
@property (nonatomic, assign) BOOL showMessagesPill;      // Inline Messages unread contact avatars pill
@property (nonatomic, assign) NSInteger maxMessagesAvatars; // 1..3 unread avatars shown beside Messages (default 2)
@property (nonatomic, assign) BOOL showCalendarWidget;    // Enable Calendar Quick-Peek popover or Inline Dock capsule
@property (nonatomic, assign) DKCalendarDisplayStyle calendarDisplayStyle; // Popover (hover) vs Inline in Dock
@property (nonatomic, assign) BOOL calendarShowCountdown; // Show "Next · in Xm" upcoming event countdown
@property (nonatomic, assign) BOOL calendarShowLunarDate; // Show subtle lunar date (defaults YES on vi locale)
@property (nonatomic, assign) BOOL showWeatherWidget;     // Enable Weather Liquid Glass popover or Inline Dock pill
@property (nonatomic, assign) DKWeatherDisplayStyle weatherDisplayStyle; // Inline in Dock vs Hover Popover on Weather.app
@property (nonatomic, assign) DKWeatherTempUnit weatherTempUnit; // Auto (locale), Celsius, or Fahrenheit
@property (nonatomic, copy) NSString *weatherCustomCity;  // Empty = Automatic location (CoreLocation / IP fallback)
@property (nonatomic, assign) double weatherCustomLatitude;
@property (nonatomic, assign) double weatherCustomLongitude;
@property (nonatomic, assign) NSInteger miniPlayerDockIndex;   // -1 = default before separator; >= 1 = user-reordered Dock slot
@property (nonatomic, assign) NSInteger weatherPillDockIndex;  // -1 = default before separator; >= 1 = user-reordered Dock slot
@property (nonatomic, assign) NSInteger calendarPillDockIndex; // -1 = default before separator; >= 1 = user-reordered Dock slot
@property (nonatomic, assign) NSInteger messagesPillDockIndex; // -1 = attached to Messages tile; >= 1 = user-reordered Dock slot
@property (nonatomic, copy) NSArray<NSString *> *widgetPillOrder; // Tie-break order for co-located standalone pills
@property (nonatomic, assign) BOOL showWindowPreviews;    // Hover live Exposé window thumbnail strip above running apps
@property (nonatomic, assign) BOOL showDropShelf;         // Transient Liquid Glass drag-and-drop shelf near Dock
@property (nonatomic, assign) BOOL stackHoverToOpen;      // Open folder Smart Stacks on hover dwell in addition to click
@property (nonatomic, assign) BOOL showBezelHUD;          // Dock-anchored Liquid Glass Volume / Brightness / Backlight HUD
@property (nonatomic, assign) BOOL bezelHUDInputAndCapsLock;    // Transient Input Source (VI/EN) & Caps Lock badges on Dock Notch
@property (nonatomic, assign) BOOL bezelHUDBluetoothAndBattery; // Transient Bluetooth connect + battery & MagSafe/low-battery badges
@property (nonatomic, assign) BOOL bezelHUDLiveMic;             // Layer 2 Live Activity: live Mic indicator + 1-click Mute/Unmute
@property (nonatomic, assign) BOOL bezelHUDDownloadsActivity;   // Layer 2 Live Activity: Downloads & Finder copy -> Drop Shelf handoff
@property (nonatomic, assign) BOOL externalDisplayDDCEnabled;   // Tier-3 Apple Silicon IOAVService DDC/CI fallback for external monitors
@property (nonatomic, assign) DKDisplayPlacementMode displayPlacementMode; // Primary / Bottom-Edge Roaming / Active Display / Pinned UUID
@property (nonatomic, copy, nullable) NSString *pinnedDisplayUUID;         // CGDisplay UUID string when displayPlacementMode == PinnedDisplay
@property (nonatomic, assign) DKPrivacyShieldMode privacyShieldMode;       // Redact Messages & Calendar widgets when screen sharing
@property (nonatomic, copy) NSString *activeProfileName;                   // Named Dock Profile ("Default", "Work", "Focus", "Presentation", ...)
@property (nonatomic, assign) DKAppGroupOpenStyle appGroupStyle; // Default open style for App Groups (Glass Grid vs Radial Arc)
@property (nonatomic, assign) BOOL festiveFinderIcon;     // Christmas Santa hat & knit scarf overlay on Finder Dock icon
@property (nonatomic, assign) BOOL useZAppsLauncher;      // Replace stock Apps.app with integrated Zig ZApps launcher (default YES)
@property (nonatomic, assign) BOOL zappsTrackpadPinchEnabled; // 4-5 finger trackpad pinch-in open / spread-out close (default YES)
@property (nonatomic, assign) BOOL hasCompletedOnboarding; // Guided first-launch tour completed
@property (nonatomic, assign) BOOL minimizeToApplication;
@property (nonatomic, assign) BOOL showHidden;            // com.apple.dock "showhidden" (default NO: hidden apps stay full opacity)
@property (nonatomic, assign) DKDockFinish dockFinish;
@property (nonatomic, assign) BOOL glassRipple;           // Optional Dock rim, indicator and badge motion
@property (nonatomic, assign) BOOL enablePressScale;      // 1.2x Apple press-scale toggle (default NO = brightness dim like macOS 27)
@property (nonatomic, copy) NSArray<DKTileRecord *> *persistentApps;
@property (nonatomic, copy) NSArray<DKTileRecord *> *persistentOthers;

- (instancetype)initWithDomain:(nullable NSString *)domain;
- (void)load;
- (void)save;
- (void)populateFallbackDefaults;

// Imports current pinned layout & settings from com.apple.dock (read-only; never writes com.apple.dock)
- (BOOL)importFromSystemDockReplacingLayout:(BOOL)replaceLayout;
- (BOOL)importDockDictionary:(NSDictionary<NSString *, id> *)sys replacingLayout:(BOOL)replaceLayout;
+ (NSString *)labelForRecentsListType:(NSInteger)type;

// Helper to compute effective autoHideSpeed in ms from autohideTimeModifier
- (float)effectiveAutoHideSpeedMs;

// Launch at Login via per-user launchd LaunchAgent (~/Library/LaunchAgents/com.william.cove.plist)
+ (NSString *)launchAgentPlistPath;
+ (BOOL)isLaunchAtLoginEnabled;
+ (BOOL)setLaunchAtLoginEnabled:(BOOL)enabled error:(NSError * _Nullable * _Nullable)outError;

// Named Dock Profiles (stored in ~/Library/Application Support/Cove/profiles.json)
+ (NSString *)defaultProfilesFilePath;
+ (nullable NSString *)sanitizedProfileName:(nullable NSString *)rawName;
- (NSArray<NSString *> *)availableProfileNames;
- (NSArray<NSString *> *)availableProfileNamesAtPath:(NSString *)filePath;
- (BOOL)saveCurrentStateAsProfileNamed:(NSString *)name;
- (BOOL)saveCurrentStateAsProfileNamed:(NSString *)name atPath:(NSString *)filePath;
- (BOOL)switchToProfileNamed:(NSString *)name;
- (BOOL)switchToProfileNamed:(NSString *)name atPath:(NSString *)filePath;
- (BOOL)deleteProfileNamed:(NSString *)name;
- (BOOL)deleteProfileNamed:(NSString *)name atPath:(NSString *)filePath;

@end

typedef NS_ENUM(NSInteger, DKCoveURLCommandKind) {
    DKCoveURLCommandProfileSet    = 1,
    DKCoveURLCommandDropShelfAdd  = 2,
    DKCoveURLCommandPrivacyShield = 3,
    DKCoveURLCommandNotchActivity = 4,
};

@interface DKCoveURLCommand : NSObject
@property (nonatomic, assign, readonly) DKCoveURLCommandKind kind;
@property (nonatomic, copy, readonly, nullable) NSString *profileName;
@property (nonatomic, copy, readonly, nullable) NSString *filePath;
@property (nonatomic, copy, readonly, nullable) NSString *privacyShieldState;
@property (nonatomic, copy, readonly, nullable) NSString *activityID;
@property (nonatomic, copy, readonly, nullable) NSString *activityTitle;
@property (nonatomic, assign, readonly) float activityProgress;
@property (nonatomic, assign, readonly) BOOL hasActivityProgress;
@property (nonatomic, assign, readonly) BOOL clearActivity;

+ (nullable instancetype)parseURL:(nullable NSURL *)url;
@end

NS_ASSUME_NONNULL_END
