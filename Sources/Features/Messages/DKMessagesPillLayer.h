#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import "DKTypes.h"
#import "DKMessagesMonitor.h"

NS_ASSUME_NONNULL_BEGIN

// Translucent Liquid Glass sub-capsule wrapping the Messages icon + 1..3 circular unread contact avatars
// with Apple red unread dots on top-right (matching reference design).
@interface DKMessagesPillLayer : CALayer

@property (nonatomic, copy) NSArray<DKUnreadMessageThread *> *threads;
@property (nonatomic, assign) BOOL standaloneMode;           // YES when pill renders integrated Messages.app icon at a custom Dock slot
@property (nonatomic, assign) CGFloat revealProgress;        // 0..1 smooth spring expansion
@property (nonatomic, assign) NSInteger hoveredAvatarIndex;  // -1 when none
@property (nonatomic, assign) NSInteger pressedAvatarIndex;  // -1 when none
@property (nonatomic, assign) BOOL usesExternalLiquidGlass;  // YES when backed by real NSGlassEffectView
@property (nonatomic, assign) BOOL privacyShieldActive;      // Redacts sender names, portraits & hover previews
@property (nonatomic, assign, readonly) CGRect capsuleFrameInSuperlayer;
@property (nonatomic, assign, readonly) CGFloat capsuleCornerRadius;

- (NSString *)displayedNameForThreadAtIndex:(NSUInteger)index;
- (nullable NSString *)displayedPreviewTextForThreadAtIndex:(NSUInteger)index;

- (void)layoutForPillRect:(CGRect)pillRect
        messagesTileFrame:(CGRect)messagesTileRect
                tileInset:(CGFloat)inset
              orientation:(DKOrientation)orientation
           darkAppearance:(BOOL)dark
                    scale:(CGFloat)scale;

- (NSInteger)avatarIndexAtLocalPoint:(CGPoint)localPoint;
- (BOOL)containsIconHitLocalPoint:(CGPoint)localPoint;
- (CGRect)avatarFrameInSuperlayerForIndex:(NSInteger)index;

@end

NS_ASSUME_NONNULL_END
