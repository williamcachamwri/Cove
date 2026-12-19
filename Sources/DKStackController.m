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


@end
