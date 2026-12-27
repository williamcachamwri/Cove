#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Bounded concurrent Retina icon cache (thread-safe CoreGraphics rasterizer,
/// deterministic LRU immune to 8GB macOS NSCache evictions, and instant Frame-0 prewarming).
@interface ZAIconCache : NSObject

+ (instancetype)sharedCache;

/// Returns cached Retina icon synchronously if ready, or nil while queuing a concurrent fetch.
- (nullable NSImage *)iconForAppPath:(NSString *)path
                          completion:(nullable void (^)(NSImage * _Nullable image))completion;

/// Pre-warms a batch of top-visible app paths asynchronously so Frame 0 never shows blank placeholders.
- (void)prewarmAppPaths:(NSArray<NSString *> *)paths;

/// Synchronously returns the cached App Store icon (for zero-match App Store fallback).
- (NSImage *)appStoreIcon;

/// Evicts scrolled-off icons during idle trim while preserving pinned first-page icons (~2.6 MB)
/// so re-opening ZApps after idle renders 100% of visible icons on Frame 0!
- (void)trimToPinnedPaths:(NSSet<NSString *> *)pinnedPaths;

/// Drops every cached rasterized icon (used when system Dark/Light/Clear/Tinted icon style changes).
- (void)invalidateAll;

@end

NS_ASSUME_NONNULL_END
