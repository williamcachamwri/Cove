#import <AppKit/AppKit.h>
#import "DKTypes.h"

NS_ASSUME_NONNULL_BEGIN

// Early manual screen-clamped menu origin helper before adopting macOS 27's
// native speech-bubble beak popover selector.
NSPoint DKComputeClampedMenuOrigin(NSRect anchorRect,
                                   NSSize menuSize,
                                   NSRect dockWindowFrame,
                                   NSRect screenVisibleFrame,
                                   DKOrientation orientation);

NS_ASSUME_NONNULL_END
