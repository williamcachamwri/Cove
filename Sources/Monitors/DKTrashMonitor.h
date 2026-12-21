#import <AppKit/AppKit.h>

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

// Loads the native macOS Trash icon (adaptive light/dark) or AppKit fallback.
+ (NSImage *)trashIconForFull:(BOOL)full darkAppearance:(BOOL)dark;

// Loads the native macOS Dock Eject media icon (ejectmedia@2x.png) shown when dragging removable volumes to Trash.
+ (NSImage *)ejectIconForDarkAppearance:(BOOL)dark;

// Renders a crisp dynamic macOS Calendar icon for any given NSDate in the user's locale.
+ (NSImage *)calendarIconForDate:(NSDate *)date size:(CGFloat)size;

// Renders a crisp dynamic macOS analog Clock icon with live hour/minute/second hands.
+ (NSImage *)clockIconForDate:(NSDate *)date size:(CGFloat)size darkAppearance:(BOOL)dark;

@end

NS_ASSUME_NONNULL_END
