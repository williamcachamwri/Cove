#import "DKStackController.h"
#import "DKGeometry.h"
#import "DKActions.h"
#import "DKGlassFloorView.h"
#import <QuartzCore/QuartzCore.h>

#pragma mark - Fan Item Button View

@interface DKFanRowView : NSView
@property (nonatomic, strong) NSURL *fileURL;
@property (nonatomic, assign) BOOL isOpenInFinder;
@property (nonatomic, strong) NSImageView *iconView;
@property (nonatomic, strong) DKGlassFloorView *pillBg;
@property (nonatomic, strong) NSTextField *labelField;
@property (nonatomic, copy, nullable) void (^onClick)(NSURL *url, BOOL openInFinder);
@end

@implementation DKFanRowView

- (instancetype)initWithURL:(NSURL *)url
                      title:(NSString *)title
                       icon:(NSImage *)icon
                   iconSize:(CGFloat)iconSize
               labelOnLeft:(BOOL)labelOnLeft
             isOpenInFinder:(BOOL)isOpenInFinder {
    CGFloat pillW = 190.0;
    CGFloat pillH = 24.0;
    CGFloat gap = 10.0;
    CGFloat totalW = iconSize + gap + pillW;
    CGFloat totalH = MAX(iconSize, pillH);

    self = [super initWithFrame:NSMakeRect(0, 0, totalW, totalH)];
    if (self) {
        _fileURL = url;
        _isOpenInFinder = isOpenInFinder;
        self.wantsLayer = YES;

        CGFloat iconX = labelOnLeft ? (pillW + gap) : 0.0;
        CGFloat pillX = labelOnLeft ? 0.0 : (iconSize + gap);

        _iconView = [[NSImageView alloc] initWithFrame:NSMakeRect(iconX, (totalH - iconSize) * 0.5, iconSize, iconSize)];
        _iconView.image = icon;
        _iconView.imageScaling = NSImageScaleProportionallyUpOrDown;
        [self addSubview:_iconView];

        NSSize sz = [title sizeWithAttributes:@{ NSFontAttributeName: [NSFont systemFontOfSize:13.0 weight:NSFontWeightMedium] }];
        CGFloat fitW = MIN(pillW, ceil(sz.width) + 22.0);
        CGFloat actualPillX = labelOnLeft ? (pillW - fitW) : pillX;

        _pillBg = [[DKGlassFloorView alloc] initWithFrame:NSMakeRect(actualPillX, (totalH - pillH) * 0.5, fitW, pillH)];
        _pillBg.glassStyle = DKGlassStyleTooltipPill;
        _pillBg.cornerRadius = pillH * 0.5;
        [self addSubview:_pillBg];

        _labelField = [NSTextField labelWithString:title];
        _labelField.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightRegular];
        _labelField.textColor = NSColor.labelColor;
        _labelField.alignment = NSTextAlignmentCenter;
        _labelField.lineBreakMode = NSLineBreakByTruncatingMiddle;
        _labelField.frame = NSMakeRect(actualPillX + 10.0, (totalH - 17.0) * 0.5, fitW - 20.0, 17.0);
        [self addSubview:_labelField positioned:NSWindowAbove relativeTo:_pillBg];

        NSTrackingArea *ta = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                          options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                            owner:self
                                                         userInfo:nil];
        [self addTrackingArea:ta];
    }
    return self;
}

- (void)mouseEntered:(NSEvent *)event {
    (void)event;
    self.iconView.layer.opacity = 1.0f;
    self.pillBg.layer.borderColor = [NSColor controlAccentColor].CGColor;
    self.pillBg.layer.borderWidth = 1.25;
}

- (void)mouseExited:(NSEvent *)event {
    (void)event;
    self.pillBg.layer.borderWidth = 0.0;
}

- (void)mouseDown:(NSEvent *)event {
    (void)event;
    if (self.onClick) {
        self.onClick(self.fileURL, self.isOpenInFinder);
    }
}

@end

#pragma mark - Grid Cell View

@interface DKGridCellView : NSView
@property (nonatomic, strong) NSURL *fileURL;
@property (nonatomic, assign) BOOL isDirectory;
@property (nonatomic, strong) NSView *hoverBg;
@property (nonatomic, strong) NSImageView *iconView;
@property (nonatomic, strong) NSTextField *nameField;
@property (nonatomic, copy, nullable) void (^onSelect)(NSURL *url, BOOL isDir);
@end

@implementation DKGridCellView

- (instancetype)initWithFrame:(NSRect)frame url:(NSURL *)url iconSize:(CGFloat)iconSize {
    self = [super initWithFrame:frame];
    if (self) {
        _fileURL = url;
        NSNumber *isDirNum = nil;
        [url getResourceValue:&isDirNum forKey:NSURLIsDirectoryKey error:nil];
        _isDirectory = isDirNum.boolValue && ![url.pathExtension.lowercaseString isEqualToString:@"app"];

        self.wantsLayer = YES;

        _hoverBg = [[NSView alloc] initWithFrame:NSInsetRect(self.bounds, 4, 4)];
        _hoverBg.wantsLayer = YES;
        _hoverBg.layer.cornerRadius = 10.0;
        _hoverBg.layer.backgroundColor = NSColor.clearColor.CGColor;
        [self addSubview:_hoverBg];

        CGFloat icSz = MIN(iconSize, MIN(frame.size.width - 16.0, frame.size.height - 28.0));
        _iconView = [[NSImageView alloc] initWithFrame:NSMakeRect((frame.size.width - icSz) * 0.5, frame.size.height - icSz - 6.0, icSz, icSz)];
        _iconView.image = [NSWorkspace.sharedWorkspace iconForFile:url.path];
        _iconView.imageScaling = NSImageScaleProportionallyUpOrDown;
        [self addSubview:_iconView];

        _nameField = [NSTextField labelWithString:url.lastPathComponent ?: @""];
        _nameField.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightRegular];
        _nameField.textColor = NSColor.labelColor;
        _nameField.alignment = NSTextAlignmentCenter;
        _nameField.lineBreakMode = NSLineBreakByTruncatingMiddle;
        _nameField.maximumNumberOfLines = 1;
        _nameField.frame = NSMakeRect(4, 4, frame.size.width - 8, 16);
        [self addSubview:_nameField];

        NSTrackingArea *ta = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                          options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                            owner:self
                                                         userInfo:nil];
        [self addTrackingArea:ta];
    }
    return self;
}

- (void)mouseEntered:(NSEvent *)event {
    (void)event;
    self.hoverBg.layer.backgroundColor = [NSColor.labelColor colorWithAlphaComponent:0.12].CGColor;
}

- (void)mouseExited:(NSEvent *)event {
    (void)event;
    self.hoverBg.layer.backgroundColor = NSColor.clearColor.CGColor;
}

- (void)mouseDown:(NSEvent *)event {
    (void)event;
    if (self.onSelect) {
        self.onSelect(self.fileURL, self.isDirectory);
    }
}

@end

#pragma mark - DKStackController

@interface DKStackController ()
@property (nonatomic, assign, readwrite) BOOL expanded;
@property (nonatomic, weak, readwrite, nullable) DKTile *activeTile;
@property (nonatomic, strong, nullable) NSPanel *panel;
@property (nonatomic, strong, nullable) id globalClickMonitor;
@property (nonatomic, strong, nullable) id localKeyMonitor;
@property (nonatomic, strong) NSMutableArray<NSString *> *drillStack;
@property (nonatomic, assign) NSRect anchorRect;
@property (nonatomic, assign) DKOrientation orientation;
@property (nonatomic, strong, nullable) NSScreen *screen;
@end

@implementation DKStackController

- (instancetype)init {
    self = [super init];
    if (self) {
        _drillStack = [NSMutableArray array];
    }
    return self;
}

- (void)dealloc {
    [self dismiss];
}

- (void)dismiss {
    BOOL wasExpanded = self.expanded;
    if (self.globalClickMonitor) {
        [NSEvent removeMonitor:self.globalClickMonitor];
        self.globalClickMonitor = nil;
    }
    if (self.localKeyMonitor) {
        [NSEvent removeMonitor:self.localKeyMonitor];
        self.localKeyMonitor = nil;
    }
    [self.panel orderOut:nil];
    self.panel = nil;
    [self.drillStack removeAllObjects];
    self.activeTile = nil;
    self.expanded = NO;
    if (wasExpanded && self.onDismiss) {
        self.onDismiss();
    }
}

- (void)installDismissMonitors {
    __weak typeof(self) weakSelf = self;
    self.globalClickMonitor = [NSEvent addGlobalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown
                                                                     handler:^(NSEvent *event) {
        (void)event;
        [weakSelf dismiss];
    }];
    self.localKeyMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown
                                                                 handler:^NSEvent * _Nullable(NSEvent *event) {
        if (event.keyCode == 53) { // Escape
            [weakSelf dismiss];
            return nil;
        }
        return event;
    }];
}

- (void)toggleStackForTile:(DKTile *)tile
          anchorScreenRect:(NSRect)tileScreenRect
               orientation:(DKOrientation)orientation
                    screen:(NSScreen *)screen {
    if (self.expanded && self.activeTile == tile) {
        [self dismiss];
        return;
    }
    [self dismiss];
    if (!tile || tile.path.length == 0) return;

    self.activeTile = tile;
    self.anchorRect = tileScreenRect;
    self.orientation = orientation;
    self.screen = screen;
    [self.drillStack removeAllObjects];
    [self.drillStack addObject:tile.path];

    NSArray<NSURL *> *contents = [DKActions sortedContentsOfFolderAtPath:tile.path sortBy:tile.sortBy];
    DKStackShowAs effectiveMode = tile.showAs;
    if (effectiveMode == DKStackShowAsAutomatic) {
        if (orientation == DKOrientationBottom && contents.count > 0 && contents.count <= 9) {
            effectiveMode = DKStackShowAsFan;
        } else {
            effectiveMode = DKStackShowAsGrid;
        }
    }

    if (effectiveMode == DKStackShowAsList) {
        [self showListMenuForPath:tile.path sortBy:tile.sortBy anchorRect:tileScreenRect];
    } else if (effectiveMode == DKStackShowAsFan && orientation == DKOrientationBottom) {
        [self showFanPanelForPath:tile.path contents:contents anchorRect:tileScreenRect screen:screen];
    } else {
        [self showGridPanelForPath:tile.path contents:contents anchorRect:tileScreenRect orientation:orientation screen:screen];
    }
}

#pragma mark - List Mode (Cascading NSMenu)

- (NSMenu *)buildMenuForFolder:(NSString *)path sortBy:(DKStackSortBy)sortBy depth:(NSInteger)depth {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:path.lastPathComponent];
    NSArray<NSURL *> *items = [DKActions sortedContentsOfFolderAtPath:path sortBy:sortBy];

    NSUInteger limit = MIN((NSUInteger)60, items.count);
    for (NSUInteger i = 0; i < limit; ++i) {
        NSURL *url = items[i];
        NSMenuItem *it = [[NSMenuItem alloc] initWithTitle:url.lastPathComponent
                                                    action:@selector(openMenuItemURL:)
                                             keyEquivalent:@""];
        it.target = self;
        it.representedObject = url;
        NSImage *ic = [NSWorkspace.sharedWorkspace iconForFile:url.path];
        ic.size = NSMakeSize(16, 16);
        it.image = ic;

        NSNumber *isDir = nil;
        [url getResourceValue:&isDir forKey:NSURLIsDirectoryKey error:nil];
        if (isDir.boolValue && ![url.pathExtension.lowercaseString isEqualToString:@"app"] && depth < 3) {
            it.submenu = [self buildMenuForFolder:url.path sortBy:sortBy depth:depth + 1];
        }
        [menu addItem:it];
    }
    if (items.count == 0) {
        NSMenuItem *empty = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Empty Folder", nil) action:nil keyEquivalent:@""];
        empty.enabled = NO;
        [menu addItem:empty];
    }
    [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *openFinder = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Open in Finder", nil)
                                                        action:@selector(openMenuItemURL:)
                                                 keyEquivalent:@""];
    openFinder.target = self;
    openFinder.representedObject = [NSURL fileURLWithPath:path];
    [menu addItem:openFinder];
    return menu;
}

- (void)openMenuItemURL:(NSMenuItem *)sender {
    NSURL *url = sender.representedObject;
    if ([url isKindOfClass:[NSURL class]]) {
        [NSWorkspace.sharedWorkspace openURL:url];
    }
}

- (void)showListMenuForPath:(NSString *)path sortBy:(DKStackSortBy)sortBy anchorRect:(NSRect)anchorRect {
    NSMenu *menu = [self buildMenuForFolder:path sortBy:sortBy depth:0];
    NSPoint pt = NSMakePoint(NSMinX(anchorRect), NSMaxY(anchorRect) + 8.0);
    [menu popUpMenuPositioningItem:nil atLocation:pt inView:nil];
}

#pragma mark - Fan Mode (Exact R=3000pt Circular Arc from 0x100072230)

- (void)showFanPanelForPath:(NSString *)path
                   contents:(NSArray<NSURL *> *)contents
                 anchorRect:(NSRect)anchorRect
                     screen:(NSScreen *)screen {
    NSRect vf = screen.visibleFrame;
    double availH = MAX(180.0, NSMaxY(vf) - NSMaxY(anchorRect) - 36.0);
    double iconSize = 56.0;
    double spacing = 12.0;

    // Curve left if tile is on right half of screen, else curve right
    BOOL curveRight = (NSMidX(anchorRect) < NSMidX(vf));
    BOOL labelOnLeft = !curveRight;

    DKFanItemLayout layouts[12];
    size_t maxItems = MIN((size_t)10, contents.count);
    size_t showCount = DKStackFanComputeLayout(maxItems + 1, availH, iconSize, spacing, curveRight, layouts, 12);
    if (showCount == 0) {
        [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:path]];
        return;
    }

    size_t fileSlots = (showCount > 1) ? MIN(contents.count, showCount - 1) : 0;
    size_t totalRows = fileSlots + 1; // + "Open in Finder" at top of arc

    CGFloat rowW = iconSize + 10.0 + 190.0;
    CGFloat maxArcDX = 0.0;
    for (size_t i = 0; i < totalRows; ++i) {
        maxArcDX = MAX(maxArcDX, fabs(layouts[i].centerX));
    }
    CGFloat panelW = ceil(rowW + maxArcDX + 48.0);
    CGFloat panelH = ceil(layouts[totalRows - 1].centerY + iconSize + 24.0);

    CGFloat anchorIconOffsetX = labelOnLeft ? (panelW - iconSize * 0.5 - 24.0) : (iconSize * 0.5 + 24.0);
    CGFloat panelX = round(NSMidX(anchorRect) - anchorIconOffsetX);
    if (panelX < vf.origin.x + 8.0) panelX = vf.origin.x + 8.0;
    if (panelX + panelW > NSMaxX(vf) - 8.0) panelX = NSMaxX(vf) - 8.0 - panelW;
    CGFloat panelY = round(NSMaxY(anchorRect) + 8.0);

    NSPanel *p = [[NSPanel alloc] initWithContentRect:NSMakeRect(panelX, panelY, panelW, panelH)
                                            styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                              backing:NSBackingStoreBuffered
                                                defer:NO];
    p.opaque = NO;
    p.backgroundColor = NSColor.clearColor;
    p.hasShadow = NO;
    p.level = kCGDockWindowLevel + 3;
    p.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorTransient;

    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, panelW, panelH)];
    root.wantsLayer = YES;
    p.contentView = root;

    BOOL reduceMotion = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    __weak typeof(self) weakSelf = self;

    for (size_t i = 0; i < totalRows; ++i) {
        BOOL isFinderRow = (i == totalRows - 1);
        NSURL *u = isFinderRow ? [NSURL fileURLWithPath:path] : contents[i];
        NSString *title = isFinderRow
            ? (contents.count > fileSlots
               ? [NSString stringWithFormat:NSLocalizedString(@"%lu more in Finder…", nil), (unsigned long)(contents.count - fileSlots)]
               : NSLocalizedString(@"Open in Finder", nil))
            : u.lastPathComponent;
        NSImage *icon = isFinderRow
            ? ([NSImage imageWithSystemSymbolName:@"folder.fill" accessibilityDescription:@"Finder"] ?: [NSWorkspace.sharedWorkspace iconForFile:path])
            : [NSWorkspace.sharedWorkspace iconForFile:u.path];

        DKFanRowView *row = [[DKFanRowView alloc] initWithURL:u title:title icon:icon iconSize:iconSize labelOnLeft:labelOnLeft isOpenInFinder:isFinderRow];
        row.onClick = ^(NSURL *clickedURL, BOOL openInFinder) {
            (void)openInFinder;
            [weakSelf dismiss];
            [NSWorkspace.sharedWorkspace openURL:clickedURL];
        };

        CGFloat baseX = labelOnLeft ? (panelW - row.frame.size.width - 20.0) : 20.0;
        CGFloat x = baseX + layouts[i].centerX;
        CGFloat y = layouts[i].centerY - iconSize * 0.5 + 8.0;
        row.frame = NSMakeRect(round(x), round(y), row.frame.size.width, row.frame.size.height);

        // Apply exact Apple R=3000 arc Z-rotation to the icon layer (0x1000722b4)
        row.iconView.wantsLayer = YES;
        row.iconView.layer.anchorPoint = CGPointMake(0.5, 0.5);
        row.iconView.layer.position = CGPointMake(NSMidX(row.iconView.frame), NSMidY(row.iconView.frame));
        row.iconView.layer.transform = CATransform3DMakeRotation(layouts[i].angleRad, 0, 0, 1);

        [root addSubview:row];

        if (!reduceMotion) {
            CABasicAnimation *posAnim = [CABasicAnimation animationWithKeyPath:@"position.y"];
            posAnim.fromValue = @(0.0);
            posAnim.toValue = @(row.layer.position.y);
            posAnim.duration = 0.22;
            posAnim.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
            [row.layer addAnimation:posAnim forKey:@"dkFanOut"];

            CABasicAnimation *opAnim = [CABasicAnimation animationWithKeyPath:@"opacity"];
            opAnim.fromValue = @0.0;
            opAnim.toValue = @1.0;
            opAnim.duration = 0.18;
            [row.layer addAnimation:opAnim forKey:@"dkFanFade"];
        }
    }

    self.panel = p;
    self.expanded = YES;
    [p orderFrontRegardless];
    [self installDismissMonitors];
}

#pragma mark - Grid Mode (Exact DOCKStackGridLayer._sizeForStage: + Subfolder Drill-Down)

- (void)showGridPanelForPath:(NSString *)path
                    contents:(NSArray<NSURL *> *)contents
                  anchorRect:(NSRect)anchorRect
                 orientation:(DKOrientation)orientation
                      screen:(NSScreen *)screen {
    NSRect vf = screen.visibleFrame;
    double maxStageW = MIN(760.0, vf.size.width * 0.72);
    double maxStageH = MIN(520.0, vf.size.height * 0.65);

    DKGridLayoutMetrics gm = DKStackGridComputeLayout(MAX((size_t)1, contents.count), maxStageW, maxStageH, 1); // 96pt icons + 28pt padding
    CGFloat headerH = 38.0;
    CGFloat footerH = 34.0;
    CGFloat pad = 16.0;

    CGFloat contentW = MAX(280.0, gm.gridWidth);
    CGFloat visibleGridH = MIN(maxStageH, gm.gridHeight);
    CGFloat panelW = ceil(contentW + 2.0 * pad);
    CGFloat panelH = ceil(visibleGridH + headerH + footerH + 2.0 * pad);

    CGFloat x = 0.0, y = 0.0;
    if (orientation == DKOrientationBottom) {
        x = round(NSMidX(anchorRect) - panelW * 0.5);
        y = round(NSMaxY(anchorRect) + 12.0);
    } else if (orientation == DKOrientationLeft) {
        x = round(NSMaxX(anchorRect) + 12.0);
        y = round(NSMidY(anchorRect) - panelH * 0.5);
    } else {
        x = round(NSMinX(anchorRect) - 12.0 - panelW);
        y = round(NSMidY(anchorRect) - panelH * 0.5);
    }

    if (x < vf.origin.x + 12.0) x = vf.origin.x + 12.0;
    if (x + panelW > NSMaxX(vf) - 12.0) x = NSMaxX(vf) - 12.0 - panelW;
    if (y < vf.origin.y + 12.0) y = vf.origin.y + 12.0;
    if (y + panelH > NSMaxY(vf) - 12.0) y = NSMaxY(vf) - 12.0 - panelH;

    NSPanel *p = [[NSPanel alloc] initWithContentRect:NSMakeRect(x, y, panelW, panelH)
                                            styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                              backing:NSBackingStoreBuffered
                                                defer:NO];
    p.opaque = NO;
    p.backgroundColor = NSColor.clearColor;
    p.hasShadow = YES;
    p.level = kCGDockWindowLevel + 3;
    p.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorTransient;

    NSView *root = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, panelW, panelH)];
    root.wantsLayer = YES;
    p.contentView = root;

    DKGlassFloorView *glass = [[DKGlassFloorView alloc] initWithFrame:root.bounds];
    glass.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    glass.glassStyle = DKGlassStyleTooltipPill;
    glass.cornerRadius = 22.0;
    [root addSubview:glass];

    // Header: folder title + Go-Back button when drilled into subfolder (DOCKStackGoBackButtonLayer)
    if (self.drillStack.count > 1) {
        NSButton *backBtn = [NSButton buttonWithTitle:@"←" target:self action:@selector(drillBackClicked:)];
        backBtn.bezelStyle = NSBezelStyleRecessed;
        backBtn.frame = NSMakeRect(pad, panelH - headerH - 4.0, 34, 24);
        [root addSubview:backBtn];
    }

    NSTextField *titleFld = [NSTextField labelWithString:path.lastPathComponent ?: @""];
    titleFld.font = [NSFont systemFontOfSize:14.0 weight:NSFontWeightSemibold];
    titleFld.textColor = NSColor.labelColor;
    titleFld.alignment = NSTextAlignmentCenter;
    titleFld.frame = NSMakeRect(pad + 40.0, panelH - headerH - 2.0, panelW - 2.0 * (pad + 40.0), 22.0);
    [root addSubview:titleFld];

    // Scrollable grid document
    int cols = MAX(1, gm.columns);
    int totalRows = (int)ceil((double)MAX((size_t)1, contents.count) / (double)cols);
    CGFloat docH = MAX(visibleGridH, totalRows * gm.cellSize);

    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(pad, footerH + pad * 0.5, contentW, visibleGridH)];
    scroll.drawsBackground = NO;
    scroll.hasVerticalScroller = (docH > visibleGridH + 1.0);
    scroll.autohidesScrollers = YES;

    NSView *doc = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, contentW, docH)];
    __weak typeof(self) weakSelf = self;
    for (NSUInteger i = 0; i < contents.count; ++i) {
        int col = (int)(i % (NSUInteger)cols);
        int row = (int)(i / (NSUInteger)cols);
        CGFloat cx = col * gm.cellSize;
        CGFloat cy = docH - (row + 1) * gm.cellSize;
        DKGridCellView *cell = [[DKGridCellView alloc] initWithFrame:NSMakeRect(cx, cy, gm.cellSize, gm.cellSize)
                                                                 url:contents[i]
                                                            iconSize:gm.iconSize];
        cell.onSelect = ^(NSURL *url, BOOL isDir) {
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            if (isDir) {
                [s drillIntoFolderPath:url.path];
            } else {
                [s dismiss];
                [NSWorkspace.sharedWorkspace openURL:url];
            }
        };
        [doc addSubview:cell];
    }
    scroll.documentView = doc;
    // Scroll to top of grid
    [doc scrollPoint:NSMakePoint(0, docH)];
    [root addSubview:scroll];

    // Footer: Open in Finder button
    NSButton *openBtn = [NSButton buttonWithTitle:NSLocalizedString(@"Open in Finder", nil)
                                           target:self
                                           action:@selector(openCurrentGridFolder:)];
    openBtn.bezelStyle = NSBezelStyleInline;
    openBtn.frame = NSMakeRect((panelW - 140.0) * 0.5, 10.0, 140.0, 22.0);
    [root addSubview:openBtn];

    self.panel = p;
    self.expanded = YES;
    [p orderFrontRegardless];
    [self installDismissMonitors];
}

- (void)drillIntoFolderPath:(NSString *)subPath {
    if (!self.activeTile || subPath.length == 0) return;
    [self.drillStack addObject:subPath];
    [self.panel orderOut:nil];
    self.panel = nil;
    NSArray<NSURL *> *contents = [DKActions sortedContentsOfFolderAtPath:subPath sortBy:self.activeTile.sortBy];
    [self showGridPanelForPath:subPath contents:contents anchorRect:self.anchorRect orientation:self.orientation screen:self.screen];
}

- (void)drillBackClicked:(id)sender {
    (void)sender;
    if (self.drillStack.count <= 1 || !self.activeTile) return;
    [self.drillStack removeLastObject];
    NSString *prev = self.drillStack.lastObject;
    [self.panel orderOut:nil];
    self.panel = nil;
    NSArray<NSURL *> *contents = [DKActions sortedContentsOfFolderAtPath:prev sortBy:self.activeTile.sortBy];
    [self showGridPanelForPath:prev contents:contents anchorRect:self.anchorRect orientation:self.orientation screen:self.screen];
}

- (void)openCurrentGridFolder:(id)sender {
    (void)sender;
    NSString *path = self.drillStack.lastObject;
    [self dismiss];
    if (path.length > 0) {
        [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:path]];
    }
}

@end
