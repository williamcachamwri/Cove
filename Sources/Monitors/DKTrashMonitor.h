#import <AppKit/AppKit.h>
#import "DKIconAppearanceMonitor.h"

NS_ASSUME_NONNULL_BEGIN

// Mirrors DOCKTrashTile + SystemDownloadFileMonitor + live Calendar icon rendering.
// Monitors ~/.Trash via O_EVTONLY vnode dispatch source (when permitted) plus
// com.apple.dock's aggregate trash-full boolean with a low-cost fallback timer.
@interface DKTrashMonitor : NSObject

@property (nonatomic, readonly, getter=isTrashFull) BOOL trashFull;
@property (nonatomic, copy, nullable) void (^onChange)(BOOL isFull);

- (instancetype)initWithTrashPath:(nullable NSString *)trashPath readSystemDockFlag:(BOOL)readDockFlag;
- (void)start;
- (void)stop;
- (void)recoverAfterSystemWake;
- (BOOL)refreshNow;

// Real-time Trash directory emptiness probes (works across macOS 14-27 even without Full Disk Access
// via Darwin kernel VFS getattrlist(ATTR_DIR_ENTRYCOUNT) / APFS stat minus .DS_Store & .localized).
+ (BOOL)probeDirectoryHasTrashItemsAtPath:(NSString *)dirPath readable:(BOOL * _Nullable)outReadable;
+ (BOOL)probeDirectoryHasTrashItemsViaKernelMetadataAtPath:(NSString *)dirPath readable:(BOOL * _Nullable)outReadable;

// Reconciles real local Trash inspection with com.apple.dock's aggregate trash-full flag so
// local delete/empty never lags behind or sticks on stale CFPreferences while still surfacing
// fresh external/FileProvider Trash transitions.
+ (BOOL)reconcileTrashFullWithLocalFull:(BOOL)localFull
                       allLocalReadable:(BOOL)allLocalReadable
                       hadLocalFullPrev:(BOOL)hadLocalFullPrev
                           dockPrefFull:(BOOL)dockPrefFull
                          dockPrefValid:(BOOL)dockPrefValid
                       prevDockPrefFull:(BOOL)prevDockPrefFull
                      prevDockPrefValid:(BOOL)prevDockPrefValid
                       prevExternalFull:(BOOL)prevExternalFull
                        outExternalFull:(BOOL * _Nullable)outExternalFull;

// Resolves the native Dock.app Trash asset path inside resourcesDir
// (macOS 14/15 trash*2 vs macOS 26/27 s-trash*2, plus s-trashfull-clear* in Clear modes).
+ (nullable NSString *)resolvedTrashIconPathInDirectory:(NSString *)resourcesDir
                                                   full:(BOOL)full
                                         darkAppearance:(BOOL)dark;
+ (nullable NSString *)resolvedTrashIconPathInDirectory:(NSString *)resourcesDir
                                                   full:(BOOL)full
                                                  style:(DKIconAppearanceStyle)style
                                         darkAppearance:(BOOL)dark;

// Loads the native macOS Trash icon (adaptive 10-asset Solarium pipeline: Clear full paper,
// Rec.709 tinted paper inside untinted basket foreground, untinted empty basket, or 14/15 classic).
+ (NSImage *)trashIconForFull:(BOOL)full darkAppearance:(BOOL)dark;
+ (NSImage *)trashIconForFull:(BOOL)full
                        style:(DKIconAppearanceStyle)style
                    tintColor:(nullable NSColor *)tintColor
               darkAppearance:(BOOL)dark;
+ (nullable NSImage *)trashIconInDirectory:(NSString *)resourcesDir
                                      full:(BOOL)full
                                     style:(DKIconAppearanceStyle)style
                                 tintColor:(nullable NSColor *)tintColor
                            darkAppearance:(BOOL)dark;
+ (nullable NSImage *)tintedTrashPaperFromBackground:(NSImage *)background
                                          foreground:(NSImage *)foreground
                                           tintColor:(NSColor *)tintColor
                                      darkAppearance:(BOOL)dark;

// Loads the native macOS Dock Eject media icon (ejectmedia@2x.png) shown when dragging removable volumes to Trash.
+ (NSImage *)ejectIconForDarkAppearance:(BOOL)dark;

// Renders a crisp dynamic macOS Calendar icon for any given NSDate in the user's locale.
// Uses classic Sonoma/Sequoia red-header styling on macOS 14/15 and Solarium adaptive styling on macOS 26/27.
+ (NSImage *)calendarIconForDate:(NSDate *)date size:(CGFloat)size;
+ (NSImage *)calendarIconForDate:(NSDate *)date size:(CGFloat)size modernStyle:(BOOL)modernStyle;

// Renders a crisp dynamic macOS analog Clock icon with live hour/minute/second hands.
+ (NSImage *)clockIconForDate:(NSDate *)date size:(CGFloat)size darkAppearance:(BOOL)dark;
+ (NSImage *)clockIconForDate:(NSDate *)date size:(CGFloat)size darkAppearance:(BOOL)dark modernStyle:(BOOL)modernStyle;

@end

NS_ASSUME_NONNULL_END
