#import "ZALauncherPanel.h"
#import "ZAGlassView.h"
#import "ZAIconCache.h"
#import <QuartzCore/QuartzCore.h>
#import <malloc/malloc.h>
#import <math.h>
#import <time.h>

#pragma mark - Layout Constants (1:1 macOS 27 Spotlight Apps)

static const CGFloat kWinW            = ZA_WINDOW_WIDTH_PT;        // 844
static const CGFloat kWinH            = ZA_WINDOW_HEIGHT_PT;       // 580
static const CGFloat kAnimPadX        = 48.0;                      // Slimmer GPU margin (saves ~3 MB IOSurface while keeping 1.11x unclipped!)
static const CGFloat kAnimPadY        = 36.0;
static const CGFloat kWinRadius       = ZA_WINDOW_CORNER_RADIUS_PT;// 28
static const CGFloat kHeaderH         = ZA_HEADER_HEIGHT_PT;       // 59
static const CGFloat kSepH            = ZA_SEPARATOR_HEIGHT_PT;    // 1
static const CGFloat kFilterBarH      = ZA_FILTER_BAR_HEIGHT_PT;   // 47
static const CGFloat kPillH           = ZA_FILTER_PILL_HEIGHT_PT;  // 26
static const CGFloat kPillGap         = 7.0;                       // Exact macOS 27 Image 1 pill gap
static const CGFloat kPillRadius      = 8.5;                       // Exact macOS 27 rounded-rect token radius (Image 1!)
static const CGFloat kInsetH          = ZA_CONTENT_INSET_H_PT;     // 20
static const NSInteger kGridCols      = ZA_GRID_COLUMNS;           // 7
static const CGFloat kGridIconSize    = ZA_GRID_ICON_SIZE_PT;      // 77
static const CGFloat kGridCellH       = 98.0;                      // 77 icon + 5pt gap + 16pt label
static const CGFloat kGridRowStride   = 105.0;
static const CGFloat kListRowH        = 44.0;
static const CGFloat kListRowStride   = 46.0;
static const CGFloat kFallbackRowH    = 54.0;
static const CGFloat kSelectInset     = 2.25;                      // Visible macOS squircle is inset 7pt inside 77x77 -> +2.25pt gives flush 4.75pt frosted collar (72.5x72.5)!
static const CGFloat kSelectRadius    = 18.5;

#pragma mark - Flipped Container & Transparent Animation Halo View

@interface ZAFlippedView : NSView
@end
@implementation ZAFlippedView
- (BOOL)isFlipped { return YES; }
@end

/// Transparent padded canvas hosting the 844x580 Liquid Glass panel so GPU spring
/// overshoot and 1:1 trackpad pinch zoom (up to 1.12x) never clip at window edges.
@interface ZAAnimationCanvasView : NSView
@property (nonatomic, weak, nullable) NSView *glassChild;
@property (nonatomic, copy, nullable) void (^onOutsideClick)(void);
@end

@implementation ZAAnimationCanvasView
- (void)mouseDown:(NSEvent *)event {
    NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
    if (self.glassChild && !NSPointInRect(pt, self.glassChild.frame)) {
        if (self.onOutsideClick) self.onOutsideClick();
        return;
    }
    [super mouseDown:event];
}
- (void)rightMouseDown:(NSEvent *)event {
    NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
    if (self.glassChild && !NSPointInRect(pt, self.glassChild.frame)) {
        if (self.onOutsideClick) self.onOutsideClick();
        return;
    }
    [super rightMouseDown:event];
}
@end

#pragma mark - Key-Capable Borderless Panel

@interface ZALauncherWindow : NSPanel
@property (nonatomic, copy, nullable) BOOL (^onKeyDown)(NSEvent *event);
@end

@implementation ZALauncherWindow
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)canBecomeMainWindow { return YES; }
- (void)keyDown:(NSEvent *)event {
    if (self.onKeyDown && self.onKeyDown(event)) return;
    [super keyDown:event];
}
@end

#pragma mark - Inline Completion Pill View (Exact Screenshot 2 & 3)

@interface ZACompletionPillView : NSView
@property (nonatomic, copy) NSString *text;
@property (nonatomic, strong) NSFont *font;
@property (nonatomic, assign) BOOL darkMode;
@property (nonatomic, assign) BOOL tightLeadingJoin;
@end

@implementation ZACompletionPillView

- (BOOL)isFlipped { return YES; }
- (NSView *)hitTest:(NSPoint)point { (void)point; return nil; }

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    if (self.text.length == 0) return;

    NSRect b = self.bounds;
    NSBezierPath *bg = [NSBezierPath bezierPathWithRoundedRect:b xRadius:8.0 yRadius:8.0];
    NSColor *fill = self.darkMode
        ? [NSColor colorWithWhite:1.0 alpha:0.20]
        : [NSColor colorWithWhite:0.0 alpha:0.10];
    [fill setFill];
    [bg fill];

    NSColor *textColor = self.darkMode
        ? [NSColor colorWithWhite:1.0 alpha:0.78]
        : [NSColor colorWithWhite:0.0 alpha:0.62];
    NSDictionary *attrs = @{
        NSFontAttributeName: self.font ?: [NSFont systemFontOfSize:23.0 weight:NSFontWeightRegular],
        NSForegroundColorAttributeName: textColor,
    };
    NSSize sz = [self.text sizeWithAttributes:attrs];
    CGFloat x = self.tightLeadingJoin ? 1.5 : 7.0;
    CGFloat y = floor((b.size.height - sz.height) * 0.5) - 1.5;
    [self.text drawAtPoint:NSMakePoint(x, y) withAttributes:attrs];
}

@end

#pragma mark - Ellipsis Options Button (...)

@interface ZAEllipsisButton : NSView
@property (nonatomic, assign) BOOL darkMode;
@property (nonatomic, assign) BOOL hovered;
@property (nonatomic, copy, nullable) void (^onPress)(NSView *sender);
@end

@implementation ZAEllipsisButton {
    NSTrackingArea *_ta;
}

- (BOOL)isFlipped { return YES; }

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_ta) [self removeTrackingArea:_ta];
    _ta = [[NSTrackingArea alloc] initWithRect:self.bounds
                                       options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways
                                         owner:self
                                      userInfo:nil];
    [self addTrackingArea:_ta];
}

- (void)mouseEntered:(NSEvent *)event { (void)event; self.hovered = YES; [self setNeedsDisplay:YES]; }
- (void)mouseExited:(NSEvent *)event { (void)event; self.hovered = NO; [self setNeedsDisplay:YES]; }
- (void)mouseDown:(NSEvent *)event {
    (void)event;
    if (self.onPress) self.onPress(self);
}

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    NSRect b = self.bounds;
    if (self.hovered) {
        NSBezierPath *pill = [NSBezierPath bezierPathWithOvalInRect:NSInsetRect(b, 1.0, 1.0)];
        NSColor *hoverFill = self.darkMode
            ? [NSColor colorWithWhite:1.0 alpha:0.14]
            : [NSColor colorWithWhite:0.0 alpha:0.08];
        [hoverFill setFill];
        [pill fill];
    }

    NSColor *dotColor = self.darkMode
        ? [NSColor colorWithWhite:1.0 alpha:(self.hovered ? 0.95 : 0.72)]
        : [NSColor colorWithWhite:0.0 alpha:(self.hovered ? 0.85 : 0.55)];
    [dotColor setFill];

    CGFloat r = 1.65;
    CGFloat cy = b.size.height * 0.5;
    CGFloat cx = b.size.width * 0.5;
    CGFloat dx = 6.2;
    for (int i = -1; i <= 1; i++) {
        NSRect dr = NSMakeRect(cx + i * dx - r, cy - r, r * 2.0, r * 2.0);
        [[NSBezierPath bezierPathWithOvalInRect:dr] fill];
    }
}

@end

#pragma mark - Category Filter Strip (Horizontal Scrollable Pills with Edge Fade)

@interface ZACategoryStripView : NSView
@property (nonatomic, assign) BOOL darkMode;
@property (nonatomic, assign) uint32_t selectedCategoryID;
@property (nonatomic, assign) NSInteger hoveredSlot;
@property (nonatomic, strong) NSArray<NSDictionary *> *pills; // @{@"id": NSNumber, @"title": NSString, @"rect": NSValue}
@property (nonatomic, copy, nullable) void (^onSelectCategory)(uint32_t categoryID);
@end

@implementation ZACategoryStripView {
    NSTrackingArea *_ta;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (!self) return nil;
    _hoveredSlot = -1;
    return self;
}

- (BOOL)isFlipped { return YES; }

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_ta) [self removeTrackingArea:_ta];
    _ta = [[NSTrackingArea alloc] initWithRect:self.bounds
                                       options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways
                                         owner:self
                                      userInfo:nil];
    [self addTrackingArea:_ta];
}

- (void)rebuildWithCore:(ZACore *)core {
    uint32_t count = za_core_category_count(core);
    NSMutableArray<NSDictionary *> *arr = [NSMutableArray arrayWithCapacity:count];
    NSFont *font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightRegular];
    NSDictionary *attrs = @{NSFontAttributeName: font};

    CGFloat x = 0.0;
    for (uint32_t i = 0; i < count; i++) {
        ZACategoryPillView pv;
        if (!za_core_get_category(core, i, &pv)) continue;
        NSString *title = [NSString stringWithUTF8String:pv.title ?: ""];
        NSSize ts = [title sizeWithAttributes:attrs];
        CGFloat w = ceil(ts.width) + 20.0;
        NSRect r = NSMakeRect(x, 0.0, w, kPillH);
        [arr addObject:@{
            @"id": @(pv.category_id),
            @"title": title,
            @"rect": [NSValue valueWithRect:r],
        }];
        x += w + kPillGap;
    }
    self.pills = arr;
    CGFloat totalW = MAX(x, kWinW - kInsetH);
    self.frame = NSMakeRect(0, 0, totalW, kPillH);
    [self setNeedsDisplay:YES];
}

- (NSInteger)slotAtPoint:(NSPoint)pt {
    for (NSUInteger i = 0; i < self.pills.count; i++) {
        NSRect r = [self.pills[i][@"rect"] rectValue];
        if (NSPointInRect(pt, r)) return (NSInteger)i;
    }
    return -1;
}

- (void)mouseMoved:(NSEvent *)event {
    NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
    NSInteger slot = [self slotAtPoint:pt];
    if (slot != self.hoveredSlot) {
        self.hoveredSlot = slot;
        [self setNeedsDisplay:YES];
    }
}

- (void)mouseExited:(NSEvent *)event {
    (void)event;
    if (self.hoveredSlot != -1) {
        self.hoveredSlot = -1;
        [self setNeedsDisplay:YES];
    }
}

- (void)mouseDown:(NSEvent *)event {
    NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
    NSInteger slot = [self slotAtPoint:pt];
    if (slot >= 0 && (NSUInteger)slot < self.pills.count) {
        uint32_t cid = [self.pills[(NSUInteger)slot][@"id"] unsignedIntValue];
        if (self.onSelectCategory) {
            self.onSelectCategory(cid == self.selectedCategoryID ? ZACategoryAll : cid);
        }
    }
}

- (void)drawRect:(NSRect)dirtyRect {
    NSFont *regFont = [NSFont systemFontOfSize:13.0 weight:NSFontWeightRegular];
    NSFont *selFont = [NSFont systemFontOfSize:13.0 weight:NSFontWeightMedium];
    for (NSUInteger i = 0; i < self.pills.count; i++) {
        NSDictionary *item = self.pills[i];
        NSRect r = [item[@"rect"] rectValue];
        if (!NSIntersectsRect(r, dirtyRect)) continue;

        uint32_t cid = [item[@"id"] unsignedIntValue];
        BOOL selected = (cid == self.selectedCategoryID && cid != ZACategoryAll);
        BOOL hovered = ((NSInteger)i == self.hoveredSlot);

        // Exact macOS 27 rounded-rect token shape (r = 8.5pt, NOT circular 13pt stadium!)
        NSBezierPath *pill = [NSBezierPath bezierPathWithRoundedRect:r xRadius:kPillRadius yRadius:kPillRadius];
        NSColor *bgColor;
        if (self.darkMode) {
            if (selected) bgColor = [NSColor colorWithWhite:1.0 alpha:0.26];
            else if (hovered) bgColor = [NSColor colorWithWhite:1.0 alpha:0.15];
            else bgColor = [NSColor colorWithWhite:1.0 alpha:0.095];
        } else {
            if (selected) bgColor = [NSColor colorWithWhite:0.0 alpha:0.18];
            else if (hovered) bgColor = [NSColor colorWithWhite:0.0 alpha:0.10];
            else bgColor = [NSColor colorWithWhite:0.0 alpha:0.065];
        }
        [bgColor setFill];
        [pill fill];

        NSColor *rim = self.darkMode
            ? [NSColor colorWithWhite:1.0 alpha:(selected ? 0.30 : 0.065)]
            : [NSColor colorWithWhite:0.0 alpha:(selected ? 0.16 : 0.05)];
        [rim setStroke];
        pill.lineWidth = selected ? 0.75 : 0.5;
        [pill stroke];

        NSString *title = item[@"title"];
        NSColor *fgColor = self.darkMode
            ? [NSColor colorWithWhite:1.0 alpha:(selected ? 1.0 : (hovered ? 0.94 : 0.80))]
            : [NSColor colorWithWhite:0.0 alpha:(selected ? 0.95 : (hovered ? 0.88 : 0.76))];
        NSDictionary *attrs = @{
            NSFontAttributeName: selected ? selFont : regFont,
            NSForegroundColorAttributeName: fgColor,
        };
        NSSize ts = [title sizeWithAttributes:attrs];
        CGFloat tx = r.origin.x + floor((r.size.width - ts.width) * 0.5);
        CGFloat ty = r.origin.y + floor((r.size.height - ts.height) * 0.5) - 0.5;
        [title drawAtPoint:NSMakePoint(tx, ty) withAttributes:attrs];
    }
}

@end

/// Translates vertical wheel events on the horizontal category pill bar into smooth horizontal scroll.
@interface ZAHorizontalScrollView : NSScrollView
@end
@implementation ZAHorizontalScrollView
- (void)scrollWheel:(NSEvent *)event {
    CGFloat dx = event.scrollingDeltaX;
    CGFloat dy = event.scrollingDeltaY;
    if (fabs(dx) < 0.1 && fabs(dy) > 0.1) {
        NSClipView *cv = self.contentView;
        NSPoint cur = cv.bounds.origin;
        CGFloat maxX = MAX(0.0, self.documentView.frame.size.width - cv.bounds.size.width);
        CGFloat nextX = cur.x - dy;
        if (nextX < 0.0) nextX = 0.0;
        if (nextX > maxX) nextX = maxX;
        [cv scrollToPoint:NSMakePoint(nextX, 0.0)];
        [self reflectScrolledClipView:cv];
        return;
    }
    [super scrollWheel:event];
}
@end

#pragma mark - Results Grid / List / App Store Fallback Canvas View (Ultra-Lightweight Single View)

@interface ZAResultsCanvasView : NSView
@property (nonatomic, assign) ZACore *core;
@property (nonatomic, assign) BOOL darkMode;
@property (nonatomic, assign) BOOL preferVietnamese;
@property (nonatomic, assign) ZALauncherViewMode viewMode;
@property (nonatomic, assign) BOOL isSearchMode;
@property (nonatomic, assign) BOOL appStoreFallback;
@property (nonatomic, copy) NSString *appStoreFallbackTitle;
@property (nonatomic, strong) NSArray<NSNumber *> *suggestedIndices; // Section 0
@property (nonatomic, strong) NSArray<NSNumber *> *itemIndices;      // Section 1 / Search hits
@property (nonatomic, assign) NSInteger selectedSlot;                // Combined linear index across sec0 + sec1 (-1 if none)
@property (nonatomic, assign) NSInteger hoveredSlot;
@property (nonatomic, assign) NSInteger pressedSlot;
@property (nonatomic, assign) NSPoint animatedSelOrigin;
@property (nonatomic, assign) BOOL hasAnimatedSelOrigin;
@property (nonatomic, assign) CGFloat animatedSelAlpha;
@property (nonatomic, assign) CGFloat scrollOffsetY;
@property (nonatomic, assign) CGFloat contentHeight;
@property (nonatomic, copy, nullable) void (^onActivateSlot)(NSInteger slot);
@property (nonatomic, copy, nullable) void (^onActivateAppStore)(void);
@property (nonatomic, copy, nullable) void (^onHoverChanged)(NSInteger slot);
@property (nonatomic, copy, nullable) void (^onContextMenu)(NSInteger slot, NSEvent *event);

- (NSInteger)totalSlotCount;
- (BOOL)appIndexForSlot:(NSInteger)slot outAppIndex:(uint32_t *)outAppIndex;
- (NSRect)cellRectForSlot:(NSInteger)slot;
- (NSRect)selectionPlateRectForSlot:(NSInteger)slot;
- (CGFloat)requiredContentHeightForMinHeight:(CGFloat)minH;
- (void)resetScrollToTop;
- (void)scrollRectIntoViewport:(NSRect)rect;
@end

@implementation ZAResultsCanvasView {
    NSTrackingArea *_ta;
    NSMutableParagraphStyle *_centerTruncate;
    NSMutableParagraphStyle *_leftTruncate;
    CGFloat _scrollbarAlpha;
    NSTimer *_scrollbarHideTimer;
}

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (!self) return nil;
    _selectedSlot = -1;
    _hoveredSlot = -1;
    _pressedSlot = -1;
    _suggestedIndices = @[];
    _itemIndices = @[];

    _centerTruncate = [[NSMutableParagraphStyle alloc] init];
    _centerTruncate.alignment = NSTextAlignmentCenter;
    _centerTruncate.lineBreakMode = NSLineBreakByTruncatingTail;

    _leftTruncate = [[NSMutableParagraphStyle alloc] init];
    _leftTruncate.alignment = NSTextAlignmentLeft;
    _leftTruncate.lineBreakMode = NSLineBreakByTruncatingTail;
    return self;
}

- (BOOL)isFlipped { return YES; }

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (_ta) [self removeTrackingArea:_ta];
    _ta = [[NSTrackingArea alloc] initWithRect:self.bounds
                                       options:NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                         owner:self
                                      userInfo:nil];
    [self addTrackingArea:_ta];
}

- (NSInteger)totalSlotCount {
    if (self.appStoreFallback) return 1;
    return (NSInteger)self.suggestedIndices.count + (NSInteger)self.itemIndices.count;
}

- (BOOL)appIndexForSlot:(NSInteger)slot outAppIndex:(uint32_t *)outAppIndex {
    if (self.appStoreFallback || slot < 0) return NO;
    NSInteger s0 = (NSInteger)self.suggestedIndices.count;
    if (slot < s0) {
        if (outAppIndex) *outAppIndex = [self.suggestedIndices[(NSUInteger)slot] unsignedIntValue];
        return YES;
    }
    NSInteger s1Idx = slot - s0;
    if (s1Idx >= 0 && s1Idx < (NSInteger)self.itemIndices.count) {
        if (outAppIndex) *outAppIndex = [self.itemIndices[(NSUInteger)s1Idx] unsignedIntValue];
        return YES;
    }
    return NO;
}

- (CGFloat)section0Top { return 11.0; }

- (CGFloat)sectionDividerY {
    if (self.suggestedIndices.count == 0) return -1.0;
    if (self.viewMode == ZALauncherViewModeGrid) {
        return [self section0Top] + kGridCellH + 13.0; // Exact measured 13pt gap below Suggested row
    }
    return 10.0 + self.suggestedIndices.count * kListRowStride + 8.0;
}

- (CGFloat)section1Top {
    if (self.suggestedIndices.count > 0) {
        return [self sectionDividerY] + kSepH + 11.0; // Exact measured 11pt gap below divider
    }
    return self.isSearchMode ? 18.0 : 12.0;
}

- (CGFloat)gridColumnWidth {
    return (kWinW - kInsetH * 2.0) / (CGFloat)kGridCols;
}

- (NSRect)cellRectForSlot:(NSInteger)slot {
    if (self.appStoreFallback) {
        return NSMakeRect(12.0, 12.0, kWinW - 24.0, kFallbackRowH);
    }
    if (slot < 0) return NSZeroRect;
    NSInteger s0 = (NSInteger)self.suggestedIndices.count;

    if (self.viewMode == ZALauncherViewModeList) {
        if (slot < s0) {
            return NSMakeRect(12.0, 10.0 + slot * kListRowStride, kWinW - 24.0, kListRowH);
        }
        NSInteger idx = slot - s0;
        return NSMakeRect(12.0, [self section1Top] + idx * kListRowStride, kWinW - 24.0, kListRowH);
    }

    CGFloat colW = [self gridColumnWidth];
    if (slot < s0) {
        CGFloat x = kInsetH + (CGFloat)slot * colW;
        return NSMakeRect(x, [self section0Top], colW, kGridCellH);
    }
    NSInteger idx = slot - s0;
    NSInteger row = idx / kGridCols;
    NSInteger col = idx % kGridCols;
    CGFloat x = kInsetH + (CGFloat)col * colW;
    CGFloat y = [self section1Top] + (CGFloat)row * kGridRowStride;
    return NSMakeRect(x, y, colW, kGridCellH);
}

- (NSRect)iconRectInsideCell:(NSRect)cell {
    CGFloat iconX = cell.origin.x + floor((cell.size.width - kGridIconSize) * 0.5);
    return NSMakeRect(iconX, cell.origin.y, kGridIconSize, kGridIconSize);
}

- (NSRect)selectionPlateRectForSlot:(NSInteger)slot {
    NSRect cell = [self cellRectForSlot:slot];
    if (NSIsEmptyRect(cell)) return NSZeroRect;
    if (self.appStoreFallback || self.viewMode == ZALauncherViewModeList) {
        return cell;
    }
    // Tight flush frosted squircle collar wrapping directly around the 62.5x62.5 visible app icon!
    NSRect iconRect = [self iconRectInsideCell:cell];
    return NSInsetRect(iconRect, kSelectInset, kSelectInset);
}

- (CGFloat)requiredContentHeightForMinHeight:(CGFloat)minH {
    if (self.appStoreFallback) return MAX(minH, 90.0);
    NSInteger s0 = (NSInteger)self.suggestedIndices.count;
    NSInteger s1 = (NSInteger)self.itemIndices.count;
    CGFloat bottom = 20.0;
    if (self.viewMode == ZALauncherViewModeList) {
        if (s1 > 0) bottom = [self section1Top] + s1 * kListRowStride + 16.0;
        else if (s0 > 0) bottom = 10.0 + s0 * kListRowStride + 16.0;
    } else {
        if (s1 > 0) {
            NSInteger rows = (s1 + kGridCols - 1) / kGridCols;
            bottom = [self section1Top] + (CGFloat)(rows - 1) * kGridRowStride + kGridCellH + 22.0;
        } else if (s0 > 0) {
            bottom = [self section0Top] + kGridCellH + 22.0;
        }
    }
    return MAX(minH, ceil(bottom));
}

- (NSInteger)slotAtPoint:(NSPoint)pt {
    if (self.appStoreFallback) {
        return NSPointInRect(pt, [self cellRectForSlot:0]) ? 0 : -1;
    }
    NSInteger total = [self totalSlotCount];
    for (NSInteger i = 0; i < total; i++) {
        NSRect r = [self cellRectForSlot:i];
        if (NSPointInRect(pt, r)) return i;
    }
    return -1;
}

- (void)dealloc {
    [_scrollbarHideTimer invalidate];
}

- (CGFloat)maxScrollY {
    return MAX(0.0, self.contentHeight - self.bounds.size.height);
}

- (void)clampScrollOffset {
    CGFloat maxS = [self maxScrollY];
    if (self.scrollOffsetY < 0.0) self.scrollOffsetY = 0.0;
    if (self.scrollOffsetY > maxS) self.scrollOffsetY = maxS;
}

- (void)resetScrollToTop {
    self.scrollOffsetY = 0.0;
    _scrollbarAlpha = 0.0;
    [_scrollbarHideTimer invalidate];
    _scrollbarHideTimer = nil;
    [self setNeedsDisplay:YES];
}

- (void)scrollRectIntoViewport:(NSRect)rect {
    CGFloat viewH = self.bounds.size.height;
    if (viewH <= 1.0) return;
    CGFloat cur = self.scrollOffsetY;
    if (rect.origin.y < cur) {
        self.scrollOffsetY = rect.origin.y;
    } else if (CGRectGetMaxY(rect) > cur + viewH) {
        self.scrollOffsetY = CGRectGetMaxY(rect) - viewH;
    }
    [self clampScrollOffset];
    [self setNeedsDisplay:YES];
}

- (void)scrollWheel:(NSEvent *)event {
    CGFloat maxS = [self maxScrollY];
    if (maxS <= 0.5) return;
    CGFloat dy = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : (event.scrollingDeltaY * 18.0);
    if (fabs(dy) < 0.05) return;
    CGFloat next = self.scrollOffsetY - dy;
    if (next < 0.0) next = 0.0;
    if (next > maxS) next = maxS;
    if (fabs(next - self.scrollOffsetY) > 0.01) {
        self.scrollOffsetY = next;
        _scrollbarAlpha = 1.0;
        [_scrollbarHideTimer invalidate];
        __weak typeof(self) weakSelf = self;
        _scrollbarHideTimer = [NSTimer scheduledTimerWithTimeInterval:0.75 repeats:NO block:^(NSTimer * _Nonnull t) {
            (void)t;
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            s->_scrollbarAlpha = 0.0;
            [s setNeedsDisplay:YES];
        }];
        [self setNeedsDisplay:YES];
    }
}

- (NSPoint)contentPointFromEvent:(NSEvent *)event {
    NSPoint pt = [self convertPoint:event.locationInWindow fromView:nil];
    pt.y += self.scrollOffsetY;
    return pt;
}

- (void)mouseMoved:(NSEvent *)event {
    // Native macOS Apps.app has ZERO hover box in Grid mode — skip redraws completely!
    if (self.viewMode == ZALauncherViewModeGrid && !self.appStoreFallback) {
        self.hoveredSlot = -1;
        return;
    }
    NSPoint pt = [self contentPointFromEvent:event];
    NSInteger slot = [self slotAtPoint:pt];
    if (slot != self.hoveredSlot) {
        self.hoveredSlot = slot;
        [self setNeedsDisplay:YES];
        if (self.onHoverChanged) self.onHoverChanged(slot);
    }
}

- (void)mouseExited:(NSEvent *)event {
    (void)event;
    if (self.hoveredSlot != -1) {
        self.hoveredSlot = -1;
        [self setNeedsDisplay:YES];
    }
}

- (void)mouseDown:(NSEvent *)event {
    NSPoint pt = [self contentPointFromEvent:event];
    NSInteger slot = [self slotAtPoint:pt];
    self.pressedSlot = slot;
    [self setNeedsDisplay:YES];
}

- (void)mouseUp:(NSEvent *)event {
    NSPoint pt = [self contentPointFromEvent:event];
    NSInteger slot = [self slotAtPoint:pt];
    NSInteger pressed = self.pressedSlot;
    self.pressedSlot = -1;
    [self setNeedsDisplay:YES];
    if (slot >= 0 && slot == pressed) {
        if (self.appStoreFallback) {
            if (self.onActivateAppStore) self.onActivateAppStore();
        } else if (self.onActivateSlot) {
            self.onActivateSlot(slot);
        }
    }
}

- (void)rightMouseDown:(NSEvent *)event {
    if (self.appStoreFallback) return;
    NSPoint pt = [self contentPointFromEvent:event];
    NSInteger slot = [self slotAtPoint:pt];
    if (slot >= 0 && self.onContextMenu) {
        self.onContextMenu(slot, event);
    }
}

- (void)drawAppStoreFallbackRow {
    NSRect row = [self cellRectForSlot:0];
    BOOL pressed = (self.pressedSlot == 0);
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:row xRadius:15.0 yRadius:15.0];

    NSColor *fill = self.darkMode
        ? [NSColor colorWithWhite:1.0 alpha:(pressed ? 0.20 : 0.14)]
        : [NSColor colorWithWhite:0.0 alpha:(pressed ? 0.14 : 0.08)];
    [fill setFill];
    [path fill];

    NSColor *rim = self.darkMode
        ? [NSColor colorWithWhite:1.0 alpha:0.22]
        : [NSColor colorWithWhite:0.0 alpha:0.12];
    [rim setStroke];
    path.lineWidth = 0.75;
    [path stroke];

    NSImage *icon = [[ZAIconCache sharedCache] appStoreIcon];
    CGFloat iconSz = 34.0;
    NSRect iconRect = NSMakeRect(row.origin.x + 10.0,
                                 row.origin.y + floor((row.size.height - iconSz) * 0.5),
                                 iconSz, iconSz);
    [icon drawInRect:iconRect fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0 respectFlipped:YES hints:nil];

    NSString *title = self.appStoreFallbackTitle.length > 0
        ? self.appStoreFallbackTitle
        : (self.preferVietnamese ? @"Tìm kiếm trong App Store" : @"Search App Store");
    NSFont *font = [NSFont systemFontOfSize:15.0 weight:NSFontWeightMedium];
    NSColor *fg = self.darkMode
        ? [NSColor colorWithWhite:1.0 alpha:0.94]
        : [NSColor colorWithWhite:0.0 alpha:0.88];
    NSDictionary *attrs = @{
        NSFontAttributeName: font,
        NSForegroundColorAttributeName: fg,
        NSParagraphStyleAttributeName: _leftTruncate,
    };
    NSSize ts = [title sizeWithAttributes:attrs];
    NSRect tr = NSMakeRect(CGRectGetMaxX(iconRect) + 12.0,
                           row.origin.y + floor((row.size.height - ts.height) * 0.5) - 0.5,
                           row.size.width - 70.0,
                           ceil(ts.height));
    [title drawInRect:tr withAttributes:attrs];
}

- (void)drawSelectionPlateRect:(NSRect)plate radius:(CGFloat)radius alpha:(CGFloat)alpha {
    if (alpha <= 0.01) return;
    // Exact 1:1 macOS 27 Spotlight Search top-result collar (see Antigravity.app / Cove.app reference):
    // Solid soft frosted squircle halo hugging the icon tightly — ZERO hollow gap, ZERO wireframe outline!
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:plate xRadius:radius yRadius:radius];
    NSColor *fill = self.darkMode
        ? [NSColor colorWithWhite:1.0 alpha:0.27 * alpha]
        : [NSColor colorWithWhite:0.0 alpha:0.15 * alpha];
    [fill setFill];
    [path fill];

    NSColor *sheen = self.darkMode
        ? [NSColor colorWithWhite:1.0 alpha:0.14 * alpha]
        : [NSColor colorWithWhite:0.0 alpha:0.08 * alpha];
    [sheen setStroke];
    path.lineWidth = 0.65;
    [path stroke];
}

- (void)drawRect:(NSRect)dirtyRect {
    if (!_core) return;

    if (self.appStoreFallback) {
        [self drawAppStoreFallbackRow];
        return;
    }

    // Viewport-only rendering: zero tall NSScrollView IOSurface (saves ~23 MB GPU VRAM!)
    CGFloat sy = self.scrollOffsetY;
    NSRect contentDirty = NSOffsetRect(dirtyRect, 0.0, sy);

    [NSGraphicsContext saveGraphicsState];
    CGContextRef cg = [NSGraphicsContext currentContext].CGContext;
    CGContextTranslateCTM(cg, 0.0, -sy);

    // Section 0 / Section 1 hairline divider
    CGFloat divY = [self sectionDividerY];
    if (divY > 0.0 && self.itemIndices.count > 0) {
        NSRect divRect = NSMakeRect(kInsetH, divY, kWinW - kInsetH * 2.0, kSepH);
        if (NSIntersectsRect(divRect, contentDirty)) {
            NSColor *sepColor = self.darkMode
                ? [NSColor colorWithWhite:1.0 alpha:0.14]
                : [NSColor colorWithWhite:0.0 alpha:0.10];
            [sepColor setFill];
            NSRectFillUsingOperation(divRect, NSCompositingOperationSourceOver);
        }
    }

    // Draw smooth animated Liquid Glass selection plate behind the selected item
    if (self.selectedSlot >= 0 && self.selectedSlot < [self totalSlotCount]) {
        NSRect targetPlate = [self selectionPlateRectForSlot:self.selectedSlot];
        NSRect plate = targetPlate;
        if (self.hasAnimatedSelOrigin) {
            plate.origin = self.animatedSelOrigin;
        }
        if (NSIntersectsRect(plate, contentDirty)) {
            CGFloat rad = (self.viewMode == ZALauncherViewModeList) ? 12.0 : kSelectRadius;
            [self drawSelectionPlateRect:plate radius:rad alpha:MAX(0.0, MIN(1.0, self.animatedSelAlpha))];
        }
    }

    // Subtle hover highlight ONLY in List mode (native macOS Apps.app Grid has NO icon hover box!)
    if (self.viewMode == ZALauncherViewModeList &&
        self.hoveredSlot >= 0 &&
        self.hoveredSlot != self.selectedSlot &&
        self.hoveredSlot < [self totalSlotCount]) {
        NSRect hoverPlate = [self selectionPlateRectForSlot:self.hoveredSlot];
        if (NSIntersectsRect(hoverPlate, contentDirty)) {
            NSBezierPath *hp = [NSBezierPath bezierPathWithRoundedRect:hoverPlate xRadius:12.0 yRadius:12.0];
            NSColor *hf = self.darkMode
                ? [NSColor colorWithWhite:1.0 alpha:0.07]
                : [NSColor colorWithWhite:0.0 alpha:0.045];
            [hf setFill];
            [hp fill];
        }
    }

    NSFont *gridFont = [NSFont systemFontOfSize:12.5 weight:NSFontWeightMedium];
    NSFont *listFont = [NSFont systemFontOfSize:14.0 weight:NSFontWeightMedium];
    NSFont *catFont  = [NSFont systemFontOfSize:12.0 weight:NSFontWeightRegular];

    NSShadow *labelShadow = nil;
    if (self.darkMode) {
        labelShadow = [[NSShadow alloc] init];
        labelShadow.shadowColor = [NSColor colorWithWhite:0.0 alpha:0.40];
        labelShadow.shadowOffset = NSMakeSize(0.0, -1.0);
        labelShadow.shadowBlurRadius = 2.0;
    }

    NSColor *labelColor = self.darkMode
        ? [NSColor colorWithWhite:1.0 alpha:0.94]
        : [NSColor colorWithWhite:0.0 alpha:0.88];
    NSColor *subColor = self.darkMode
        ? [NSColor colorWithWhite:1.0 alpha:0.50]
        : [NSColor colorWithWhite:0.0 alpha:0.46];

    NSMutableDictionary *gridAttrs = [NSMutableDictionary dictionaryWithDictionary:@{
        NSFontAttributeName: gridFont,
        NSForegroundColorAttributeName: labelColor,
        NSParagraphStyleAttributeName: _centerTruncate,
    }];
    if (labelShadow) gridAttrs[NSShadowAttributeName] = labelShadow;

    NSDictionary *listAttrs = @{
        NSFontAttributeName: listFont,
        NSForegroundColorAttributeName: labelColor,
        NSParagraphStyleAttributeName: _leftTruncate,
    };
    NSDictionary *catAttrs = @{
        NSFontAttributeName: catFont,
        NSForegroundColorAttributeName: subColor,
    };

    NSInteger total = [self totalSlotCount];
    ZAIconCache *iconCache = [ZAIconCache sharedCache];
    __weak typeof(self) weakSelf = self;

    for (NSInteger slot = 0; slot < total; slot++) {
        NSRect cell = [self cellRectForSlot:slot];
        if (!NSIntersectsRect(NSInsetRect(cell, -8.0, -8.0), contentDirty)) continue;

        uint32_t appIdx = 0;
        if (![self appIndexForSlot:slot outAppIndex:&appIdx]) continue;
        ZAAppRecordView rec;
        if (!za_core_get_app(_core, appIdx, &rec)) continue;

        NSString *path = [NSString stringWithUTF8String:rec.path ?: ""];
        NSString *name = [NSString stringWithUTF8String:rec.display_name ?: ""];

        NSImage *icon = [iconCache iconForAppPath:path completion:^(NSImage * _Nullable loaded) {
            if (!loaded) return;
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            [strongSelf setNeedsDisplay:YES];
        }];

        BOOL pressed = (slot == self.pressedSlot);

        if (self.viewMode == ZALauncherViewModeList) {
            CGFloat iconSz = 30.0;
            NSRect ir = NSMakeRect(cell.origin.x + 12.0,
                                   cell.origin.y + floor((cell.size.height - iconSz) * 0.5),
                                   iconSz, iconSz);
            if (pressed) ir = NSInsetRect(ir, 1.5, 1.5);
            if (icon) {
                [icon drawInRect:ir fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0 respectFlipped:YES hints:nil];
            }
            const char *catC = za_category_localized_name(rec.category_id, self.preferVietnamese);
            NSString *catName = [NSString stringWithUTF8String:catC ?: ""];
            NSSize catSz = [catName sizeWithAttributes:catAttrs];
            CGFloat catX = CGRectGetMaxX(cell) - 14.0 - ceil(catSz.width);
            [catName drawAtPoint:NSMakePoint(catX, cell.origin.y + floor((cell.size.height - catSz.height) * 0.5))
                  withAttributes:catAttrs];

            NSSize nameSz = [name sizeWithAttributes:listAttrs];
            NSRect nr = NSMakeRect(CGRectGetMaxX(ir) + 12.0,
                                   cell.origin.y + floor((cell.size.height - nameSz.height) * 0.5) - 0.5,
                                   MAX(40.0, catX - CGRectGetMaxX(ir) - 24.0),
                                   ceil(nameSz.height));
            [name drawInRect:nr withAttributes:listAttrs];
        } else {
            NSRect ir = [self iconRectInsideCell:cell];
            if (pressed) {
                ir = NSInsetRect(ir, 2.8, 2.8);
            }
            if (icon) {
                [icon drawInRect:ir fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0 respectFlipped:YES hints:nil];
            } else {
                // Soft translucent squircle placeholder during initial 2ms async icon hydration
                NSBezierPath *ph = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(ir, 6.0, 6.0) xRadius:15.0 yRadius:15.0];
                [[NSColor colorWithWhite:(self.darkMode ? 1.0 : 0.0) alpha:0.08] setFill];
                [ph fill];
            }

            // Label: exact 1:1 with Apple Search mode (all search hits display ".app", Browse displays clean names)
            NSString *displayLabel = name;
            if (self.isSearchMode && ![displayLabel hasSuffix:@".app"]) {
                displayLabel = [displayLabel stringByAppendingString:@".app"];
            }
            NSRect lr = NSMakeRect(cell.origin.x + 3.0, cell.origin.y + 79.0, cell.size.width - 6.0, 17.0);
            [displayLabel drawInRect:lr withAttributes:gridAttrs];
        }
    }

    [NSGraphicsContext restoreGraphicsState];

    // Sleek auto-fading macOS overlay scrollbar thumb (zero NSScroller subviews!)
    CGFloat maxS = [self maxScrollY];
    if (maxS > 1.0 && _scrollbarAlpha > 0.01) {
        CGFloat viewH = self.bounds.size.height;
        CGFloat trackH = viewH - 16.0;
        CGFloat thumbH = MAX(28.0, trackH * (viewH / self.contentHeight));
        CGFloat frac = sy / maxS;
        CGFloat thumbY = 8.0 + frac * (trackH - thumbH);
        NSRect thumb = NSMakeRect(self.bounds.size.width - 9.0, thumbY, 5.0, thumbH);
        NSBezierPath *tp = [NSBezierPath bezierPathWithRoundedRect:thumb xRadius:2.5 yRadius:2.5];
        NSColor *tc = self.darkMode
            ? [NSColor colorWithWhite:1.0 alpha:0.30 * _scrollbarAlpha]
            : [NSColor colorWithWhite:0.0 alpha:0.25 * _scrollbarAlpha];
        [tc setFill];
        [tp fill];
    }
}

@end

#pragma mark - Search Field (Captures Arrow Keys, Tab, Return, Escape Cleanly)

@interface ZASearchTextField : NSTextField
@end
@implementation ZASearchTextField
- (BOOL)becomeFirstResponder {
    BOOL ok = [super becomeFirstResponder];
    if (ok) {
        NSTextView *tv = (NSTextView *)self.currentEditor;
        if ([tv isKindOfClass:[NSTextView class]]) {
            NSAppearance *app = self.effectiveAppearance ?: NSApp.effectiveAppearance;
            BOOL dark = [[app bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]]
                         isEqualToString:NSAppearanceNameDarkAqua];
            tv.insertionPointColor = dark ? [NSColor colorWithWhite:1.0 alpha:0.92] : [NSColor colorWithWhite:0.0 alpha:0.88];
        }
    }
    return ok;
}
@end

typedef NS_ENUM(NSInteger, ZAOpenCloseStyle) {
    ZAOpenCloseStyleStandard      = 0, // Velvety Liquid Glass bloom + micro-overshoot (0.88 -> 1.014 -> 1.0)
    ZAOpenCloseStyleTrackpadPinch = 1, // 1:1 Launchpad/Apps finger-locked inward/outward zoom (1.12 <-> 1.0)
    ZAOpenCloseStyleLaunchApp     = 2, // Crisp forward zoom-dissolve (1.0 -> 1.055) when launching an app
};

#pragma mark - Main Launcher Panel Controller

@interface ZALauncherPanelController () <NSTextFieldDelegate, NSWindowDelegate> {
    ZACore *_core;
    ZASpringState _openSpring;
    ZASpringState _contentSpring;
    ZASpringState _filterSpring;
    ZASpringState _selXSpring;
    ZASpringState _selYSpring;
    ZASpringState _selAlphaSpring;
    double _openTarget;
    double _contentTarget;
    double _filterTarget;
    double _selXTarget;
    double _selYTarget;
    double _selAlphaTarget;
    BOOL _closing;
    BOOL _interactiveGestureActive;
    ZAOpenCloseStyle _animStyle;
    CFTimeInterval _lastFrameTime;
    CFTimeInterval _lastExternalDismissTime;
}

@property (nonatomic, strong) ZALauncherWindow *launcherWindow;
@property (nonatomic, strong) ZAAnimationCanvasView *animationCanvas;
@property (nonatomic, strong) ZAGlassView *glassView;
@property (nonatomic, strong) ZAFlippedView *rootContent;

// Header
@property (nonatomic, strong) NSButton *appsGlyphButton;
@property (nonatomic, strong) ZASearchTextField *searchField;
@property (nonatomic, strong) ZACompletionPillView *completionPill;
@property (nonatomic, strong) NSButton *topMatchIconButton;
@property (nonatomic, strong) ZAEllipsisButton *ellipsisButton;
@property (nonatomic, strong) NSView *headerDivider;

// Filter bar
@property (nonatomic, strong) ZAFlippedView *filterContainer;
@property (nonatomic, strong) ZAHorizontalScrollView *filterScrollView;
@property (nonatomic, strong) ZACategoryStripView *categoryStrip;
@property (nonatomic, strong) CAGradientLayer *filterFadeMask;

// Results (viewport-only single canvas — ZERO NSScrollView IOSurface bloat!)
@property (nonatomic, strong) ZAResultsCanvasView *resultsCanvas;

// State
@property (nonatomic, assign) BOOL preferVietnamese;
@property (nonatomic, assign) BOOL panelBuilt;
@property (nonatomic, assign) BOOL categoriesDirty;
@property (nonatomic, assign) NSInteger appliedDarkState; // -1 unset, 0 light, 1 dark
@property (nonatomic, assign) uint32_t selectedCategoryID;
@property (nonatomic, assign) uint32_t topMatchAppIndex;
@property (nonatomic, assign) BOOL inMenuTracking;
@property (nonatomic, strong, nullable) CADisplayLink *displayLink;
@property (nonatomic, strong, nullable) id globalClickMonitor;
@property (nonatomic, strong, nullable) NSTimer *idleTrimTimer;
@property (nonatomic, assign) NSRect restingWindowFrame;

@end

@implementation ZALauncherPanelController

- (instancetype)initWithCore:(ZACore *)core preferVietnamese:(BOOL)preferVietnamese {
    self = [super init];
    if (!self) return nil;

    _core = core;
    _preferVietnamese = preferVietnamese;
    _viewMode = ZALauncherViewModeGrid;
    _showSuggestions = YES;
    _trackpadPinchEnabled = YES;
    _categoriesDirty = YES;
    _appliedDarkState = -1;
    _selectedCategoryID = ZACategoryAll;
    _topMatchAppIndex = UINT32_MAX;

    _openSpring = (ZASpringState){0.0, 0.0};
    _contentSpring = (ZASpringState){0.0, 0.0};
    _filterSpring = (ZASpringState){1.0, 0.0};
    _selXSpring = (ZASpringState){0.0, 0.0};
    _selYSpring = (ZASpringState){0.0, 0.0};
    _selAlphaSpring = (ZASpringState){0.0, 0.0};
    _openTarget = 0.0;
    _contentTarget = 1.0;
    _filterTarget = 1.0;
    _selAlphaTarget = 0.0;

    // Lazy window construction: keep cold --background startup at ~5-8 MB (ZERO Metal/IOSurface until opened!)
    [self installAppearanceObservers];
    return self;
}

- (void)ensurePanelBuilt {
    if (self.panelBuilt) return;
    [self buildPanel];
    self.panelBuilt = YES;
}

- (void)dealloc {
    [self stopDisplayLink];
    [self.idleTrimTimer invalidate];
    if (self.globalClickMonitor) {
        [NSEvent removeMonitor:self.globalClickMonitor];
    }
    [[NSDistributedNotificationCenter defaultCenter] removeObserver:self];
}

- (NSPanel *)panel {
    return self.launcherWindow;
}

- (BOOL)isVisible {
    return self.panelBuilt && self.launcherWindow.isVisible && !_closing;
}

- (BOOL)isDark {
    return self.glassView ? self.glassView.isDarkAppearance : YES;
}

#pragma mark - UI Construction

- (void)buildPanel {
    NSRect canvasFrame = NSMakeRect(0, 0, kWinW + kAnimPadX * 2.0, kWinH + kAnimPadY * 2.0);
    NSRect glassFrame = NSMakeRect(kAnimPadX, kAnimPadY, kWinW, kWinH);
    NSRect localFrame = NSMakeRect(0, 0, kWinW, kWinH);

    self.launcherWindow = [[ZALauncherWindow alloc] initWithContentRect:canvasFrame
                                                              styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                                                backing:NSBackingStoreBuffered
                                                                  defer:NO];
    self.launcherWindow.delegate = self;
    self.launcherWindow.opaque = NO;
    self.launcherWindow.backgroundColor = NSColor.clearColor;
    self.launcherWindow.hasShadow = YES;
    self.launcherWindow.level = (NSWindowLevel)23; // Exact Spotlight layer=23
    self.launcherWindow.collectionBehavior =
        NSWindowCollectionBehaviorCanJoinAllSpaces |
        NSWindowCollectionBehaviorFullScreenAuxiliary |
        NSWindowCollectionBehaviorTransient |
        NSWindowCollectionBehaviorIgnoresCycle;
    self.launcherWindow.hidesOnDeactivate = NO;
    self.launcherWindow.releasedWhenClosed = NO;
    self.launcherWindow.movableByWindowBackground = NO;
    self.launcherWindow.animationBehavior = NSWindowAnimationBehaviorNone;

    __weak typeof(self) weakSelf = self;
    self.launcherWindow.onKeyDown = ^BOOL(NSEvent *event) {
        __strong typeof(weakSelf) s = weakSelf;
        return s ? [s handlePanelKeyEvent:event] : NO;
    };

    // Transparent padded animation host so Liquid Glass blooms & pinches unclipped!
    self.animationCanvas = [[ZAAnimationCanvasView alloc] initWithFrame:canvasFrame];
    self.animationCanvas.wantsLayer = YES;
    self.animationCanvas.layer.backgroundColor = NSColor.clearColor.CGColor;
    self.animationCanvas.onOutsideClick = ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (s && s.isVisible && !s.inMenuTracking) {
            s->_lastExternalDismissTime = CACurrentMediaTime();
            [s dismissAnimated:YES];
        }
    };
    self.launcherWindow.contentView = self.animationCanvas;

    self.glassView = [[ZAGlassView alloc] initWithFrame:glassFrame cornerRadius:kWinRadius];
    [self.animationCanvas addSubview:self.glassView];
    self.animationCanvas.glassChild = self.glassView;

    self.rootContent = [[ZAFlippedView alloc] initWithFrame:localFrame];
    self.rootContent.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    self.rootContent.wantsLayer = YES;
    [self.glassView addSubview:self.rootContent];

    // 1. Header: Leading monochrome 'A' Apps glyph
    self.appsGlyphButton = [[NSButton alloc] initWithFrame:NSMakeRect(17.0, 16.5, 28.0, 26.0)];
    self.appsGlyphButton.bordered = NO;
    self.appsGlyphButton.imagePosition = NSImageOnly;
    self.appsGlyphButton.target = self;
    self.appsGlyphButton.action = @selector(handleAppsGlyphClick:);
    [self.rootContent addSubview:self.appsGlyphButton];

    // 2. Header: Spotlight Search TextField
    self.searchField = [[ZASearchTextField alloc] initWithFrame:NSMakeRect(56.0, 14.0, 688.0, 32.0)];
    self.searchField.bordered = NO;
    self.searchField.bezeled = NO;
    self.searchField.drawsBackground = NO;
    self.searchField.focusRingType = NSFocusRingTypeNone;
    self.searchField.font = [NSFont systemFontOfSize:23.0 weight:NSFontWeightRegular];
    self.searchField.usesSingleLineMode = YES;
    self.searchField.cell.wraps = NO;
    self.searchField.cell.scrollable = YES;
    self.searchField.delegate = self;
    [self.rootContent addSubview:self.searchField];

    // 3. Header: Inline Completion Capsule ("ve.app — Mở" / "— Tìm kiếm trong App Store")
    self.completionPill = [[ZACompletionPillView alloc] initWithFrame:NSZeroRect];
    self.completionPill.font = self.searchField.font;
    self.completionPill.hidden = YES;
    [self.rootContent addSubview:self.completionPill];

    // 4. Header: Trailing Top-Match Mini App Icon (26x26)
    self.topMatchIconButton = [[NSButton alloc] initWithFrame:NSMakeRect(760.0, 16.5, 26.0, 26.0)];
    self.topMatchIconButton.bordered = NO;
    self.topMatchIconButton.imagePosition = NSImageOnly;
    self.topMatchIconButton.imageScaling = NSImageScaleProportionallyUpOrDown;
    self.topMatchIconButton.hidden = YES;
    self.topMatchIconButton.target = self;
    self.topMatchIconButton.action = @selector(handleTopMatchIconClick:);
    [self.rootContent addSubview:self.topMatchIconButton];

    // 5. Header: Trailing '...' ViewOptionsMenu Button
    self.ellipsisButton = [[ZAEllipsisButton alloc] initWithFrame:NSMakeRect(796.0, 15.0, 29.0, 29.0)];
    self.ellipsisButton.onPress = ^(NSView *sender) {
        __strong typeof(weakSelf) s = weakSelf;
        if (s) [s showViewOptionsMenuFromView:sender];
    };
    [self.rootContent addSubview:self.ellipsisButton];

    // 6. Header Bottom Hairline Divider (x=20, y=59, w=804, h=1)
    self.headerDivider = [[NSView alloc] initWithFrame:NSMakeRect(kInsetH, kHeaderH, kWinW - kInsetH * 2.0, kSepH)];
    self.headerDivider.wantsLayer = YES;
    [self.rootContent addSubview:self.headerDivider];

    // 7. Category Filter Bar (y=60..107, smoothly collapsible via Zig spring!)
    self.filterContainer = [[ZAFlippedView alloc] initWithFrame:NSMakeRect(0.0, kHeaderH + kSepH, kWinW, kFilterBarH)];
    self.filterContainer.wantsLayer = YES;
    self.filterContainer.layer.masksToBounds = YES;
    [self.rootContent addSubview:self.filterContainer];

    self.filterScrollView = [[ZAHorizontalScrollView alloc] initWithFrame:NSMakeRect(kInsetH, 10.0, kWinW - kInsetH, kPillH)];
    self.filterScrollView.drawsBackground = NO;
    self.filterScrollView.hasHorizontalScroller = NO;
    self.filterScrollView.hasVerticalScroller = NO;
    self.filterScrollView.horizontalScrollElasticity = NSScrollElasticityAllowed;
    self.filterScrollView.verticalScrollElasticity = NSScrollElasticityNone;
    self.filterScrollView.wantsLayer = YES;

    self.categoryStrip = [[ZACategoryStripView alloc] initWithFrame:NSMakeRect(0, 0, kWinW - kInsetH, kPillH)];
    self.categoryStrip.onSelectCategory = ^(uint32_t cid) {
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        s.selectedCategoryID = cid;
        s.categoryStrip.selectedCategoryID = cid;
        [s.categoryStrip setNeedsDisplay:YES];
        // Subtle fluid settle when switching categories
        s->_contentSpring = (ZASpringState){0.62, 1.2};
        s->_contentTarget = 1.0;
        [s runQueryAndRefreshUI];
        [s.resultsCanvas resetScrollToTop];
    };
    self.filterScrollView.documentView = self.categoryStrip;
    [self.filterContainer addSubview:self.filterScrollView];

    // Gentle right-edge fade matching Image 1 (lets the 8th pill 'Khác' peek cleanly!)
    self.filterFadeMask = [CAGradientLayer layer];
    self.filterFadeMask.frame = self.filterScrollView.bounds;
    self.filterFadeMask.startPoint = CGPointMake(0.0, 0.5);
    self.filterFadeMask.endPoint = CGPointMake(1.0, 0.5);
    self.filterFadeMask.colors = @[
        (__bridge id)[NSColor whiteColor].CGColor,
        (__bridge id)[NSColor whiteColor].CGColor,
        (__bridge id)[NSColor clearColor].CGColor,
    ];
    self.filterFadeMask.locations = @[@0.0, @0.962, @1.0];
    self.filterScrollView.layer.mask = self.filterFadeMask;

    // 8. Viewport-Only Results Canvas (fixed 844x473 frame -> eliminates ~23 MB NSScrollView IOSurface!)
    CGFloat resultsY = kHeaderH + kSepH + kFilterBarH;
    self.resultsCanvas = [[ZAResultsCanvasView alloc] initWithFrame:NSMakeRect(0.0, resultsY, kWinW, kWinH - resultsY)];
    self.resultsCanvas.wantsLayer = YES;
    self.resultsCanvas.layer.masksToBounds = YES;
    self.resultsCanvas.core = _core;
    self.resultsCanvas.preferVietnamese = _preferVietnamese;
    self.resultsCanvas.onActivateSlot = ^(NSInteger slot) {
        __strong typeof(weakSelf) s = weakSelf;
        if (s) [s launchSlot:slot];
    };
    self.resultsCanvas.onActivateAppStore = ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (s) [s openAppStoreSearch];
    };
    self.resultsCanvas.onContextMenu = ^(NSInteger slot, NSEvent *event) {
        __strong typeof(weakSelf) s = weakSelf;
        if (s) [s showAppContextMenuForSlot:slot withEvent:event];
    };
    [self.rootContent addSubview:self.resultsCanvas];

    [self applyAppearanceColorsForced:YES];
}

- (void)installAppearanceObservers {
    [[NSDistributedNotificationCenter defaultCenter] addObserver:self
                                                        selector:@selector(handleSystemThemeChanged:)
                                                            name:@"AppleInterfaceThemeChangedNotification"
                                                          object:nil];
}

- (void)handleSystemThemeChanged:(NSNotification *)note {
    (void)note;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self.panelBuilt) return;
        [self.glassView refreshAppearance];
        [self applyAppearanceColorsForced:YES];
        [self.resultsCanvas setNeedsDisplay:YES];
        [self.categoryStrip setNeedsDisplay:YES];
    });
}

- (void)applyAppearanceColorsForced:(BOOL)forced {
    if (!self.panelBuilt) return;
    BOOL dark = [self isDark];
    NSInteger state = dark ? 1 : 0;
    if (!forced && self.appliedDarkState == state) return;
    self.appliedDarkState = state;

    NSColor *glyphColor = dark
        ? [NSColor colorWithWhite:1.0 alpha:0.78]
        : [NSColor colorWithWhite:0.0 alpha:0.62];
    self.appsGlyphButton.image = [ZAGlassView appsMonochromeGlyphWithSize:NSMakeSize(24.0, 24.0) color:glyphColor];

    self.searchField.textColor = dark
        ? [NSColor colorWithWhite:1.0 alpha:0.96]
        : [NSColor colorWithWhite:0.0 alpha:0.92];
    NSString *phText = self.preferVietnamese ? @"Tìm kiếm Spotlight" : @"Spotlight Search";
    NSColor *phColor = dark
        ? [NSColor colorWithWhite:1.0 alpha:0.46]
        : [NSColor colorWithWhite:0.0 alpha:0.40];
    self.searchField.placeholderAttributedString = [[NSAttributedString alloc]
        initWithString:phText
            attributes:@{
                NSFontAttributeName: self.searchField.font,
                NSForegroundColorAttributeName: phColor,
            }];

    self.completionPill.darkMode = dark;
    [self.completionPill setNeedsDisplay:YES];

    self.ellipsisButton.darkMode = dark;
    [self.ellipsisButton setNeedsDisplay:YES];

    self.headerDivider.layer.backgroundColor = dark
        ? [NSColor colorWithWhite:1.0 alpha:0.14].CGColor
        : [NSColor colorWithWhite:0.0 alpha:0.10].CGColor;

    self.categoryStrip.darkMode = dark;
    [self.categoryStrip setNeedsDisplay:YES];

    self.resultsCanvas.darkMode = dark;
    [self.resultsCanvas setNeedsDisplay:YES];
}

#pragma mark - Querying Zig Core (Zero-Alloc Sub-50us)

- (void)reloadDataKeepingQuery:(BOOL)keepQuery {
    self.categoriesDirty = YES;
    if (!self.panelBuilt) return;
    if (!keepQuery) {
        self.searchField.stringValue = @"";
        self.selectedCategoryID = ZACategoryAll;
    }
    [self.categoryStrip rebuildWithCore:_core];
    self.categoriesDirty = NO;
    self.categoryStrip.selectedCategoryID = self.selectedCategoryID;
    [self runQueryAndRefreshUI];
}

- (void)runQueryAndRefreshUI {
    NSString *q = self.searchField.stringValue ?: @"";
    ZAQueryResult res = za_core_query(_core, q.UTF8String, self.selectedCategoryID, self.showSuggestions);

    NSMutableArray<NSNumber *> *sug = [NSMutableArray arrayWithCapacity:res.suggested_count];
    for (uint32_t i = 0; i < res.suggested_count; i++) {
        [sug addObject:@(res.suggested_indices[i])];
    }
    NSMutableArray<NSNumber *> *items = [NSMutableArray arrayWithCapacity:res.item_count];
    for (uint32_t i = 0; i < res.item_count; i++) {
        [items addObject:@(res.item_indices[i])];
    }

    self.resultsCanvas.viewMode = self.viewMode;
    self.resultsCanvas.isSearchMode = res.is_search_mode;
    self.resultsCanvas.appStoreFallback = res.app_store_fallback;
    self.resultsCanvas.appStoreFallbackTitle = res.completion_action
        ? [NSString stringWithUTF8String:res.completion_action] : @"";
    self.resultsCanvas.suggestedIndices = sug;
    self.resultsCanvas.itemIndices = items;
    self.topMatchAppIndex = res.top_match_index;

    // Selection state: in Search mode (Screenshot 2), select top match automatically!
    // In Browse mode (Screenshot 1), no selection box until keyboard navigation starts.
    if (res.is_search_mode && !res.app_store_fallback && items.count > 0) {
        [self setSelectedSlot:0 snapIfHidden:YES];
    } else {
        [self setSelectedSlot:-1 snapIfHidden:YES];
    }

    // Update Filter Bar Zig spring target (collapse to 0pt in Search mode!)
    _filterTarget = res.is_search_mode ? 0.0 : 1.0;

    // Update Inline Completion Pill & Trailing Top-Match Mini Icon
    [self updateInlineCompletionWithResult:&res typedQuery:q];
    [self updateResultsCanvasFrame];
    [self ensureDisplayLinkRunning];
}

- (void)updateInlineCompletionWithResult:(const ZAQueryResult *)res typedQuery:(NSString *)q {
    if (!res->is_search_mode || !res->inline_completion || res->inline_completion[0] == 0) {
        self.completionPill.hidden = YES;
        self.topMatchIconButton.hidden = YES;
        return;
    }

    NSString *rawComp = [NSString stringWithUTF8String:res->inline_completion];
    BOOL startsWithSpace = [rawComp hasPrefix:@" "];
    NSString *displayComp = startsWithSpace ? [rawComp substringFromIndex:1] : rawComp;

    NSDictionary *attrs = @{NSFontAttributeName: self.searchField.font};
    CGFloat typedW = [q sizeWithAttributes:attrs].width;
    CGFloat compW = [displayComp sizeWithAttributes:attrs].width;

    // Tight join right against typed text ("co" + "ve.app — Mở"), or 5pt gap before "— Tìm kiếm trong App Store"
    CGFloat padL = startsWithSpace ? 7.0 : 2.5;
    CGFloat padR = 9.0;
    CGFloat pillX = self.searchField.frame.origin.x + 3.5 + ceil(typedW) + (startsWithSpace ? 4.0 : 0.0);
    CGFloat maxRight = self.topMatchIconButton.frame.origin.x - 10.0;
    CGFloat pillW = MIN(ceil(compW) + padL + padR, MAX(0.0, maxRight - pillX));

    if (pillW > 24.0) {
        self.completionPill.text = displayComp;
        self.completionPill.tightLeadingJoin = !startsWithSpace;
        self.completionPill.frame = NSMakeRect(pillX, 14.0, pillW, 31.0);
        self.completionPill.hidden = NO;
        [self.completionPill setNeedsDisplay:YES];
    } else {
        self.completionPill.hidden = YES;
    }

    // Trailing 26x26 top-match mini icon (capture value, NEVER stack pointer `res`!)
    uint32_t expectedTopIdx = res->top_match_index;
    if (res->app_store_fallback) {
        self.topMatchIconButton.image = [[ZAIconCache sharedCache] appStoreIcon];
        self.topMatchIconButton.hidden = NO;
    } else if (expectedTopIdx != UINT32_MAX) {
        ZAAppRecordView rec;
        if (za_core_get_app(_core, expectedTopIdx, &rec)) {
            NSString *path = [NSString stringWithUTF8String:rec.path ?: ""];
            __weak typeof(self) weakSelf = self;
            NSImage *ic = [[ZAIconCache sharedCache] iconForAppPath:path completion:^(NSImage * _Nullable loaded) {
                __strong typeof(weakSelf) s = weakSelf;
                if (s && loaded && s.topMatchAppIndex == expectedTopIdx) {
                    s.topMatchIconButton.image = loaded;
                    s.topMatchIconButton.hidden = NO;
                    [s.topMatchIconButton setNeedsDisplay:YES];
                }
            }];
            if (ic) {
                self.topMatchIconButton.image = ic;
                self.topMatchIconButton.hidden = NO;
                [self.topMatchIconButton setNeedsDisplay:YES];
            } else {
                self.topMatchIconButton.hidden = YES;
            }
        }
    } else {
        self.topMatchIconButton.hidden = YES;
    }
}

- (void)updateResultsCanvasFrame {
    CGFloat visH = self.resultsCanvas.frame.size.height;
    self.resultsCanvas.contentHeight = [self.resultsCanvas requiredContentHeightForMinHeight:visH];
    [self.resultsCanvas clampScrollOffset];
    [self.resultsCanvas setNeedsDisplay:YES];
}

- (void)setSelectedSlot:(NSInteger)slot snapIfHidden:(BOOL)snapIfHidden {
    NSInteger maxSlots = [self.resultsCanvas totalSlotCount];
    if (slot < 0 || slot >= maxSlots || self.resultsCanvas.appStoreFallback) {
        self.resultsCanvas.selectedSlot = -1;
        _selAlphaTarget = 0.0;
        [self ensureDisplayLinkRunning];
        return;
    }

    BOOL wasHidden = (self.resultsCanvas.selectedSlot < 0 || _selAlphaSpring.pos < 0.05);
    self.resultsCanvas.selectedSlot = slot;
    NSRect plate = [self.resultsCanvas selectionPlateRectForSlot:slot];
    _selXTarget = plate.origin.x;
    _selYTarget = plate.origin.y;
    _selAlphaTarget = 1.0;

    if (wasHidden && snapIfHidden) {
        _selXSpring = (ZASpringState){plate.origin.x, 0.0};
        _selYSpring = (ZASpringState){plate.origin.y, 0.0};
        self.resultsCanvas.animatedSelOrigin = plate.origin;
        self.resultsCanvas.hasAnimatedSelOrigin = YES;
    }
    [self scrollSlotIntoView:slot];
    [self ensureDisplayLinkRunning];
}

- (void)scrollSlotIntoView:(NSInteger)slot {
    if (slot < 0) return;
    NSRect cell = NSInsetRect([self.resultsCanvas cellRectForSlot:slot], 0.0, -10.0);
    [self.resultsCanvas scrollRectIntoViewport:cell];
}

#pragma mark - 120fps Zig-Driven Spring Loop (Zero Idle CPU)

- (void)ensureDisplayLinkRunning {
    if (self.displayLink) return;
    NSScreen *sc = self.panel.screen ?: [self screenUnderMouse];
    if (!sc) return;
    _lastFrameTime = CACurrentMediaTime();
    self.displayLink = [sc displayLinkWithTarget:self selector:@selector(onDisplayLink:)];
    [self.displayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
}

- (void)stopDisplayLink {
    if (self.displayLink) {
        [self.displayLink invalidate];
        self.displayLink = nil;
    }
}

static inline double ZASmoothstep(double edge0, double edge1, double x) {
    double t = (x - edge0) / (edge1 - edge0);
    if (t < 0.0) t = 0.0;
    if (t > 1.0) t = 1.0;
    return t * t * (3.0 - 2.0 * t);
}

- (void)applyOpenProgressTransform:(double)rawProgress contentProgress:(double)contentProgress {
    // Allow natural slight spring overshoot (~1.015) on scale/position while clamping opacity to [0,1]
    double p = MAX(0.0, MIN(1.08, rawProgress));
    double pClamped = MAX(0.0, MIN(1.0, rawProgress));
    double cp = MAX(0.0, MIN(1.06, contentProgress));
    double cpClamped = MAX(0.0, MIN(1.0, contentProgress));

    CGFloat alpha = 1.0;
    CGFloat scale = 1.0;
    CGFloat dy = 0.0; // Non-flipped glassView parent: +dy moves UP, -dy moves DOWN

    if (_animStyle == ZAOpenCloseStyleTrackpadPinch) {
        // 1:1 Apple Launchpad/Apps finger-locked inward/outward glass convergence
        alpha = (CGFloat)pow(pClamped, 0.78);
        scale = (CGFloat)(1.12 - 0.12 * p);
        dy = (CGFloat)((1.0 - p) * -10.0);
    } else if (_animStyle == ZAOpenCloseStyleLaunchApp) {
        // App launch: exhilarating subtle forward zoom-dissolve into the opening app!
        alpha = (CGFloat)(pClamped * pClamped);
        scale = (CGFloat)(1.0 + (1.0 - pClamped) * 0.055);
        dy = (CGFloat)((1.0 - pClamped) * 5.0);
    } else if (_closing) {
        // Silky dismiss retraction: gentle shrink + soft downward glide
        alpha = (CGFloat)ZASmoothstep(0.0, 0.85, pClamped);
        scale = (CGFloat)(0.90 + 0.10 * pClamped);
        dy = (CGFloat)(-(1.0 - pClamped) * 14.0);
    } else {
        // Velvety Liquid Glass bloom open: 0.88 -> ~1.014 -> 1.00 + gentle upward float!
        alpha = (CGFloat)ZASmoothstep(0.0, 0.58, pClamped);
        scale = (CGFloat)(0.88 + 0.12 * p);
        dy = (CGFloat)(-(1.0 - p) * 18.0);
    }

    self.panel.alphaValue = alpha;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];

    // Transform the ENTIRE Liquid Glass slab (backdrop blur + refractive rim + shadow) unclipped!
    CATransform3D gt = CATransform3DIdentity;
    gt = CATransform3DTranslate(gt, kWinW * 0.5, kWinH * 0.5 + dy, 0.0);
    gt = CATransform3DScale(gt, scale, scale, 1.0);
    gt = CATransform3DTranslate(gt, -kWinW * 0.5, -kWinH * 0.5, 0.0);
    self.glassView.layer.transform = gt;

    // Subtle trailing depth-parallax on the icon grid inside the glass (feels weightless at 120fps!)
    if (self.resultsCanvas.layer) {
        CGFloat rw = self.resultsCanvas.bounds.size.width;
        CGFloat rh = self.resultsCanvas.bounds.size.height;
        CGFloat cScale = (CGFloat)(0.968 + 0.032 * cp);
        CGFloat cDy = (CGFloat)((1.0 - cp) * 11.0); // Flipped rootContent: +cDy starts slightly below and rises up
        CATransform3D ct = CATransform3DIdentity;
        ct = CATransform3DTranslate(ct, rw * 0.5, rh * 0.5 + cDy, 0.0);
        ct = CATransform3DScale(ct, cScale, cScale, 1.0);
        ct = CATransform3DTranslate(ct, -rw * 0.5, -rh * 0.5, 0.0);
        self.resultsCanvas.layer.transform = ct;
        self.resultsCanvas.layer.opacity = (float)(0.25 + 0.75 * cpClamped);
    }

    [CATransaction commit];
}

- (void)onDisplayLink:(CADisplayLink *)link {
    (void)link;
    if (_interactiveGestureActive) {
        [self stopDisplayLink];
        return;
    }
    CFTimeInterval now = CACurrentMediaTime();
    double dt = now - _lastFrameTime;
    _lastFrameTime = now;
    if (dt <= 0.0 || dt > 0.12) dt = 1.0 / 120.0;

    // Tuned Apple-caliber spring physics:
    double openK = _closing ? (_animStyle == ZAOpenCloseStyleLaunchApp ? 520.0 : 460.0) : 390.0;
    double openD = _closing ? (_animStyle == ZAOpenCloseStyleLaunchApp ? 36.0  : 33.0)  : 26.8;
    bool clampOpen = _closing || (_animStyle == ZAOpenCloseStyleTrackpadPinch);

    BOOL openDone    = za_spring_step(&_openSpring, _openTarget, openK, openD, dt, clampOpen);
    BOOL contentDone = za_spring_step(&_contentSpring, _contentTarget, 300.0, 24.5, dt, false);
    BOOL filterDone  = za_spring_step(&_filterSpring, _filterTarget, 440.0, 34.0, dt, true);
    BOOL selXDone    = za_spring_step(&_selXSpring, _selXTarget, 560.0, 38.0, dt, false);
    BOOL selYDone    = za_spring_step(&_selYSpring, _selYTarget, 560.0, 38.0, dt, false);
    BOOL selADone    = za_spring_step(&_selAlphaSpring, _selAlphaTarget, 500.0, 36.0, dt, true);

    // 1. Apply Open/Close Liquid Glass Bloom + Inner Parallax
    [self applyOpenProgressTransform:_openSpring.pos contentProgress:_contentSpring.pos];

    // 2. Apply Filter Bar Collapse/Expand
    double fp = MAX(0.0, MIN(1.0, _filterSpring.pos));
    CGFloat fh = round(kFilterBarH * (CGFloat)fp);
    self.filterContainer.frame = NSMakeRect(0.0, kHeaderH + kSepH, kWinW, fh);
    self.filterContainer.alphaValue = (CGFloat)fp;
    self.filterContainer.hidden = (fh < 1.0);
    CGFloat resY = kHeaderH + kSepH + fh;
    NSRect targetResFrame = NSMakeRect(0.0, resY, kWinW, kWinH - resY);
    if (!NSEqualRects(self.resultsCanvas.frame, targetResFrame)) {
        self.resultsCanvas.frame = targetResFrame;
        [self updateResultsCanvasFrame];
    }

    // 3. Apply Smooth Liquid Glass Selection Ring Glide
    self.resultsCanvas.animatedSelOrigin = NSMakePoint((CGFloat)_selXSpring.pos, (CGFloat)_selYSpring.pos);
    self.resultsCanvas.hasAnimatedSelOrigin = YES;
    self.resultsCanvas.animatedSelAlpha = (CGFloat)_selAlphaSpring.pos;
    if (!selXDone || !selYDone || !selADone) {
        [self.resultsCanvas setNeedsDisplay:YES];
    }

    // 4. Finish close & stop displayLink + kill caret blink timer (0 wakeups!)
    if (_closing && (openDone || _openSpring.pos <= 0.004)) {
        _closing = NO;
        _animStyle = ZAOpenCloseStyleStandard;
        [self stopDisplayLink];
        [self.launcherWindow makeFirstResponder:nil];
        [self.launcherWindow orderOut:nil];
        [self removeGlobalClickMonitor];
        if (self.onVisibilityChanged) self.onVisibilityChanged(NO);
        [self scheduleIdleMemoryTrim];
        return;
    }

    if (openDone && contentDone && filterDone && selXDone && selYDone && selADone) {
        _animStyle = ZAOpenCloseStyleStandard;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        self.glassView.layer.transform = CATransform3DIdentity;
        if (self.resultsCanvas.layer) {
            self.resultsCanvas.layer.transform = CATransform3DIdentity;
            self.resultsCanvas.layer.opacity = 1.0f;
        }
        [CATransaction commit];
        [self stopDisplayLink];
    }
}

#pragma mark - Show / Hide / Positioning

- (NSScreen *)screenUnderMouse {
    NSPoint mouse = [NSEvent mouseLocation];
    for (NSScreen *sc in NSScreen.screens) {
        if (NSPointInRect(mouse, sc.frame)) return sc;
    }
    return NSScreen.mainScreen ?: NSScreen.screens.firstObject;
}

- (NSRect)glassScreenRect {
    NSRect wf = self.launcherWindow.frame;
    return NSInsetRect(wf, kAnimPadX, kAnimPadY);
}

- (void)positionOnActiveScreen {
    NSScreen *sc = [self screenUnderMouse];
    if (!sc) return;
    NSRect sf = sc.frame;
    NSRect vf = sc.visibleFrame;

    // Exact macOS 27 measured vertical ratio for the 844x580 glass panel: y_top = 236 on 1050pt screen
    CGFloat x = round(sf.origin.x + (sf.size.width - kWinW) * 0.5);
    CGFloat yTopFromScreenTop = round(sf.size.height * 0.225);
    CGFloat yBottom = sf.origin.y + sf.size.height - yTopFromScreenTop - kWinH;
    CGFloat minY = vf.origin.y + 16.0;
    CGFloat maxY = NSMaxY(vf) - kWinH - 12.0;
    if (yBottom < minY) yBottom = minY;
    if (yBottom > maxY) yBottom = maxY;

    self.restingWindowFrame = NSMakeRect(x - kAnimPadX, round(yBottom) - kAnimPadY, kWinW + kAnimPadX * 2.0, kWinH + kAnimPadY * 2.0);
    if (!NSEqualRects(self.launcherWindow.frame, self.restingWindowFrame)) {
        [self.launcherWindow setFrame:self.restingWindowFrame display:NO];
    }
}

- (void)toggle {
    if (self.isVisible) {
        [self dismissAnimated:YES];
    } else {
        [self showWithInitialQuery:nil];
    }
}

- (void)toggleFromDockReopen {
    if (self.isVisible) {
        [self dismissAnimated:YES];
        return;
    }
    // Clicking the ZApps icon on Cove/Dock while ZApps is open first fires mouseDown (which
    // dismisses ZApps via globalClickMonitor) and then mouseUp (which sends Dock reopen ~50-200ms
    // later). Suppress immediate bounce-reopen so Dock click behaves as a clean 1:1 toggle!
    if ((CACurrentMediaTime() - _lastExternalDismissTime) < 0.35) {
        _lastExternalDismissTime = 0.0;
        return;
    }
    [self showWithInitialQuery:nil];
}

- (void)showWithInitialQuery:(nullable NSString *)initialQuery {
    [self ensurePanelBuilt];
    _closing = NO;
    _interactiveGestureActive = NO;
    _animStyle = ZAOpenCloseStyleStandard;
    [self.idleTrimTimer invalidate];
    self.idleTrimTimer = nil;
    [self positionOnActiveScreen];
    [self applyAppearanceColorsForced:NO];
    if (self.categoriesDirty) {
        [self.categoryStrip rebuildWithCore:_core];
        self.categoriesDirty = NO;
    }

    self.selectedCategoryID = ZACategoryAll;
    self.categoryStrip.selectedCategoryID = ZACategoryAll;
    self.searchField.stringValue = initialQuery ?: @"";

    BOOL hasInitQuery = (initialQuery.length > 0);
    _filterSpring = (ZASpringState){hasInitQuery ? 0.0 : 1.0, 0.0};
    _filterTarget = hasInitQuery ? 0.0 : 1.0;

    [self runQueryAndRefreshUI];
    [self.resultsCanvas resetScrollToTop];

    // Frame-0 bloom kick: visible immediately on frame 0 (saves 16-25ms blind latency) while keeping velvety 120fps spring!
    _openSpring = (ZASpringState){0.18, 4.2};
    _openTarget = 1.0;
    _contentSpring = (ZASpringState){0.12, 3.0};
    _contentTarget = 1.0;
    [self applyOpenProgressTransform:_openSpring.pos contentProgress:_contentSpring.pos];

    // Order window front FIRST (instant WindowServer visibility in ~10-18ms!), then activate for typing
    [self.launcherWindow makeKeyAndOrderFront:nil];
    [self.launcherWindow makeFirstResponder:self.searchField];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    [NSApp activateIgnoringOtherApps:YES];
#pragma clang diagnostic pop
    if (hasInitQuery) {
        NSText *editor = [self.launcherWindow fieldEditor:YES forObject:self.searchField];
        editor.selectedRange = NSMakeRange(initialQuery.length, 0);
    }

    [self installGlobalClickMonitor];
    if (self.onVisibilityChanged) self.onVisibilityChanged(YES);
    [self ensureDisplayLinkRunning];
}

- (void)handleTrackpadGestureOutput:(ZAGestureOutput)output {
    if (output.phase == ZAGesturePhaseBegan) {
        [self ensurePanelBuilt];
        _interactiveGestureActive = YES;
        _animStyle = ZAOpenCloseStyleTrackpadPinch;
        _closing = NO;
        [self stopDisplayLink];
        [self.idleTrimTimer invalidate];
        self.idleTrimTimer = nil;

        if (output.is_opening) {
            [self positionOnActiveScreen];
            [self applyAppearanceColorsForced:NO];
            if (self.categoriesDirty) {
                [self.categoryStrip rebuildWithCore:_core];
                self.categoriesDirty = NO;
            }
            self.selectedCategoryID = ZACategoryAll;
            self.categoryStrip.selectedCategoryID = ZACategoryAll;
            self.searchField.stringValue = @"";
            _filterSpring = (ZASpringState){1.0, 0.0};
            _filterTarget = 1.0;
            self.filterContainer.frame = NSMakeRect(0.0, kHeaderH + kSepH, kWinW, kFilterBarH);
            self.filterContainer.alphaValue = 1.0;
            self.filterContainer.hidden = NO;
            CGFloat resY = kHeaderH + kSepH + kFilterBarH;
            self.resultsCanvas.frame = NSMakeRect(0.0, resY, kWinW, kWinH - resY);
            [self runQueryAndRefreshUI];
            [self.resultsCanvas resetScrollToTop];
            [self.launcherWindow orderFrontRegardless];
        }
        _openSpring = (ZASpringState){output.progress, 0.0};
        _contentSpring = (ZASpringState){1.0, 0.0};
        _contentTarget = 1.0;
        [self applyOpenProgressTransform:output.progress contentProgress:1.0];
        return;
    }

    if (output.phase == ZAGesturePhaseChanged) {
        if (!_interactiveGestureActive) return;
        _openSpring.pos = output.progress;
        [self applyOpenProgressTransform:output.progress contentProgress:1.0];
        return;
    }

    if (output.phase == ZAGesturePhaseCommitted || output.phase == ZAGesturePhaseCancelled) {
        _interactiveGestureActive = NO;
        _animStyle = ZAOpenCloseStyleTrackpadPinch;
        BOOL shouldEndOpen = (output.phase == ZAGesturePhaseCommitted) ? output.is_opening : !output.is_opening;

        double clampedVel = MAX(-4.5, MIN(4.5, output.velocity * 0.55));
        _openSpring = (ZASpringState){MAX(0.0, MIN(1.0, output.progress)), clampedVel};
        _contentSpring = (ZASpringState){1.0, 0.0};
        _contentTarget = 1.0;

        if (shouldEndOpen) {
            _closing = NO;
            _openTarget = 1.0;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
            [NSApp activateIgnoringOtherApps:YES];
#pragma clang diagnostic pop
            [self.launcherWindow makeKeyAndOrderFront:nil];
            [self.launcherWindow makeFirstResponder:self.searchField];
            [self installGlobalClickMonitor];
            if (self.onVisibilityChanged) self.onVisibilityChanged(YES);
        } else {
            _closing = YES;
            _openTarget = 0.0;
            [self removeGlobalClickMonitor];
            if (self.onVisibilityChanged) self.onVisibilityChanged(NO);
        }
        [self ensureDisplayLinkRunning];
    }
}

- (void)dismissWithStyle:(ZAOpenCloseStyle)style animated:(BOOL)animated {
    if (!self.panelBuilt || (!self.launcherWindow.isVisible && !_closing)) return;
    _interactiveGestureActive = NO;
    if (!animated) {
        _closing = NO;
        _animStyle = ZAOpenCloseStyleStandard;
        _openSpring = (ZASpringState){0.0, 0.0};
        _openTarget = 0.0;
        [self stopDisplayLink];
        [self.launcherWindow makeFirstResponder:nil];
        [self.launcherWindow orderOut:nil];
        [self removeGlobalClickMonitor];
        if (self.onVisibilityChanged) self.onVisibilityChanged(NO);
        [self scheduleIdleMemoryTrim];
        return;
    }
    _closing = YES;
    _animStyle = style;
    _openTarget = 0.0;
    if (self.onVisibilityChanged) self.onVisibilityChanged(NO);
    [self ensureDisplayLinkRunning];
}

- (void)dismissAnimated:(BOOL)animated {
    [self dismissWithStyle:ZAOpenCloseStyleStandard animated:animated];
}

- (void)prewarmFirstPageIcons {
    if (!_core) return;
    ZAQueryResult res = za_core_query(_core, "", ZACategoryAll, self.showSuggestions);
    NSMutableArray<NSString *> *paths = [NSMutableArray arrayWithCapacity:35];
    for (uint32_t i = 0; i < res.suggested_count; i++) {
        ZAAppRecordView rec;
        if (za_core_get_app(_core, res.suggested_indices[i], &rec) && rec.path && rec.path[0]) {
            [paths addObject:[NSString stringWithUTF8String:rec.path]];
        }
    }
    uint32_t limit = res.item_count < 28 ? res.item_count : 28;
    for (uint32_t i = 0; i < limit; i++) {
        ZAAppRecordView rec;
        if (za_core_get_app(_core, res.item_indices[i], &rec) && rec.path && rec.path[0]) {
            [paths addObject:[NSString stringWithUTF8String:rec.path]];
        }
    }
    [[ZAIconCache sharedCache] prewarmAppPaths:paths];
}

- (NSSet<NSString *> *)firstPagePinnedIconPaths {
    if (!_core) return [NSSet set];
    ZAQueryResult res = za_core_query(_core, "", ZACategoryAll, self.showSuggestions);
    NSMutableSet<NSString *> *pinned = [NSMutableSet setWithCapacity:35];
    for (uint32_t i = 0; i < res.suggested_count; i++) {
        ZAAppRecordView rec;
        if (za_core_get_app(_core, res.suggested_indices[i], &rec) && rec.path && rec.path[0]) {
            [pinned addObject:[NSString stringWithUTF8String:rec.path]];
        }
    }
    uint32_t limit = res.item_count < 28 ? res.item_count : 28;
    for (uint32_t i = 0; i < limit; i++) {
        ZAAppRecordView rec;
        if (za_core_get_app(_core, res.item_indices[i], &rec) && rec.path && rec.path[0]) {
            [pinned addObject:[NSString stringWithUTF8String:rec.path]];
        }
    }
    return pinned;
}

- (void)scheduleIdleMemoryTrim {
    [self.idleTrimTimer invalidate];
    __weak typeof(self) weakSelf = self;
    self.idleTrimTimer = [NSTimer scheduledTimerWithTimeInterval:20.0 repeats:NO block:^(NSTimer * _Nonnull timer) {
        (void)timer;
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || s.isVisible || !s.panelBuilt) return;
        // 1. Keep ONLY the 28 first-page icons warm (~2.6 MB) so reopening renders 100% of icons
        //    on Frame 0 with ZERO placeholder flash, while evicting all scrolled-off icons!
        [[ZAIconCache sharedCache] trimToPinnedPaths:[s firstPagePinnedIconPaths]];
        // 2. Tear down the idle Liquid Glass NSWindow so WindowServer & Metal immediately free
        //    the entire IOSurface + IOAccelerator GPU shader pipeline (~20+ MB reclaimed!)
        s.launcherWindow.delegate = nil;
        [s.launcherWindow orderOut:nil];
        [s.launcherWindow close];
        s.launcherWindow = nil;
        s.animationCanvas = nil;
        s.glassView = nil;
        s.rootContent = nil;
        s.appsGlyphButton = nil;
        s.searchField = nil;
        s.completionPill = nil;
        s.topMatchIconButton = nil;
        s.ellipsisButton = nil;
        s.headerDivider = nil;
        s.filterContainer = nil;
        s.filterScrollView = nil;
        s.categoryStrip = nil;
        s.filterFadeMask = nil;
        s.resultsCanvas = nil;
        s.panelBuilt = NO;
        s.categoriesDirty = YES;
        s.appliedDarkState = -1;
        // 3. Return freed Malloc Small pages straight back to macOS!
        malloc_zone_pressure_relief(NULL, 0);
    }];
}

- (void)installGlobalClickMonitor {
    [self removeGlobalClickMonitor];
    __weak typeof(self) weakSelf = self;
    self.globalClickMonitor = [NSEvent addGlobalMonitorForEventsMatchingMask:(NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown)
                                                                     handler:^(NSEvent *event) {
        (void)event;
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.isVisible || s.inMenuTracking) return;
        NSPoint loc = [NSEvent mouseLocation];
        if (!NSPointInRect(loc, [s glassScreenRect])) {
            s->_lastExternalDismissTime = CACurrentMediaTime();
            [s dismissAnimated:YES];
        }
    }];
}

- (void)removeGlobalClickMonitor {
    if (self.globalClickMonitor) {
        [NSEvent removeMonitor:self.globalClickMonitor];
        self.globalClickMonitor = nil;
    }
}

- (void)windowDidResignKey:(NSNotification *)notification {
    (void)notification;
    if (self.inMenuTracking) return;
    if (self.isVisible) {
        _lastExternalDismissTime = CACurrentMediaTime();
        [self dismissAnimated:YES];
    }
}

#pragma mark - Search Field Delegate & Keyboard Navigation

- (void)controlTextDidChange:(NSNotification *)obj {
    (void)obj;
    [self runQueryAndRefreshUI];
    [self.resultsCanvas resetScrollToTop];
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)commandSelector {
    (void)control;
    (void)textView;

    if (commandSelector == @selector(cancelOperation:)) {
        [self handleEscapeKey];
        return YES;
    }
    if (commandSelector == @selector(insertNewline:)) {
        [self handleReturnKey];
        return YES;
    }
    if (commandSelector == @selector(insertTab:)) {
        [self handleTabAutocomplete];
        return YES;
    }
    if (commandSelector == @selector(moveLeft:)) {
        if (self.resultsCanvas.selectedSlot >= 0 || self.searchField.stringValue.length == 0) {
            [self moveSelectionByDX:-1 dY:0];
            return YES;
        }
        return NO;
    }
    if (commandSelector == @selector(moveRight:)) {
        if (self.resultsCanvas.selectedSlot >= 0 || self.searchField.stringValue.length == 0) {
            [self moveSelectionByDX:1 dY:0];
            return YES;
        }
        return NO;
    }
    if (commandSelector == @selector(moveDown:)) {
        [self moveSelectionByDX:0 dY:1];
        return YES;
    }
    if (commandSelector == @selector(moveUp:)) {
        [self moveSelectionByDX:0 dY:-1];
        return YES;
    }
    return NO;
}

- (BOOL)handlePanelKeyEvent:(NSEvent *)event {
    NSEventModifierFlags mods = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
    NSString *chars = event.charactersIgnoringModifiers.lowercaseString;
    if (mods == NSEventModifierFlagCommand) {
        if ([chars isEqualToString:@"1"]) {
            [self switchViewMode:ZALauncherViewModeGrid];
            return YES;
        }
        if ([chars isEqualToString:@"2"]) {
            [self switchViewMode:ZALauncherViewModeList];
            return YES;
        }
        if ([chars isEqualToString:@"r"]) {
            if (self.onRequestRescan) self.onRequestRescan();
            return YES;
        }
        if ([chars isEqualToString:@","] && self.onRequestOpenSettings) {
            [self dismissAnimated:YES];
            self.onRequestOpenSettings();
            return YES;
        }
        if ([chars isEqualToString:@"q"] && self.onRequestQuit) {
            self.onRequestQuit();
            return YES;
        }
        if ([chars isEqualToString:@"w"]) {
            [self dismissAnimated:YES];
            return YES;
        }
    }
    if (event.keyCode == 53) { // Escape
        [self handleEscapeKey];
        return YES;
    }
    return NO;
}

- (void)handleEscapeKey {
    if (self.searchField.stringValue.length > 0) {
        self.searchField.stringValue = @"";
        [self runQueryAndRefreshUI];
        return;
    }
    if (self.selectedCategoryID != ZACategoryAll) {
        self.selectedCategoryID = ZACategoryAll;
        self.categoryStrip.selectedCategoryID = ZACategoryAll;
        [self.categoryStrip setNeedsDisplay:YES];
        [self runQueryAndRefreshUI];
        return;
    }
    [self dismissAnimated:YES];
}

- (void)handleReturnKey {
    if (self.resultsCanvas.appStoreFallback) {
        [self openAppStoreSearch];
        return;
    }
    NSInteger slot = self.resultsCanvas.selectedSlot;
    if (slot < 0 && [self.resultsCanvas totalSlotCount] > 0) {
        slot = 0;
    }
    if (slot >= 0) {
        [self launchSlot:slot];
    }
}

- (void)handleTabAutocomplete {
    if (self.topMatchAppIndex == UINT32_MAX) return;
    ZAAppRecordView rec;
    if (!za_core_get_app(_core, self.topMatchAppIndex, &rec)) return;
    NSString *name = [NSString stringWithUTF8String:rec.display_name ?: ""];
    if (name.length == 0) return;
    self.searchField.stringValue = name;
    NSText *ed = [self.panel fieldEditor:YES forObject:self.searchField];
    ed.selectedRange = NSMakeRange(name.length, 0);
    [self runQueryAndRefreshUI];
}

- (void)moveSelectionByDX:(NSInteger)dx dY:(NSInteger)dy {
    NSInteger total = [self.resultsCanvas totalSlotCount];
    if (total <= 0 || self.resultsCanvas.appStoreFallback) return;

    NSInteger cur = self.resultsCanvas.selectedSlot;
    if (cur < 0) {
        [self setSelectedSlot:0 snapIfHidden:YES];
        return;
    }

    if (self.viewMode == ZALauncherViewModeList) {
        NSInteger next = cur + (dy != 0 ? dy : dx);
        if (next < 0) next = 0;
        if (next >= total) next = total - 1;
        [self setSelectedSlot:next snapIfHidden:NO];
        return;
    }

    NSInteger s0 = (NSInteger)self.resultsCanvas.suggestedIndices.count;
    NSInteger next = cur;
    if (dx != 0) {
        next = cur + dx;
    } else if (dy != 0) {
        if (cur < s0) {
            // In Section 0 (Suggested single row)
            if (dy > 0 && self.resultsCanvas.itemIndices.count > 0) {
                next = MIN(total - 1, s0 + cur);
            }
        } else {
            NSInteger s1Idx = cur - s0;
            if (dy < 0 && s1Idx < kGridCols && s0 > 0) {
                // Step back up into Section 0 preserving column
                next = MIN(s0 - 1, s1Idx);
            } else {
                next = s0 + s1Idx + dy * kGridCols;
            }
        }
    }

    if (next < 0) next = 0;
    if (next >= total) next = total - 1;
    [self setSelectedSlot:next snapIfHidden:NO];
}

#pragma mark - Actions, Menus & Launching

- (void)handleAppsGlyphClick:(id)sender {
    (void)sender;
    self.searchField.stringValue = @"";
    self.selectedCategoryID = ZACategoryAll;
    self.categoryStrip.selectedCategoryID = ZACategoryAll;
    [self.categoryStrip setNeedsDisplay:YES];
    [self runQueryAndRefreshUI];
    [self.panel makeFirstResponder:self.searchField];
}

- (void)handleTopMatchIconClick:(id)sender {
    (void)sender;
    [self handleReturnKey];
}

- (void)launchSlot:(NSInteger)slot {
    uint32_t appIdx = 0;
    if (![self.resultsCanvas appIndexForSlot:slot outAppIndex:&appIdx]) return;
    ZAAppRecordView rec;
    if (!za_core_get_app(_core, appIdx, &rec)) return;
    NSString *path = [NSString stringWithUTF8String:rec.path ?: ""];
    if (path.length == 0) return;

    za_core_record_launch(_core, appIdx, (int64_t)time(NULL));

    NSURL *appURL = [NSURL fileURLWithPath:path];
    NSWorkspaceOpenConfiguration *cfg = [NSWorkspaceOpenConfiguration configuration];
    cfg.activates = YES;
    [[NSWorkspace sharedWorkspace] openApplicationAtURL:appURL configuration:cfg completionHandler:nil];
    [self dismissWithStyle:ZAOpenCloseStyleLaunchApp animated:YES];
}

- (void)openAppStoreSearch {
    NSString *q = [self.searchField.stringValue stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (q.length == 0) return;
    NSString *encoded = [q stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]] ?: q;
    NSString *urlStr = [NSString stringWithFormat:@"macappstore://ax.search.itunes.apple.com/WebObjects/MZSearch.woa/wa/search?q=%@", encoded];
    NSURL *url = [NSURL URLWithString:urlStr];
    if (url) {
        [[NSWorkspace sharedWorkspace] openURL:url];
    }
    [self dismissWithStyle:ZAOpenCloseStyleLaunchApp animated:YES];
}

- (void)switchViewMode:(ZALauncherViewMode)mode {
    if (self.viewMode == mode) return;
    self.viewMode = mode;
    self.resultsCanvas.viewMode = mode;
    _contentSpring = (ZASpringState){0.62, 1.2};
    _contentTarget = 1.0;
    if (self.resultsCanvas.selectedSlot >= 0) {
        [self setSelectedSlot:self.resultsCanvas.selectedSlot snapIfHidden:YES];
    }
    [self updateResultsCanvasFrame];
    [self ensureDisplayLinkRunning];
}

- (void)showViewOptionsMenuFromView:(NSView *)anchor {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"ViewOptions"];

    NSString *headerTitle = self.preferVietnamese ? @"Xem nội dung dưới dạng" : @"View content as";
    if ([NSMenuItem respondsToSelector:@selector(sectionHeaderWithTitle:)]) {
        [menu addItem:[NSMenuItem sectionHeaderWithTitle:headerTitle]];
    } else {
        NSMenuItem *hdr = [[NSMenuItem alloc] initWithTitle:headerTitle action:nil keyEquivalent:@""];
        hdr.enabled = NO;
        [menu addItem:hdr];
    }

    NSMenuItem *gridItem = [[NSMenuItem alloc] initWithTitle:(self.preferVietnamese ? @"Lưới" : @"Grid")
                                                      action:@selector(menuSelectGrid:)
                                               keyEquivalent:@"1"];
    gridItem.target = self;
    gridItem.state = (self.viewMode == ZALauncherViewModeGrid) ? NSControlStateValueOn : NSControlStateValueOff;
    [menu addItem:gridItem];

    NSMenuItem *listItem = [[NSMenuItem alloc] initWithTitle:(self.preferVietnamese ? @"Danh sách" : @"List")
                                                      action:@selector(menuSelectList:)
                                               keyEquivalent:@"2"];
    listItem.target = self;
    listItem.state = (self.viewMode == ZALauncherViewModeList) ? NSControlStateValueOn : NSControlStateValueOff;
    [menu addItem:listItem];

    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *sugItem = [[NSMenuItem alloc] initWithTitle:(self.preferVietnamese ? @"Hiển thị gợi ý" : @"Show Suggestions")
                                                     action:@selector(menuToggleSuggestions:)
                                              keyEquivalent:@""];
    sugItem.target = self;
    sugItem.state = self.showSuggestions ? NSControlStateValueOn : NSControlStateValueOff;
    [menu addItem:sugItem];

    NSMenuItem *pinchItem = [[NSMenuItem alloc] initWithTitle:(self.preferVietnamese ? @"Cử chỉ cụm Trackpad (4–5 ngón)" : @"Trackpad Pinch Gesture (4–5 fingers)")
                                                       action:@selector(menuToggleTrackpadPinch:)
                                                keyEquivalent:@""];
    pinchItem.target = self;
    pinchItem.state = self.trackpadPinchEnabled ? NSControlStateValueOn : NSControlStateValueOff;
    [menu addItem:pinchItem];

    NSMenuItem *refreshItem = [[NSMenuItem alloc] initWithTitle:(self.preferVietnamese ? @"Làm mới danh sách" : @"Refresh Applications")
                                                         action:@selector(menuRescan:)
                                                  keyEquivalent:@"r"];
    refreshItem.target = self;
    [menu addItem:refreshItem];

    if (self.onRequestOpenSettings || self.onRequestQuit) {
        [menu addItem:[NSMenuItem separatorItem]];
    }

    if (self.onRequestOpenSettings) {
        NSMenuItem *settingsItem = [[NSMenuItem alloc] initWithTitle:(self.preferVietnamese ? @"Cài đặt Cove…" : @"Cove Settings…")
                                                              action:@selector(menuOpenSettings:)
                                                       keyEquivalent:@","];
        settingsItem.target = self;
        [menu addItem:settingsItem];
    }

    if (self.onRequestQuit) {
        NSMenuItem *quitItem = [[NSMenuItem alloc] initWithTitle:(self.preferVietnamese ? @"Thoát ZApps" : @"Quit ZApps")
                                                          action:@selector(menuQuit:)
                                                   keyEquivalent:@"q"];
        quitItem.target = self;
        [menu addItem:quitItem];
    }

    self.inMenuTracking = YES;
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0.0, anchor.bounds.size.height + 4.0) inView:anchor];
    self.inMenuTracking = NO;
}

- (void)menuSelectGrid:(id)sender { (void)sender; [self switchViewMode:ZALauncherViewModeGrid]; }
- (void)menuSelectList:(id)sender { (void)sender; [self switchViewMode:ZALauncherViewModeList]; }
- (void)menuToggleSuggestions:(id)sender {
    (void)sender;
    self.showSuggestions = !self.showSuggestions;
    [self runQueryAndRefreshUI];
}
- (void)menuToggleTrackpadPinch:(id)sender {
    (void)sender;
    self.trackpadPinchEnabled = !self.trackpadPinchEnabled;
    if (self.onTrackpadPinchToggled) self.onTrackpadPinchToggled(self.trackpadPinchEnabled);
}
- (void)menuRescan:(id)sender { (void)sender; if (self.onRequestRescan) self.onRequestRescan(); }
- (void)menuOpenSettings:(id)sender {
    (void)sender;
    [self dismissAnimated:YES];
    if (self.onRequestOpenSettings) self.onRequestOpenSettings();
}
- (void)menuQuit:(id)sender { (void)sender; if (self.onRequestQuit) self.onRequestQuit(); }

- (void)showAppContextMenuForSlot:(NSInteger)slot withEvent:(NSEvent *)event {
    uint32_t appIdx = 0;
    if (![self.resultsCanvas appIndexForSlot:slot outAppIndex:&appIdx]) return;
    ZAAppRecordView rec;
    if (!za_core_get_app(_core, appIdx, &rec)) return;
    NSString *path = [NSString stringWithUTF8String:rec.path ?: ""];
    if (path.length == 0) return;

    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"AppContext"];

    NSMenuItem *openItem = [[NSMenuItem alloc] initWithTitle:(self.preferVietnamese ? @"Mở" : @"Open")
                                                      action:@selector(contextOpenApp:)
                                               keyEquivalent:@""];
    openItem.target = self;
    openItem.representedObject = @(slot);
    [menu addItem:openItem];

    NSMenuItem *revealItem = [[NSMenuItem alloc] initWithTitle:(self.preferVietnamese ? @"Hiển thị trong Finder" : @"Show in Finder")
                                                        action:@selector(contextRevealInFinder:)
                                                 keyEquivalent:@""];
    revealItem.target = self;
    revealItem.representedObject = path;
    [menu addItem:revealItem];

    NSMenuItem *copyPathItem = [[NSMenuItem alloc] initWithTitle:(self.preferVietnamese ? @"Sao chép đường dẫn" : @"Copy Path")
                                                          action:@selector(contextCopyPath:)
                                                   keyEquivalent:@""];
    copyPathItem.target = self;
    copyPathItem.representedObject = path;
    [menu addItem:copyPathItem];

    self.inMenuTracking = YES;
    [NSMenu popUpContextMenu:menu withEvent:event forView:self.resultsCanvas];
    self.inMenuTracking = NO;
}

- (void)contextOpenApp:(NSMenuItem *)sender {
    NSInteger slot = [sender.representedObject integerValue];
    [self launchSlot:slot];
}

- (void)contextRevealInFinder:(NSMenuItem *)sender {
    NSString *path = sender.representedObject;
    if (![path isKindOfClass:[NSString class]] || path.length == 0) return;
    [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:@[[NSURL fileURLWithPath:path]]];
    [self dismissAnimated:YES];
}

- (void)contextCopyPath:(NSMenuItem *)sender {
    NSString *path = sender.representedObject;
    if (![path isKindOfClass:[NSString class]] || path.length == 0) return;
    NSPasteboard *pb = [NSPasteboard generalPasteboard];
    [pb clearContents];
    [pb setString:path forType:NSPasteboardTypeString];
}

@end
