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

