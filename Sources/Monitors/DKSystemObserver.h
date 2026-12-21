#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

@class DKSystemObserver;

@protocol DKSystemObserverDelegate <NSObject>
@optional
- (void)systemObserver:(DKSystemObserver *)observer
    didUpdateBadgesByBundleID:(NSDictionary<NSString *, NSString *> *)badgesByBundleID
                      byTitle:(NSDictionary<NSString *, NSString *> *)badgesByTitle;

- (void)systemObserver:(DKSystemObserver *)observer
    didUpdateAttentionBundleIDs:(NSSet<NSString *> *)attentionBundleIDs
                 attentionPIDs:(NSSet<NSNumber *> *)attentionPIDs;

- (void)systemObserver:(DKSystemObserver *)observer
    didUpdateUnresponsivePIDs:(NSSet<NSNumber *> *)unresponsivePIDs
            bundleIdentifiers:(NSSet<NSString *> *)unresponsiveBundleIDs;

- (void)systemObserver:(DKSystemObserver *)observer
    didUpdateProgressByBundleID:(NSDictionary<NSString *, NSNumber *> *)progressByBundleID
                        byTitle:(NSDictionary<NSString *, NSNumber *> *)progressByTitle;
@end

// Pure Objective-C live system observer mirroring Dock.app's badge (ECStatusLabelDescription)
// and user-attention / modal-alert bounce behavior using sanctioned macOS APIs:
//   1. AXUIElement on com.apple.dock (AXStatusLabel badges & bounce mirroring)
//   2. CGWindowListCopyWindowInfo (modal panels layer 8..20 on background apps)
//   3. AXUIElement per background app (AXModal / AXDialog / AXSystemDialog / AXSheet)
@interface DKSystemObserver : NSObject

@property (nonatomic, weak, nullable) id<DKSystemObserverDelegate> delegate;
@property (nonatomic, readonly, getter=isRunning) BOOL running;
@property (nonatomic, assign, getter=isPaused) BOOL paused;

- (void)start;
- (void)stop;
- (void)acknowledgeAttentionForPID:(pid_t)pid bundleIdentifier:(nullable NSString *)bundleID;

// Exact Dock.app 1:1 check via SkyLight CGSEventIsAppUnresponsive(CGSDefaultConnection, &psn)
+ (BOOL)isProcessUnresponsiveForPID:(pid_t)pid;

@end

NS_ASSUME_NONNULL_END
