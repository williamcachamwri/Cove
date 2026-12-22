#import <AppKit/AppKit.h>
#import "DKTypes.h"

NS_ASSUME_NONNULL_BEGIN

// Transient Yoink/Dropover-style Liquid Glass Drop Shelf anchored cleanly beside the Dock.
// Auto-reveals when dragging files/images near the Dock, holds items across Spaces and windows,
// supports direct single or batch drag-out, and vanishes automatically once emptied.
@interface DKDropShelfController : NSObject

@property (nonatomic, assign) BOOL enabled;
@property (nonatomic, readonly, getter=isVisible) BOOL visible;
@property (nonatomic, readonly) NSUInteger itemCount;
@property (nonatomic, readonly, copy) NSArray<NSURL *> *heldURLs;
@property (nonatomic, readonly) NSRect panelFrame;

// Provides live Dock floor frame, orientation, and target screen so the Shelf always sits cleanly above/beside Cove.
@property (nonatomic, copy, nullable) NSRect (^dockFloorScreenRectProvider)(void);
@property (nonatomic, copy, nullable) DKOrientation (^dockOrientationProvider)(void);
@property (nonatomic, copy, nullable) NSScreen * _Nullable (^dockScreenProvider)(void);
@property (nonatomic, copy, nullable) void (^onVisibilityChanged)(BOOL visible);

- (void)startMonitoring;
- (void)stopMonitoring;

// Called by DKDockHostView when an external file drag enters/updates over the Dock bar.
- (void)notifyExternalFileDragNearDock;

// Programmatic item management (also used by unit tests and live verification).
- (void)addFileURLs:(NSArray<NSURL *> *)urls;
- (void)removeFileURL:(NSURL *)url;
- (void)clearAllItems;
- (void)presentEmptyDropZone;
- (void)dismissAnimated:(BOOL)animated;

// Drop Shelf 2.0 instant offline file actions (also callable directly for unit tests)
+ (BOOL)isImageURL:(NSURL *)url;
+ (BOOL)isPDFOrImageURL:(NSURL *)url;
- (void)airDropURLs:(NSArray<NSURL *> *)urls;
- (void)archiveURLsToZIP:(NSArray<NSURL *> *)urls completion:(nullable void (^)(NSURL * _Nullable zipURL))completion;
- (void)removeBackgroundForImageURL:(NSURL *)imageURL completion:(nullable void (^)(NSURL * _Nullable pngURL))completion;
- (void)mergeURLsIntoPDF:(NSArray<NSURL *> *)urls completion:(nullable void (^)(NSURL * _Nullable pdfURL))completion;
- (void)copyFilePathsToPasteboard:(NSArray<NSURL *> *)urls;
- (BOOL)copyImageURLToPasteboard:(NSURL *)imageURL;

@end

NS_ASSUME_NONNULL_END
