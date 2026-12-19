#import "DKLegacyMenuAnchor.h"
#import <math.h>

NSPoint DKComputeClampedMenuOrigin(NSRect anchorRect,
                                   NSSize menuSize,
                                   NSRect dockWindowFrame,
                                   NSRect screenVisibleFrame,
                                   DKOrientation orientation) {
    if (orientation == DKOrientationBottom) {
        CGFloat sx = round(dockWindowFrame.origin.x + NSMidX(anchorRect) - menuSize.width * 0.5);
        if (sx < screenVisibleFrame.origin.x + 8.0) sx = screenVisibleFrame.origin.x + 8.0;
        if (sx + menuSize.width > NSMaxX(screenVisibleFrame) - 8.0) {
            sx = NSMaxX(screenVisibleFrame) - 8.0 - menuSize.width;
        }
        return NSMakePoint(sx - dockWindowFrame.origin.x, round(NSMaxY(anchorRect) + 8.0));
    }
    CGFloat sy = round(dockWindowFrame.origin.y + NSMidY(anchorRect) - menuSize.height * 0.5);
    if (sy < screenVisibleFrame.origin.y + 8.0) sy = screenVisibleFrame.origin.y + 8.0;
    if (sy + menuSize.height > NSMaxY(screenVisibleFrame) - 8.0) {
        sy = NSMaxY(screenVisibleFrame) - 8.0 - menuSize.height;
    }
    CGFloat x = (orientation == DKOrientationLeft)
        ? round(NSMaxX(anchorRect) + 10.0)
        : round(NSMinX(anchorRect) - 10.0 - menuSize.width);
    return NSMakePoint(x, sy - dockWindowFrame.origin.y);
}
