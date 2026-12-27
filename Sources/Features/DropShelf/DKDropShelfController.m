#import "DKDropShelfController.h"
#import "DKGlassFloorView.h"
#import <CoreImage/CoreImage.h>
#import <PDFKit/PDFKit.h>
#import <Quartz/Quartz.h>
#import <QuickLookThumbnailing/QuickLookThumbnailing.h>
#import <QuartzCore/QuartzCore.h>
#import <Vision/Vision.h>

static NSImage *DKDropShelfRenderedThumbnail(NSURL *url, NSImage * _Nullable rawThumb) {
    NSImage *src = rawThumb ?: [NSWorkspace.sharedWorkspace iconForFile:url.path];
    return src;
}

static void DKDropShelfFetchQuickLookThumbnail(NSURL *url, CGFloat ptSize, void (^completion)(NSImage * _Nullable image)) {
    if (!url || !completion) return;
    CGFloat scale = NSScreen.mainScreen.backingScaleFactor ?: 2.0;
    QLThumbnailGenerationRequest *req = [[QLThumbnailGenerationRequest alloc]
        initWithFileAtURL:url
                     size:CGSizeMake(ptSize, ptSize)
                    scale:scale
      representationTypes:QLThumbnailGenerationRequestRepresentationTypeAll];
    req.iconMode = YES;
    [QLThumbnailGenerator.sharedGenerator generateBestRepresentationForRequest:req
                                                             completionHandler:^(QLThumbnailRepresentation * _Nullable rep, NSError * _Nullable error) {
        (void)error;
        NSImage *img = rep ? rep.NSImage : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(img);
        });
    }];
}

#pragma mark - Draggable Shelf Item Chip

@interface DKShelfItemView : NSView <NSDraggingSource>
@property (nonatomic, strong) NSURL *fileURL;
@property (nonatomic, assign) BOOL dark;
@property (nonatomic, strong) NSView *hoverBg;
@property (nonatomic, strong) NSImageView *thumbView;
@property (nonatomic, strong) NSTextField *nameField;
@property (nonatomic, strong) NSButton *removeButton;
@property (nonatomic, assign) NSPoint mouseDownPt;
@property (nonatomic, assign) BOOL dragStarted;
@property (nonatomic, assign) BOOL selected;
@property (nonatomic, copy, nullable) void (^onHover)(NSURL * _Nullable url, BOOL entering);
@property (nonatomic, copy, nullable) void (^onSelect)(NSURL *url, NSEventModifierFlags mods);
@property (nonatomic, copy, nullable) NSMenu * _Nullable (^onContextMenu)(NSURL *url);
@property (nonatomic, copy, nullable) void (^onRemove)(NSURL *url);
@property (nonatomic, copy, nullable) void (^onDragBegan)(void);
@property (nonatomic, copy, nullable) void (^onDragEnded)(NSURL *url, BOOL succeeded);
@end

@implementation DKShelfItemView

static const CGFloat kDKShelfChipW = 86.0;
static const CGFloat kDKShelfChipH = 84.0;

- (instancetype)initWithURL:(NSURL *)url dark:(BOOL)dark {
    self = [super initWithFrame:NSMakeRect(0, 0, kDKShelfChipW, kDKShelfChipH)];
    if (self) {
        _fileURL = url;
        _dark = dark;
        self.wantsLayer = YES;

        _hoverBg = [[NSView alloc] initWithFrame:NSInsetRect(self.bounds, 2.0, 2.0)];
        _hoverBg.wantsLayer = YES;
        _hoverBg.layer.cornerRadius = 11.0;
        _hoverBg.layer.cornerCurve = kCACornerCurveContinuous;
        _hoverBg.layer.backgroundColor = NSColor.clearColor.CGColor;
        [self addSubview:_hoverBg];

        _thumbView = [[NSImageView alloc] initWithFrame:NSMakeRect((kDKShelfChipW - 52.0) * 0.5, 24.0, 52.0, 52.0)];
        _thumbView.image = DKDropShelfRenderedThumbnail(url, nil);
        _thumbView.imageScaling = NSImageScaleProportionallyUpOrDown;
        _thumbView.wantsLayer = YES;
        _thumbView.layer.shadowColor = NSColor.blackColor.CGColor;
        _thumbView.layer.shadowOpacity = 0.24f;
        _thumbView.layer.shadowRadius = 4.0;
        _thumbView.layer.shadowOffset = CGSizeMake(0.0, -2.0);
        [self addSubview:_thumbView];

        _nameField = [NSTextField labelWithString:url.lastPathComponent ?: @"File"];
        _nameField.font = [NSFont systemFontOfSize:10.5 weight:NSFontWeightRegular];
        _nameField.textColor = dark ? [NSColor colorWithWhite:0.94 alpha:0.92] : [NSColor colorWithWhite:0.10 alpha:0.92];
        _nameField.alignment = NSTextAlignmentCenter;
        _nameField.lineBreakMode = NSLineBreakByTruncatingMiddle;
        _nameField.maximumNumberOfLines = 1;
        _nameField.frame = NSMakeRect(4.0, 6.0, kDKShelfChipW - 8.0, 14.0);
        [self addSubview:_nameField];

        NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:8.5 weight:NSFontWeightBold];
        NSImage *xImg = [[NSImage imageWithSystemSymbolName:@"xmark" accessibilityDescription:@"Remove"]
                         imageWithSymbolConfiguration:cfg];
        _removeButton = [NSButton buttonWithImage:xImg target:self action:@selector(removeClicked:)];
        _removeButton.bordered = NO;
        _removeButton.wantsLayer = YES;
        _removeButton.layer.cornerRadius = 8.0;
        _removeButton.layer.backgroundColor = dark
            ? [NSColor colorWithWhite:0.12 alpha:0.86].CGColor
            : [NSColor colorWithWhite:0.95 alpha:0.92].CGColor;
        _removeButton.layer.borderWidth = 0.5;
        _removeButton.layer.borderColor = dark
            ? [NSColor colorWithWhite:1.0 alpha:0.22].CGColor
            : [NSColor colorWithWhite:0.0 alpha:0.14].CGColor;
        _removeButton.contentTintColor = dark ? NSColor.whiteColor : NSColor.blackColor;
        _removeButton.frame = NSMakeRect(kDKShelfChipW - 20.0, kDKShelfChipH - 20.0, 16.0, 16.0);
        _removeButton.alphaValue = 0.0;
        [self addSubview:_removeButton];

        NSTrackingArea *ta = [[NSTrackingArea alloc] initWithRect:self.bounds
                                                          options:NSTrackingMouseEnteredAndExited | NSTrackingActiveAlways | NSTrackingInVisibleRect
                                                            owner:self
                                                         userInfo:nil];
        [self addTrackingArea:ta];

        __weak typeof(self) weakSelf = self;
        DKDropShelfFetchQuickLookThumbnail(url, 96.0, ^(NSImage * _Nullable image) {
            __strong typeof(weakSelf) s = weakSelf;
            if (s && image) {
                s.thumbView.image = image;
            }
        });
    }
    return self;
}

- (void)removeClicked:(id)sender {
    (void)sender;
    if (self.onRemove) self.onRemove(self.fileURL);
}

- (void)refreshSelectionVisual {
    if (self.selected) {
        self.hoverBg.layer.backgroundColor = [NSColor.controlAccentColor colorWithAlphaComponent:0.22].CGColor;
        self.hoverBg.layer.borderWidth = 1.0;
        self.hoverBg.layer.borderColor = [NSColor.controlAccentColor colorWithAlphaComponent:0.75].CGColor;
    } else {
        self.hoverBg.layer.backgroundColor = NSColor.clearColor.CGColor;
        self.hoverBg.layer.borderWidth = 0.0;
        self.hoverBg.layer.borderColor = NSColor.clearColor.CGColor;
    }
}

- (void)setSelected:(BOOL)selected {
    if (_selected == selected) return;
    _selected = selected;
    [self refreshSelectionVisual];
}

- (void)mouseEntered:(NSEvent *)event {
    (void)event;
    if (!self.selected) {
        self.hoverBg.layer.backgroundColor = self.dark
            ? [NSColor colorWithWhite:1.0 alpha:0.12].CGColor
            : [NSColor colorWithWhite:0.0 alpha:0.07].CGColor;
    }
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
        ctx.duration = 0.12;
        self.removeButton.animator.alphaValue = 1.0;
    }];
    if (self.onHover) self.onHover(self.fileURL, YES);
}

- (void)mouseExited:(NSEvent *)event {
    (void)event;
    [self refreshSelectionVisual];
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
        ctx.duration = 0.12;
        self.removeButton.animator.alphaValue = 0.0;
    }];
    if (self.onHover) self.onHover(self.fileURL, NO);
}

- (void)mouseDown:(NSEvent *)event {
    self.mouseDownPt = event.locationInWindow;
    self.dragStarted = NO;
    if (self.onSelect) {
        self.onSelect(self.fileURL, event.modifierFlags);
    }
    if (event.clickCount == 2) {
        [NSWorkspace.sharedWorkspace openURL:self.fileURL];
    }
}

- (nullable NSMenu *)menuForEvent:(NSEvent *)event {
    (void)event;
    if (self.onContextMenu) {
        return self.onContextMenu(self.fileURL);
    }
    return nil;
}

- (void)mouseDragged:(NSEvent *)event {
    if (self.dragStarted) return;
    CGFloat dist = hypot(event.locationInWindow.x - self.mouseDownPt.x,
                         event.locationInWindow.y - self.mouseDownPt.y);
    if (dist < 4.0) return;

    self.dragStarted = YES;
    if (self.onDragBegan) self.onDragBegan();

    NSDraggingItem *item = [[NSDraggingItem alloc] initWithPasteboardWriter:self.fileURL];
    NSImage *dragImg = self.thumbView.image ?: [NSWorkspace.sharedWorkspace iconForFile:self.fileURL.path];
    [item setDraggingFrame:self.thumbView.frame contents:dragImg];
    [self beginDraggingSessionWithItems:@[item] event:event source:self];
}

- (NSDragOperation)draggingSession:(NSDraggingSession *)session sourceOperationMaskForDraggingContext:(NSDraggingContext)context {
    (void)session;
    return (context == NSDraggingContextOutsideApplication)
        ? (NSDragOperationCopy | NSDragOperationMove | NSDragOperationLink)
        : NSDragOperationCopy;
}

- (void)draggingSession:(NSDraggingSession *)session endedAtPoint:(NSPoint)screenPoint operation:(NSDragOperation)operation {
    (void)session; (void)screenPoint;
    self.dragStarted = NO;
    if (self.onDragEnded) {
        self.onDragEnded(self.fileURL, operation != NSDragOperationNone);
    }
}

@end

#pragma mark - Batch "Drag All" Handle Pill

@interface DKShelfDragAllView : NSView <NSDraggingSource>
@property (nonatomic, copy) NSArray<NSURL *> *urls;
@property (nonatomic, assign) BOOL dark;
@property (nonatomic, assign) NSPoint mouseDownPt;
@property (nonatomic, assign) BOOL dragStarted;
@property (nonatomic, copy, nullable) void (^onDragBegan)(void);
@property (nonatomic, copy, nullable) void (^onDragEnded)(BOOL succeeded);
@end

@implementation DKShelfDragAllView

- (instancetype)initWithFrame:(NSRect)frameRect urls:(NSArray<NSURL *> *)urls dark:(BOOL)dark {
    self = [super initWithFrame:frameRect];
    if (self) {
        _urls = [urls copy];
        _dark = dark;
        self.wantsLayer = YES;
        self.layer.cornerRadius = frameRect.size.height * 0.5;
        self.layer.backgroundColor = dark
            ? [NSColor colorWithWhite:1.0 alpha:0.13].CGColor
            : [NSColor colorWithWhite:0.0 alpha:0.08].CGColor;

        NSTextField *lbl = [NSTextField labelWithString:@"Drag All"];
        lbl.font = [NSFont systemFontOfSize:10.5 weight:NSFontWeightSemibold];
        lbl.textColor = dark ? [NSColor colorWithWhite:0.96 alpha:0.92] : [NSColor colorWithWhite:0.10 alpha:0.92];
        lbl.alignment = NSTextAlignmentCenter;
        lbl.frame = NSMakeRect(0, (frameRect.size.height - 14.0) * 0.5, frameRect.size.width, 14.0);
        [self addSubview:lbl];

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
    [NSCursor.openHandCursor set];
    self.layer.backgroundColor = [NSColor.controlAccentColor colorWithAlphaComponent:0.28].CGColor;
}

- (void)mouseExited:(NSEvent *)event {
    (void)event;
    [NSCursor.arrowCursor set];
    self.layer.backgroundColor = self.dark
        ? [NSColor colorWithWhite:1.0 alpha:0.13].CGColor
        : [NSColor colorWithWhite:0.0 alpha:0.08].CGColor;
}

- (void)mouseDown:(NSEvent *)event {
    self.mouseDownPt = event.locationInWindow;
    self.dragStarted = NO;
}

- (void)mouseDragged:(NSEvent *)event {
    if (self.dragStarted || self.urls.count == 0) return;
    CGFloat dist = hypot(event.locationInWindow.x - self.mouseDownPt.x,
                         event.locationInWindow.y - self.mouseDownPt.y);
    if (dist < 3.0) return;

    self.dragStarted = YES;
    if (self.onDragBegan) self.onDragBegan();

    NSMutableArray<NSDraggingItem *> *items = [NSMutableArray arrayWithCapacity:self.urls.count];
    for (NSUInteger i = 0; i < self.urls.count; ++i) {
        NSURL *u = self.urls[i];
        NSDraggingItem *di = [[NSDraggingItem alloc] initWithPasteboardWriter:u];
        NSImage *ic = [NSWorkspace.sharedWorkspace iconForFile:u.path];
        CGFloat off = MIN((CGFloat)i, 4.0) * 4.0;
        [di setDraggingFrame:NSMakeRect(off, off, 42.0, 42.0) contents:ic];
        [items addObject:di];
    }
    [self beginDraggingSessionWithItems:items event:event source:self];
}

- (NSDragOperation)draggingSession:(NSDraggingSession *)session sourceOperationMaskForDraggingContext:(NSDraggingContext)context {
    (void)session;
    return (context == NSDraggingContextOutsideApplication)
        ? (NSDragOperationCopy | NSDragOperationMove | NSDragOperationLink)
        : NSDragOperationCopy;
}

- (void)draggingSession:(NSDraggingSession *)session endedAtPoint:(NSPoint)screenPoint operation:(NSDragOperation)operation {
    (void)session; (void)screenPoint;
    self.dragStarted = NO;
    if (self.onDragEnded) {
        self.onDragEnded(operation != NSDragOperationNone);
    }
}

@end

#pragma mark - Drop Target Root View

@interface DKShelfDropRootView : NSView <NSDraggingDestination>
@property (nonatomic, assign) BOOL dark;
@property (nonatomic, assign) BOOL dragHovering;
@property (nonatomic, strong, nullable) CAShapeLayer *dropOutlineLayer;
@property (nonatomic, copy, nullable) void (^onDropURLs)(NSArray<NSURL *> *urls);
@property (nonatomic, copy, nullable) void (^onDragHoverChanged)(BOOL hovering);
@end

@implementation DKShelfDropRootView

- (instancetype)initWithFrame:(NSRect)frameRect dark:(BOOL)dark {
    self = [super initWithFrame:frameRect];
    if (self) {
        _dark = dark;
        self.wantsLayer = YES;
        [self registerForDraggedTypes:@[
            NSPasteboardTypeFileURL,
            NSPasteboardTypePNG,
            NSPasteboardTypeTIFF,
        ]];
    }
    return self;
}

- (void)setDragHovering:(BOOL)dragHovering {
    if (_dragHovering == dragHovering) return;
    _dragHovering = dragHovering;
    if (self.dropOutlineLayer) {
        self.dropOutlineLayer.strokeColor = dragHovering
            ? [NSColor.controlAccentColor colorWithAlphaComponent:0.92].CGColor
            : (self.dark ? [NSColor colorWithWhite:1.0 alpha:0.26].CGColor
                         : [NSColor colorWithWhite:0.0 alpha:0.22].CGColor);
        self.dropOutlineLayer.fillColor = dragHovering
            ? [NSColor.controlAccentColor colorWithAlphaComponent:0.12].CGColor
            : NSColor.clearColor.CGColor;
    }
    if (self.onDragHoverChanged) self.onDragHoverChanged(dragHovering);
}

- (NSArray<NSURL *> *)extractURLsFromPasteboard:(NSPasteboard *)pb {
    NSArray<NSURL *> *fileURLs = [pb readObjectsForClasses:@[[NSURL class]]
                                                   options:@{ NSPasteboardURLReadingFileURLsOnlyKey: @YES }];
    if (fileURLs.count > 0) {
        return fileURLs;
    }
    // Support raw dragged images (e.g., from Safari / Preview) by persisting a clean temp PNG
    NSData *pngData = [pb dataForType:NSPasteboardTypePNG];
    if (!pngData) {
        NSData *tiffData = [pb dataForType:NSPasteboardTypeTIFF];
        if (tiffData) {
            NSBitmapImageRep *rep = [NSBitmapImageRep imageRepWithData:tiffData];
            pngData = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        }
    }
    if (pngData.length > 0) {
        NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:@"CoveDropShelf"];
        [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
        NSString *fname = [NSString stringWithFormat:@"Image-%@.png", [NSUUID.UUID.UUIDString substringToIndex:8]];
        NSURL *tmpURL = [NSURL fileURLWithPath:[dir stringByAppendingPathComponent:fname]];
        if ([pngData writeToURL:tmpURL atomically:YES]) {
            return @[tmpURL];
        }
    }
    return @[];
}

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    (void)sender;
    self.dragHovering = YES;
    return NSDragOperationCopy;
}

- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender {
    (void)sender;
    return NSDragOperationCopy;
}

- (void)draggingExited:(id<NSDraggingInfo>)sender {
    (void)sender;
    self.dragHovering = NO;
}

- (void)draggingEnded:(id<NSDraggingInfo>)sender {
    (void)sender;
    self.dragHovering = NO;
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    self.dragHovering = NO;
    NSArray<NSURL *> *urls = [self extractURLsFromPasteboard:sender.draggingPasteboard];
    if (urls.count == 0) return NO;
    if (self.onDropURLs) self.onDropURLs(urls);
    return YES;
}

@end

#pragma mark - DKDropShelfController

@interface DKDropShelfController () <QLPreviewPanelDataSource, QLPreviewPanelDelegate>
@property (nonatomic, assign, readwrite, getter=isVisible) BOOL visible;
@property (nonatomic, strong) NSMutableArray<NSURL *> *items;
@property (nonatomic, strong) NSMutableOrderedSet<NSURL *> *selectedItems;
@property (nonatomic, strong, nullable) NSURL *hoveredItemURL;
@property (nonatomic, strong, nullable) NSPanel *panel;
@property (nonatomic, strong, nullable) NSTimer *dragPollTimer;
@property (nonatomic, strong, nullable) id globalDragMonitor;
@property (nonatomic, strong, nullable) id localKeyMonitor;
@property (nonatomic, strong) dispatch_queue_t actionQueue;
@property (nonatomic, assign) BOOL monitoring;
@property (nonatomic, assign) NSInteger lastDragPasteboardChangeCount;
@property (nonatomic, assign) BOOL activeExternalFileDrag;
@property (nonatomic, assign) BOOL internalDragInProgress;
@property (nonatomic, assign) BOOL pointerHoveringDropZone;
@property (nonatomic, assign) BOOL ownsQuickLookPanel;
@property (nonatomic, strong, nullable) NSURL *quickLookURL;
@end

@implementation DKDropShelfController

- (instancetype)init {
    self = [super init];
    if (self) {
        _enabled = YES;
        _items = [NSMutableArray array];
        _selectedItems = [NSMutableOrderedSet orderedSet];
        _actionQueue = dispatch_queue_create("com.william.cove.dropshelf.actions", DISPATCH_QUEUE_SERIAL);
        _lastDragPasteboardChangeCount = -1;
    }
    return self;
}

+ (BOOL)isImageURL:(NSURL *)url {
    if (!url.isFileURL) return NO;
    NSString *ext = url.pathExtension.lowercaseString;
    static NSSet<NSString *> *imgExts = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        imgExts = [NSSet setWithArray:@[@"png", @"jpg", @"jpeg", @"heic", @"heif", @"tiff", @"tif", @"webp", @"bmp", @"gif"]];
    });
    return [imgExts containsObject:ext];
}

+ (BOOL)isPDFOrImageURL:(NSURL *)url {
    if (!url.isFileURL) return NO;
    if ([url.pathExtension.lowercaseString isEqualToString:@"pdf"]) return YES;
    return [self isImageURL:url];
}

+ (NSString *)scratchDirectoryPath {
    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:@"CoveDropShelf"];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

- (NSArray<NSURL *> *)effectiveActionTargetURLsForContextURL:(nullable NSURL *)contextURL {
    if (contextURL && [self.selectedItems containsObject:contextURL] && self.selectedItems.count > 0) {
        return [self.selectedItems.array copy];
    }
    if (contextURL) {
        return @[contextURL];
    }
    if (self.selectedItems.count > 0) {
        return [self.selectedItems.array copy];
    }
    return [self.items copy];
}

#pragma mark - QuickLook (Space) Preview

- (nullable NSURL *)activeQuickLookCandidateURL {
    if (self.hoveredItemURL && self.hoveredItemURL.isFileURL) return self.hoveredItemURL;
    if (self.selectedItems.count > 0) return self.selectedItems.firstObject;
    return self.items.firstObject;
}

- (void)closeQuickLookIfOwned {
    if (!self.ownsQuickLookPanel) return;
    self.ownsQuickLookPanel = NO;
    self.quickLookURL = nil;
    if ([QLPreviewPanel sharedPreviewPanelExists]) {
        QLPreviewPanel *ql = [QLPreviewPanel sharedPreviewPanel];
        if (ql.dataSource == self) ql.dataSource = nil;
        if (ql.delegate == self) ql.delegate = nil;
        if (ql.isVisible) [ql orderOut:nil];
    }
}

- (void)updateQuickLookIfVisible {
    if (!self.ownsQuickLookPanel || ![QLPreviewPanel sharedPreviewPanelExists]) return;
    QLPreviewPanel *ql = [QLPreviewPanel sharedPreviewPanel];
    if (!ql.isVisible) {
        self.ownsQuickLookPanel = NO;
        return;
    }
    NSURL *next = [self activeQuickLookCandidateURL];
    if (next && ![next isEqual:self.quickLookURL]) {
        self.quickLookURL = next;
        [ql reloadData];
    }
}

- (BOOL)toggleQuickLookForCurrentItem {
    if (self.ownsQuickLookPanel && [QLPreviewPanel sharedPreviewPanelExists] && [QLPreviewPanel sharedPreviewPanel].isVisible) {
        [self closeQuickLookIfOwned];
        return YES;
    }
    NSURL *u = [self activeQuickLookCandidateURL];
    if (!u || !u.isFileURL) return NO;
    self.quickLookURL = u;
    self.ownsQuickLookPanel = YES;
    QLPreviewPanel *ql = [QLPreviewPanel sharedPreviewPanel];
    ql.dataSource = self;
    ql.delegate = self;
    [ql reloadData];
    [ql makeKeyAndOrderFront:nil];
    return YES;
}

- (NSInteger)numberOfPreviewItemsInPreviewPanel:(QLPreviewPanel *)panel {
    (void)panel;
    return self.quickLookURL ? 1 : 0;
}

- (id<QLPreviewItem>)previewPanel:(QLPreviewPanel *)panel previewItemAtIndex:(NSInteger)index {
    (void)panel; (void)index;
    return self.quickLookURL;
}

- (BOOL)previewPanel:(QLPreviewPanel *)panel handleEvent:(NSEvent *)event {
    (void)panel;
    if (event.type == NSEventTypeKeyDown && (event.keyCode == 49 || event.keyCode == 53)) {
        [self closeQuickLookIfOwned];
        return YES;
    }
    return NO;
}

#pragma mark - Drop Shelf 2.0 Instant Offline File Actions

- (void)airDropURLs:(NSArray<NSURL *> *)urls {
    if (urls.count == 0) return;
    NSSharingService *svc = [NSSharingService sharingServiceNamed:NSSharingServiceNameSendViaAirDrop];
    if (svc && [svc canPerformWithItems:urls]) {
        [svc performWithItems:urls];
    }
}

- (void)archiveURLsToZIP:(NSArray<NSURL *> *)urls completion:(nullable void (^)(NSURL * _Nullable zipURL))completion {
    if (urls.count == 0) {
        if (completion) completion(nil);
        return;
    }
    NSArray<NSURL *> *targets = [urls copy];
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.actionQueue, ^{
        NSFileManager *fm = NSFileManager.defaultManager;
        NSString *scratch = [DKDropShelfController scratchDirectoryPath];
        NSString *stamp = [[NSUUID UUID].UUIDString substringToIndex:6];
        NSString *baseName = (targets.count == 1)
            ? [[targets.firstObject lastPathComponent] stringByDeletingPathExtension]
            : @"Archive";
        if (baseName.length == 0) baseName = @"Archive";
        NSURL *zipURL = [NSURL fileURLWithPath:[scratch stringByAppendingPathComponent:[NSString stringWithFormat:@"%@-%@.zip", baseName, stamp]]];

        NSString *stagingDir = nil;
        NSString *srcPath = nil;
        BOOL keepParent = YES;
        if (targets.count == 1) {
            srcPath = targets.firstObject.path;
            keepParent = YES;
        } else {
            stagingDir = [scratch stringByAppendingPathComponent:[NSString stringWithFormat:@"stage-%@", stamp]];
            [fm createDirectoryAtPath:stagingDir withIntermediateDirectories:YES attributes:nil error:nil];
            for (NSURL *u in targets) {
                NSString *dst = [stagingDir stringByAppendingPathComponent:u.lastPathComponent ?: @"item"];
                [fm copyItemAtPath:u.path toPath:dst error:nil];
            }
            srcPath = stagingDir;
            keepParent = NO;
        }

        NSTask *task = [[NSTask alloc] init];
        task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/ditto"];
        task.arguments = keepParent
            ? @[@"-c", @"-k", @"--sequesterRsrc", @"--keepParent", srcPath, zipURL.path]
            : @[@"-c", @"-k", @"--sequesterRsrc", srcPath, zipURL.path];
        NSError *err = nil;
        BOOL ok = [task launchAndReturnError:&err];
        if (ok) {
            [task waitUntilExit];
            ok = (task.terminationStatus == 0 && [fm fileExistsAtPath:zipURL.path]);
        }
        if (stagingDir) {
            [fm removeItemAtPath:stagingDir error:nil];
        }
        NSURL *result = ok ? zipURL : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (s && result) {
                for (NSURL *orig in targets) {
                    [s.items removeObject:orig];
                    [s.selectedItems removeObject:orig];
                }
                [s.items addObject:result];
                [s.selectedItems removeAllObjects];
                [s.selectedItems addObject:result];
                [s rebuildAndPresentAnimated:NO];
            }
            if (completion) completion(result);
        });
    });
}

- (void)removeBackgroundForImageURL:(NSURL *)imageURL completion:(nullable void (^)(NSURL * _Nullable pngURL))completion {
    if (!imageURL || ![DKDropShelfController isImageURL:imageURL]) {
        if (completion) completion(nil);
        return;
    }
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.actionQueue, ^{
        NSURL *outURL = nil;
        if (@available(macOS 14.0, *)) {
            CIImage *inputCI = [CIImage imageWithContentsOfURL:imageURL];
            if (inputCI) {
                VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithCIImage:inputCI options:@{}];
                VNGenerateForegroundInstanceMaskRequest *req = [[VNGenerateForegroundInstanceMaskRequest alloc] init];
                NSError *err = nil;
                if ([handler performRequests:@[req] error:&err] && req.results.firstObject != nil) {
                    VNInstanceMaskObservation *obs = req.results.firstObject;
                    NSIndexSet *instances = obs.allInstances;
                    if (instances.count > 0) {
                        CVPixelBufferRef maskBuf = [obs generateScaledMaskForImageForInstances:instances
                                                                            fromRequestHandler:handler
                                                                                         error:&err];
                        if (maskBuf) {
                            CIImage *maskCI = [CIImage imageWithCVPixelBuffer:maskBuf];
                            CIImage *clearBG = [CIImage imageWithColor:[CIColor colorWithRed:0 green:0 blue:0 alpha:0]];
                            clearBG = [clearBG imageByCroppingToRect:inputCI.extent];
                            CIFilter *blend = [CIFilter filterWithName:@"CIBlendWithMask"];
                            [blend setValue:inputCI forKey:kCIInputImageKey];
                            [blend setValue:clearBG forKey:kCIInputBackgroundImageKey];
                            [blend setValue:maskCI forKey:kCIInputMaskImageKey];
                            CIImage *outCI = blend.outputImage;
                            CVPixelBufferRelease(maskBuf);
                            if (outCI) {
                                CIContext *ctx = [CIContext contextWithOptions:nil];
                                CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
                                NSData *pngData = [ctx PNGRepresentationOfImage:outCI
                                                                         format:kCIFormatRGBA8
                                                                     colorSpace:cs
                                                                        options:@{}];
                                CGColorSpaceRelease(cs);
                                if (pngData.length > 0) {
                                    NSString *scratch = [DKDropShelfController scratchDirectoryPath];
                                    NSString *base = [[imageURL lastPathComponent] stringByDeletingPathExtension] ?: @"Image";
                                    NSString *stamp = [[NSUUID UUID].UUIDString substringToIndex:6];
                                    NSURL *dst = [NSURL fileURLWithPath:[scratch stringByAppendingPathComponent:
                                        [NSString stringWithFormat:@"%@-nobg-%@.png", base, stamp]]];
                                    if ([pngData writeToURL:dst atomically:YES]) {
                                        outURL = dst;
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (s && outURL) {
                [s addFileURLs:@[outURL]];
                [s.selectedItems removeAllObjects];
                [s.selectedItems addObject:outURL];
                [s rebuildAndPresentAnimated:NO];
            }
            if (completion) completion(outURL);
        });
    });
}

- (void)mergeURLsIntoPDF:(NSArray<NSURL *> *)urls completion:(nullable void (^)(NSURL * _Nullable pdfURL))completion {
    NSMutableArray<NSURL *> *eligible = [NSMutableArray array];
    for (NSURL *u in urls) {
        if ([DKDropShelfController isPDFOrImageURL:u]) [eligible addObject:u];
    }
    if (eligible.count < 2) {
        if (completion) completion(nil);
        return;
    }
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.actionQueue, ^{
        PDFDocument *merged = [[PDFDocument alloc] init];
        for (NSURL *u in eligible) {
            if ([u.pathExtension.lowercaseString isEqualToString:@"pdf"]) {
                PDFDocument *src = [[PDFDocument alloc] initWithURL:u];
                for (NSUInteger i = 0; i < src.pageCount; ++i) {
                    PDFPage *page = [src pageAtIndex:i];
                    if (page) [merged insertPage:page atIndex:merged.pageCount];
                }
            } else {
                NSImage *img = [[NSImage alloc] initWithContentsOfURL:u];
                if (img) {
                    PDFPage *page = [[PDFPage alloc] initWithImage:img];
                    if (page) [merged insertPage:page atIndex:merged.pageCount];
                }
            }
        }
        NSURL *outURL = nil;
        if (merged.pageCount > 0) {
            NSString *scratch = [DKDropShelfController scratchDirectoryPath];
            NSString *stamp = [[NSUUID UUID].UUIDString substringToIndex:6];
            NSURL *dst = [NSURL fileURLWithPath:[scratch stringByAppendingPathComponent:[NSString stringWithFormat:@"Merged-%@.pdf", stamp]]];
            if ([merged writeToURL:dst]) {
                outURL = dst;
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (s && outURL) {
                [s addFileURLs:@[outURL]];
                [s.selectedItems removeAllObjects];
                [s.selectedItems addObject:outURL];
                [s rebuildAndPresentAnimated:NO];
            }
            if (completion) completion(outURL);
        });
    });
}

- (void)copyFilePathsToPasteboard:(NSArray<NSURL *> *)urls {
    if (urls.count == 0) return;
    NSMutableArray<NSString *> *paths = [NSMutableArray arrayWithCapacity:urls.count];
    for (NSURL *u in urls) {
        if (u.path.length > 0) [paths addObject:u.path];
    }
    if (paths.count == 0) return;
    NSPasteboard *pb = NSPasteboard.generalPasteboard;
    [pb clearContents];
    [pb writeObjects:urls];
    [pb setString:[paths componentsJoinedByString:@"\n"] forType:NSPasteboardTypeString];
}

- (BOOL)copyImageURLToPasteboard:(NSURL *)imageURL {
    if (!imageURL || ![DKDropShelfController isImageURL:imageURL]) return NO;
    NSImage *img = [[NSImage alloc] initWithContentsOfURL:imageURL];
    if (!img) return NO;
    NSData *tiff = img.TIFFRepresentation;
    if (!tiff) return NO;
    NSBitmapImageRep *rep = [NSBitmapImageRep imageRepWithData:tiff];
    NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    NSPasteboard *pb = NSPasteboard.generalPasteboard;
    [pb clearContents];
    if (png) [pb setData:png forType:NSPasteboardTypePNG];
    [pb setData:tiff forType:NSPasteboardTypeTIFF];
    return YES;
}

- (NSMenu *)contextMenuForURL:(NSURL *)url {
    NSArray<NSURL *> *targets = [self effectiveActionTargetURLsForContextURL:url];
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Shelf Actions"];

    NSMenuItem *ql = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Quick Look", nil) action:@selector(menuQuickLookAction:) keyEquivalent:@" "];
    ql.target = self;
    ql.representedObject = url;
    [menu addItem:ql];

    [menu addItem:NSMenuItem.separatorItem];

    NSMenuItem *ad = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"AirDrop…", nil) action:@selector(menuAirDropAction:) keyEquivalent:@""];
    ad.target = self;
    ad.representedObject = targets;
    [menu addItem:ad];

    NSMenuItem *zip = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Archive to ZIP", nil) action:@selector(menuArchiveZIPAction:) keyEquivalent:@""];
    zip.target = self;
    zip.representedObject = targets;
    [menu addItem:zip];

    NSURL *firstImage = nil;
    NSUInteger pdfOrImgCount = 0;
    for (NSURL *u in targets) {
        if (!firstImage && [DKDropShelfController isImageURL:u]) firstImage = u;
        if ([DKDropShelfController isPDFOrImageURL:u]) pdfOrImgCount++;
    }
    if (firstImage) {
        NSMenuItem *rmbg = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Remove Background (PNG)", nil) action:@selector(menuRemoveBGAction:) keyEquivalent:@""];
        rmbg.target = self;
        rmbg.representedObject = firstImage;
        [menu addItem:rmbg];
    }
    if (pdfOrImgCount >= 2) {
        NSMenuItem *mpdf = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Merge into PDF", nil) action:@selector(menuMergePDFAction:) keyEquivalent:@""];
        mpdf.target = self;
        mpdf.representedObject = targets;
        [menu addItem:mpdf];
    }

    [menu addItem:NSMenuItem.separatorItem];

    NSMenuItem *cpPaths = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Copy File Paths", nil) action:@selector(menuCopyPathsAction:) keyEquivalent:@""];
    cpPaths.target = self;
    cpPaths.representedObject = targets;
    [menu addItem:cpPaths];

    if (firstImage) {
        NSMenuItem *cpImg = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Copy Image to Clipboard", nil) action:@selector(menuCopyImageAction:) keyEquivalent:@""];
        cpImg.target = self;
        cpImg.representedObject = firstImage;
        [menu addItem:cpImg];
    }

    [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *rem = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Remove from Shelf", nil) action:@selector(menuRemoveAction:) keyEquivalent:@""];
    rem.target = self;
    rem.representedObject = url;
    [menu addItem:rem];

    return menu;
}

- (void)menuQuickLookAction:(NSMenuItem *)sender {
    NSURL *u = sender.representedObject;
    if ([u isKindOfClass:[NSURL class]]) {
        self.hoveredItemURL = u;
        [self toggleQuickLookForCurrentItem];
    }
}
- (void)menuAirDropAction:(NSMenuItem *)sender {
    NSArray<NSURL *> *urls = [sender.representedObject isKindOfClass:[NSArray class]]
        ? sender.representedObject : [self effectiveActionTargetURLsForContextURL:nil];
    [self airDropURLs:urls];
}
- (void)menuArchiveZIPAction:(NSMenuItem *)sender {
    NSArray<NSURL *> *urls = [sender.representedObject isKindOfClass:[NSArray class]]
        ? sender.representedObject : [self effectiveActionTargetURLsForContextURL:nil];
    [self archiveURLsToZIP:urls completion:nil];
}
- (void)menuRemoveBGAction:(NSMenuItem *)sender {
    NSURL *u = [sender.representedObject isKindOfClass:[NSURL class]] ? sender.representedObject : nil;
    if (!u) {
        for (NSURL *cand in [self effectiveActionTargetURLsForContextURL:nil]) {
            if ([DKDropShelfController isImageURL:cand]) { u = cand; break; }
        }
    }
    if (u) [self removeBackgroundForImageURL:u completion:nil];
}
- (void)menuMergePDFAction:(NSMenuItem *)sender {
    NSArray<NSURL *> *urls = [sender.representedObject isKindOfClass:[NSArray class]]
        ? sender.representedObject : [self effectiveActionTargetURLsForContextURL:nil];
    [self mergeURLsIntoPDF:urls completion:nil];
}
- (void)menuCopyPathsAction:(NSMenuItem *)sender {
    NSArray<NSURL *> *urls = [sender.representedObject isKindOfClass:[NSArray class]]
        ? sender.representedObject : [self effectiveActionTargetURLsForContextURL:nil];
    [self copyFilePathsToPasteboard:urls];
}
- (void)menuCopyImageAction:(NSMenuItem *)sender {
    NSURL *u = [sender.representedObject isKindOfClass:[NSURL class]] ? sender.representedObject : nil;
    if (u) [self copyImageURLToPasteboard:u];
}
- (void)menuRemoveAction:(NSMenuItem *)sender {
    NSURL *u = [sender.representedObject isKindOfClass:[NSURL class]] ? sender.representedObject : nil;
    if (u) [self removeFileURL:u];
}

- (void)barAirDropClicked:(id)sender { (void)sender; [self airDropURLs:[self effectiveActionTargetURLsForContextURL:nil]]; }
- (void)barZIPClicked:(id)sender { (void)sender; [self archiveURLsToZIP:[self effectiveActionTargetURLsForContextURL:nil] completion:nil]; }
- (void)barRemoveBGClicked:(id)sender {
    (void)sender;
    for (NSURL *u in [self effectiveActionTargetURLsForContextURL:nil]) {
        if ([DKDropShelfController isImageURL:u]) {
            [self removeBackgroundForImageURL:u completion:nil];
            break;
        }
    }
}
- (void)barMergePDFClicked:(id)sender { (void)sender; [self mergeURLsIntoPDF:[self effectiveActionTargetURLsForContextURL:nil] completion:nil]; }
- (void)barCopyPathsClicked:(id)sender { (void)sender; [self copyFilePathsToPasteboard:[self effectiveActionTargetURLsForContextURL:nil]]; }

- (void)installKeyMonitorIfNeeded {
    if (self.localKeyMonitor) return;
    __weak typeof(self) weakSelf = self;
    self.localKeyMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown
                                                                 handler:^NSEvent * _Nullable(NSEvent *event) {
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.visible || s.items.count == 0) return event;
        if (event.keyCode == 49) { // Space toggles QuickLook on hovered/selected item
            NSPoint loc = NSEvent.mouseLocation;
            if (s.hoveredItemURL || s.selectedItems.count > 0 || (s.panel && NSPointInRect(loc, s.panel.frame))) {
                if ([s toggleQuickLookForCurrentItem]) {
                    return nil;
                }
            }
        } else if (event.keyCode == 53 && s.ownsQuickLookPanel) {
            [s closeQuickLookIfOwned];
            return nil;
        }
        return event;
    }];
}

- (void)removeKeyMonitor {
    if (self.localKeyMonitor) {
        [NSEvent removeMonitor:self.localKeyMonitor];
        self.localKeyMonitor = nil;
    }
}

- (void)dealloc {
    [self stopMonitoring];
    [self dismissAnimated:NO];
}

- (NSUInteger)itemCount {
    return self.items.count;
}

- (NSArray<NSURL *> *)heldURLs {
    return [self.items copy];
}

- (NSRect)panelFrame {
    return self.panel ? self.panel.frame : NSZeroRect;
}

- (BOOL)isDarkAppearance {
    NSAppearance *app = NSApp.effectiveAppearance;
    return [[app bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]]
            isEqualToString:NSAppearanceNameDarkAqua];
}

#pragma mark - Monitoring External File Drags Near Dock

- (void)startMonitoring {
    if (self.monitoring) return;
    self.monitoring = YES;
    NSPasteboard *dpb = [NSPasteboard pasteboardWithName:NSPasteboardNameDrag];
    self.lastDragPasteboardChangeCount = dpb ? dpb.changeCount : 0;
    self.activeExternalFileDrag = NO;

    // Event-driven: 0 wakeups/sec while idle! Only spins up the 100ms dragPollTimer
    // while a left-mouse drag is actually in progress, then stops immediately on mouse-up.
    __weak typeof(self) weakSelf = self;
    self.globalDragMonitor = [NSEvent addGlobalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDragged
                                                                    handler:^(NSEvent *event) {
        (void)event;
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.enabled || s.internalDragInProgress) return;
        [s ensureDragPollTimerRunning];
    }];
}

- (void)ensureDragPollTimerRunning {
    if (self.dragPollTimer) return;
    __weak typeof(self) weakSelf = self;
    self.dragPollTimer = [NSTimer scheduledTimerWithTimeInterval:0.10 repeats:YES block:^(NSTimer * _Nonnull timer) {
        (void)timer;
        [weakSelf pollDragState];
    }];
    self.dragPollTimer.tolerance = 0.025;
}

- (void)stopDragPollTimer {
    [self.dragPollTimer invalidate];
    self.dragPollTimer = nil;
}

- (void)stopMonitoring {
    self.monitoring = NO;
    [self stopDragPollTimer];
    if (self.globalDragMonitor) {
        [NSEvent removeMonitor:self.globalDragMonitor];
        self.globalDragMonitor = nil;
    }
}

- (BOOL)dragPasteboardContainsDroppableContent {
    NSPasteboard *dpb = [NSPasteboard pasteboardWithName:NSPasteboardNameDrag];
    if (!dpb) return NO;
    NSArray<NSPasteboardType> *types = dpb.types;
    if (types.count == 0) return NO;
    return [types containsObject:NSPasteboardTypeFileURL] ||
           [types containsObject:@"public.file-url"] ||
           [types containsObject:NSPasteboardTypePNG] ||
           [types containsObject:NSPasteboardTypeTIFF];
}

- (BOOL)isPointerNearDockEdge:(NSPoint)screenPt {
    NSScreen *screen = self.dockScreenProvider ? self.dockScreenProvider() : (NSScreen.mainScreen ?: NSScreen.screens.firstObject);
    if (!screen) return NO;
    NSRect sf = screen.frame;
    DKOrientation o = self.dockOrientationProvider ? self.dockOrientationProvider() : DKOrientationBottom;
    CGFloat zone = 170.0;
    if (o == DKOrientationBottom) {
        return (screenPt.y <= sf.origin.y + zone) && (screenPt.x >= sf.origin.x && screenPt.x <= NSMaxX(sf));
    } else if (o == DKOrientationLeft) {
        return (screenPt.x <= sf.origin.x + zone) && (screenPt.y >= sf.origin.y && screenPt.y <= NSMaxY(sf));
    } else {
        return (screenPt.x >= NSMaxX(sf) - zone) && (screenPt.y >= sf.origin.y && screenPt.y <= NSMaxY(sf));
    }
}

- (void)pollDragState {
    if (!self.enabled) {
        if (self.visible && self.items.count == 0) {
            [self dismissAnimated:YES];
        }
        return;
    }

    if (self.internalDragInProgress) {
        return;
    }

    BOOL mouseDown = (NSEvent.pressedMouseButtons & 1) != 0;
    NSPasteboard *dpb = [NSPasteboard pasteboardWithName:NSPasteboardNameDrag];
    NSInteger cc = dpb ? dpb.changeCount : self.lastDragPasteboardChangeCount;
    if (!mouseDown) {
        self.lastDragPasteboardChangeCount = cc;
        self.activeExternalFileDrag = NO;
        // If user ended drag without dropping and shelf is empty, vanish cleanly
        if (self.visible && self.items.count == 0 && !self.pointerHoveringDropZone) {
            [self dismissAnimated:YES];
        }
        [self stopDragPollTimer];
        return;
    }

    // Only activate when NSPasteboardNameDrag actually advances during an active mouse-down drag
    // so stale past drags never falsely wake the shelf on ordinary clicks or window drags.
    if (cc != self.lastDragPasteboardChangeCount) {
        self.lastDragPasteboardChangeCount = cc;
        self.activeExternalFileDrag = [self dragPasteboardContainsDroppableContent];
    }

    if (self.activeExternalFileDrag) {
        NSPoint loc = NSEvent.mouseLocation;
        BOOL near = [self isPointerNearDockEdge:loc] ||
                    (self.panel && NSPointInRect(loc, NSInsetRect(self.panel.frame, -40.0, -40.0)));
        if (near && !self.visible) {
            [self presentEmptyDropZone];
        } else if (!near && self.visible && self.items.count == 0 && !self.pointerHoveringDropZone) {
            [self dismissAnimated:YES];
        }
    }
}

- (void)notifyExternalFileDragNearDock {
    if (!self.enabled || self.internalDragInProgress) return;
    self.activeExternalFileDrag = YES;
    [self ensureDragPollTimerRunning];
    if (!self.visible) {
        [self presentEmptyDropZone];
    }
}

#pragma mark - Item Management

- (void)addFileURLs:(NSArray<NSURL *> *)urls {
    if (urls.count == 0) return;
    NSMutableSet<NSString *> *existing = [NSMutableSet setWithCapacity:self.items.count];
    for (NSURL *u in self.items) {
        if (u.path) [existing addObject:u.path];
    }
    BOOL changed = NO;
    for (NSURL *u in urls) {
        if (!u.isFileURL || u.path.length == 0) continue;
        if ([existing containsObject:u.path]) continue;
        [existing addObject:u.path];
        [self.items addObject:u];
        changed = YES;
    }
    if (changed || !self.visible) {
        [self rebuildAndPresentAnimated:!self.visible];
    }
}

- (void)removeFileURL:(NSURL *)url {
    if (!url) return;
    NSUInteger idx = [self.items indexOfObjectPassingTest:^BOOL(NSURL *obj, NSUInteger i, BOOL *stop) {
        (void)i; (void)stop;
        return [obj.path isEqualToString:url.path];
    }];
    if (idx == NSNotFound) return;
    [self.items removeObjectAtIndex:idx];
    [self.selectedItems removeObject:url];
    if ([self.hoveredItemURL isEqual:url]) self.hoveredItemURL = nil;
    if (self.items.count == 0) {
        [self dismissAnimated:YES];
    } else {
        [self rebuildAndPresentAnimated:NO];
    }
}

- (void)clearAllItems {
    [self.items removeAllObjects];
    [self.selectedItems removeAllObjects];
    self.hoveredItemURL = nil;
    [self dismissAnimated:YES];
}

- (void)clearButtonClicked:(id)sender {
    (void)sender;
    [self clearAllItems];
}

#pragma mark - Panel Presentation

- (void)presentEmptyDropZone {
    [self rebuildAndPresentAnimated:!self.visible];
}

- (void)rebuildAndPresentAnimated:(BOOL)animateIn {
    NSScreen *screen = self.dockScreenProvider ? self.dockScreenProvider() : (NSScreen.mainScreen ?: NSScreen.screens.firstObject);
    if (!screen) return;
    NSRect vf = screen.visibleFrame;
    DKOrientation orient = self.dockOrientationProvider ? self.dockOrientationProvider() : DKOrientationBottom;
    NSRect dockFloor = self.dockFloorScreenRectProvider ? self.dockFloorScreenRectProvider() : NSZeroRect;

    BOOL hasItems = (self.items.count > 0);
    CGFloat pad = 10.0;
    CGFloat gap = 6.0;
    CGFloat panelW = 274.0;
    CGFloat panelH = 88.0;

    CGFloat actionBarH = hasItems ? 28.0 : 0.0;
    if (hasItems) {
        NSUInteger visibleCols = MIN((NSUInteger)6, self.items.count);
        CGFloat chipsW = visibleCols * kDKShelfChipW + (visibleCols > 1 ? (visibleCols - 1) * gap : 0.0);
        panelW = MAX(288.0, ceil(chipsW + 2.0 * pad));
        panelH = ceil(26.0 + kDKShelfChipH + actionBarH + 2.0 * pad + (self.items.count > 6 ? 6.0 : 0.0));
    }

    CGFloat x = 0.0, y = 0.0;
    CGFloat marginAboveDock = 16.0;
    if (orient == DKOrientationBottom) {
        CGFloat anchorMidX = NSIsEmptyRect(dockFloor) ? NSMidX(vf) : NSMidX(dockFloor);
        CGFloat anchorTopY = NSIsEmptyRect(dockFloor) ? (vf.origin.y + 72.0) : NSMaxY(dockFloor);
        x = round(anchorMidX - panelW * 0.5);
        y = round(anchorTopY + marginAboveDock);
    } else if (orient == DKOrientationLeft) {
        CGFloat anchorRightX = NSIsEmptyRect(dockFloor) ? (vf.origin.x + 72.0) : NSMaxX(dockFloor);
        CGFloat anchorMidY = NSIsEmptyRect(dockFloor) ? NSMidY(vf) : NSMidY(dockFloor);
        x = round(anchorRightX + marginAboveDock);
        y = round(anchorMidY - panelH * 0.5);
    } else {
        CGFloat anchorLeftX = NSIsEmptyRect(dockFloor) ? (NSMaxX(vf) - 72.0) : NSMinX(dockFloor);
        CGFloat anchorMidY = NSIsEmptyRect(dockFloor) ? NSMidY(vf) : NSMidY(dockFloor);
        x = round(anchorLeftX - marginAboveDock - panelW);
        y = round(anchorMidY - panelH * 0.5);
    }

    if (x < vf.origin.x + 12.0) x = vf.origin.x + 12.0;
    if (x + panelW > NSMaxX(vf) - 12.0) x = NSMaxX(vf) - 12.0 - panelW;
    if (y < vf.origin.y + 12.0) y = vf.origin.y + 12.0;
    if (y + panelH > NSMaxY(vf) - 12.0) y = NSMaxY(vf) - 12.0 - panelH;

    NSRect targetFrame = NSMakeRect(x, y, panelW, panelH);

    if (!self.panel) {
        NSPanel *p = [[NSPanel alloc] initWithContentRect:targetFrame
                                                styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
        p.opaque = NO;
        p.backgroundColor = NSColor.clearColor;
        p.hasShadow = YES;
        p.level = kCGDockWindowLevel + 4;
        p.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
                               NSWindowCollectionBehaviorStationary |
                               NSWindowCollectionBehaviorFullScreenAuxiliary;
        self.panel = p;
    } else {
        [self.panel setFrame:targetFrame display:NO];
    }

    BOOL dark = [self isDarkAppearance];
    self.panel.appearance = [NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
    DKShelfDropRootView *root = [[DKShelfDropRootView alloc] initWithFrame:NSMakeRect(0, 0, panelW, panelH) dark:dark];
    __weak typeof(self) weakSelf = self;
    root.onDropURLs = ^(NSArray<NSURL *> *urls) {
        [weakSelf addFileURLs:urls];
    };
    root.onDragHoverChanged = ^(BOOL hovering) {
        __strong typeof(weakSelf) s = weakSelf;
        if (s) s.pointerHoveringDropZone = hovering;
    };

    CGFloat outerRadius = 20.0;
    DKGlassFloorView *glass = [[DKGlassFloorView alloc] initWithFrame:root.bounds];
    glass.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    glass.glassStyle = DKGlassStyleLiquidSquircle;
    glass.darkAppearance = dark;
    glass.cornerRadius = outerRadius;
    [root addSubview:glass];

    NSView *overlay = [[NSView alloc] initWithFrame:root.bounds];
    overlay.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    overlay.wantsLayer = YES;
    overlay.layer.cornerRadius = outerRadius;
    overlay.layer.cornerCurve = kCACornerCurveContinuous;
    overlay.layer.masksToBounds = YES;
    overlay.layer.backgroundColor = NSColor.clearColor.CGColor;
    if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldIncreaseContrast) {
        overlay.layer.borderWidth = 1.0;
        overlay.layer.borderColor = NSColor.separatorColor.CGColor;
    }
    [root addSubview:overlay positioned:NSWindowAbove relativeTo:glass];

    if (!hasItems) {
        // Subtle dashed drop target zone rendered above the Liquid Glass backdrop
        NSView *outlineHost = [[NSView alloc] initWithFrame:overlay.bounds];
        outlineHost.wantsLayer = YES;
        NSRect insetRect = NSInsetRect(overlay.bounds, 10.0, 10.0);
        CAShapeLayer *outline = [CAShapeLayer layer];
        CGPathRef path = CGPathCreateWithRoundedRect(insetRect, 11.0, 11.0, NULL);
        outline.path = path;
        CGPathRelease(path);
        outline.fillColor = NSColor.clearColor.CGColor;
        outline.strokeColor = dark
            ? [NSColor colorWithWhite:1.0 alpha:0.24].CGColor
            : [NSColor colorWithWhite:0.0 alpha:0.20].CGColor;
        outline.lineWidth = 1.2;
        outline.lineDashPattern = @[@5, @4];
        [outlineHost.layer addSublayer:outline];
        [overlay addSubview:outlineHost];
        root.dropOutlineLayer = outline;

        NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:18.0 weight:NSFontWeightMedium];
        NSImage *tray = [[NSImage imageWithSystemSymbolName:@"tray.and.arrow.down.fill" accessibilityDescription:@"Drop Shelf"]
                         imageWithSymbolConfiguration:cfg];
        NSImageView *iconView = [[NSImageView alloc] initWithFrame:NSMakeRect((panelW - 24.0) * 0.5, panelH - 42.0, 24.0, 24.0)];
        iconView.image = tray;
        iconView.contentTintColor = dark ? [NSColor colorWithWhite:0.95 alpha:0.90] : [NSColor colorWithWhite:0.12 alpha:0.86];
        [overlay addSubview:iconView];

        NSTextField *prompt = [NSTextField labelWithString:@"Drop files to hold"];
        prompt.font = [NSFont systemFontOfSize:12.5 weight:NSFontWeightMedium];
        prompt.textColor = dark ? [NSColor colorWithWhite:0.94 alpha:0.88] : [NSColor colorWithWhite:0.12 alpha:0.86];
        prompt.alignment = NSTextAlignmentCenter;
        prompt.frame = NSMakeRect(16.0, 18.0, panelW - 32.0, 18.0);
        [overlay addSubview:prompt];
    } else {
        // Populated Shelf header bar: count + optional Drag All + Clear
        CGFloat headerY = panelH - 28.0;
        NSString *countStr = (self.items.count == 1)
            ? @"Shelf · 1 item"
            : [NSString stringWithFormat:@"Shelf · %lu items", (unsigned long)self.items.count];
        NSTextField *hdr = [NSTextField labelWithString:countStr];
        hdr.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightSemibold];
        hdr.textColor = dark ? [NSColor colorWithWhite:0.92 alpha:0.86] : [NSColor colorWithWhite:0.12 alpha:0.86];
        hdr.frame = NSMakeRect(pad + 4.0, headerY + 2.0, 120.0, 16.0);
        [overlay addSubview:hdr];

        NSButton *clearBtn = [NSButton buttonWithTitle:@"Clear" target:self action:@selector(clearButtonClicked:)];
        clearBtn.bordered = NO;
        clearBtn.font = [NSFont systemFontOfSize:11.0 weight:NSFontWeightMedium];
        clearBtn.contentTintColor = dark ? [NSColor colorWithWhite:0.92 alpha:0.80] : [NSColor colorWithWhite:0.16 alpha:0.80];
        clearBtn.frame = NSMakeRect(panelW - pad - 44.0, headerY + 1.0, 44.0, 18.0);
        [overlay addSubview:clearBtn];

        if (self.items.count >= 2) {
            DKShelfDragAllView *dragAll = [[DKShelfDragAllView alloc]
                initWithFrame:NSMakeRect(panelW - pad - 44.0 - 68.0, headerY + 1.0, 62.0, 18.0)
                         urls:self.items
                         dark:dark];
            dragAll.onDragBegan = ^{
                __strong typeof(weakSelf) s = weakSelf;
                if (s) s.internalDragInProgress = YES;
            };
            dragAll.onDragEnded = ^(BOOL succeeded) {
                __strong typeof(weakSelf) s = weakSelf;
                if (!s) return;
                s.internalDragInProgress = NO;
                if (succeeded) {
                    [s clearAllItems];
                }
            };
            [overlay addSubview:dragAll];
        }

        // Scrollable horizontal strip of held items (above compact bottom action bar)
        CGFloat chipsY = pad + actionBarH;
        CGFloat totalChipsW = self.items.count * kDKShelfChipW + (self.items.count > 1 ? (self.items.count - 1) * gap : 0.0);
        CGFloat visibleW = panelW - 2.0 * pad;
        NSView *chipHost = nil;

        if (totalChipsW > visibleW + 1.0) {
            NSScrollView *sv = [[NSScrollView alloc] initWithFrame:NSMakeRect(pad, chipsY, visibleW, kDKShelfChipH + 6.0)];
            sv.drawsBackground = NO;
            sv.hasHorizontalScroller = YES;
            sv.hasVerticalScroller = NO;
            sv.autohidesScrollers = YES;
            NSView *doc = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, totalChipsW, kDKShelfChipH)];
            sv.documentView = doc;
            [overlay addSubview:sv];
            chipHost = doc;
        } else {
            NSView *holder = [[NSView alloc] initWithFrame:NSMakeRect(pad, chipsY, visibleW, kDKShelfChipH)];
            [overlay addSubview:holder];
            chipHost = holder;
        }

        CGFloat startX = (totalChipsW < visibleW) ? floor((visibleW - totalChipsW) * 0.5) : 0.0;
        for (NSUInteger i = 0; i < self.items.count; ++i) {
            NSURL *u = self.items[i];
            DKShelfItemView *chip = [[DKShelfItemView alloc] initWithURL:u dark:dark];
            chip.frame = NSMakeRect(startX + i * (kDKShelfChipW + gap), 0.0, kDKShelfChipW, kDKShelfChipH);
            chip.selected = [self.selectedItems containsObject:u];
            chip.onHover = ^(NSURL * _Nullable hURL, BOOL entering) {
                __strong typeof(weakSelf) s = weakSelf;
                if (!s) return;
                if (entering) {
                    s.hoveredItemURL = hURL;
                    [s updateQuickLookIfVisible];
                } else if (hURL && [s.hoveredItemURL isEqual:hURL]) {
                    s.hoveredItemURL = nil;
                }
            };
            chip.onSelect = ^(NSURL *selURL, NSEventModifierFlags mods) {
                __strong typeof(weakSelf) s = weakSelf;
                if (!s) return;
                if (mods & (NSEventModifierFlagCommand | NSEventModifierFlagShift)) {
                    if ([s.selectedItems containsObject:selURL]) {
                        [s.selectedItems removeObject:selURL];
                    } else {
                        [s.selectedItems addObject:selURL];
                    }
                } else {
                    [s.selectedItems removeAllObjects];
                    [s.selectedItems addObject:selURL];
                }
                [s rebuildAndPresentAnimated:NO];
                [s updateQuickLookIfVisible];
            };
            chip.onContextMenu = ^NSMenu * _Nullable(NSURL *ctxURL) {
                return [weakSelf contextMenuForURL:ctxURL];
            };
            chip.onRemove = ^(NSURL *remURL) {
                [weakSelf removeFileURL:remURL];
            };
            chip.onDragBegan = ^{
                __strong typeof(weakSelf) s = weakSelf;
                if (s) s.internalDragInProgress = YES;
            };
            chip.onDragEnded = ^(NSURL *draggedURL, BOOL succeeded) {
                __strong typeof(weakSelf) s = weakSelf;
                if (!s) return;
                s.internalDragInProgress = NO;
                if (succeeded) {
                    [s removeFileURL:draggedURL];
                }
            };
            [chipHost addSubview:chip];
        }

        // Compact Drop Shelf 2.0 offline action bar
        NSArray<NSURL *> *actionTargets = [self effectiveActionTargetURLsForContextURL:nil];
        BOOL hasImage = NO;
        NSUInteger pdfOrImg = 0;
        for (NSURL *u in actionTargets) {
            if ([DKDropShelfController isImageURL:u]) hasImage = YES;
            if ([DKDropShelfController isPDFOrImageURL:u]) pdfOrImg++;
        }
        NSMutableArray<NSDictionary *> *barButtons = [NSMutableArray array];
        [barButtons addObject:@{ @"title": @"AirDrop", @"sel": NSStringFromSelector(@selector(barAirDropClicked:)) }];
        [barButtons addObject:@{ @"title": @"ZIP", @"sel": NSStringFromSelector(@selector(barZIPClicked:)) }];
        if (hasImage) {
            [barButtons addObject:@{ @"title": @"No BG", @"sel": NSStringFromSelector(@selector(barRemoveBGClicked:)) }];
        }
        if (pdfOrImg >= 2) {
            [barButtons addObject:@{ @"title": @"PDF", @"sel": NSStringFromSelector(@selector(barMergePDFClicked:)) }];
        }
        [barButtons addObject:@{ @"title": @"Copy", @"sel": NSStringFromSelector(@selector(barCopyPathsClicked:)) }];

        CGFloat btnGap = 5.0;
        CGFloat btnH = 20.0;
        CGFloat btnW = floor(MIN(62.0, (visibleW - btnGap * (barButtons.count - 1)) / (CGFloat)barButtons.count));
        CGFloat totalBarW = btnW * barButtons.count + btnGap * (barButtons.count - 1);
        CGFloat bx = pad + floor((visibleW - totalBarW) * 0.5);
        for (NSDictionary *spec in barButtons) {
            NSButton *b = [NSButton buttonWithTitle:spec[@"title"] target:self action:NSSelectorFromString(spec[@"sel"])];
            b.bordered = NO;
            b.font = [NSFont systemFontOfSize:10.5 weight:NSFontWeightMedium];
            b.contentTintColor = dark ? [NSColor colorWithWhite:0.94 alpha:0.90] : [NSColor colorWithWhite:0.12 alpha:0.88];
            b.wantsLayer = YES;
            b.layer.cornerRadius = btnH * 0.5;
            b.layer.cornerCurve = kCACornerCurveContinuous;
            b.layer.borderWidth = 0.5;
            b.layer.borderColor = dark
                ? [NSColor colorWithWhite:1.0 alpha:0.16].CGColor
                : [NSColor colorWithWhite:0.0 alpha:0.10].CGColor;
            b.layer.backgroundColor = dark
                ? [NSColor colorWithWhite:1.0 alpha:0.12].CGColor
                : [NSColor colorWithWhite:0.0 alpha:0.07].CGColor;
            b.frame = NSMakeRect(bx, pad, btnW, btnH);
            [overlay addSubview:b];
            bx += btnW + btnGap;
        }
        [self installKeyMonitorIfNeeded];
    }

    self.panel.contentView = root;

    BOOL wasVisible = self.visible;
    self.visible = YES;

    BOOL reduceMotion = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    if (animateIn && !reduceMotion) {
        NSRect startF = targetFrame;
        if (orient == DKOrientationBottom) startF.origin.y -= 10.0;
        else if (orient == DKOrientationLeft) startF.origin.x -= 10.0;
        else startF.origin.x += 10.0;

        self.panel.alphaValue = 0.0;
        [self.panel setFrame:startF display:NO];
        [self.panel orderFrontRegardless];
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
            ctx.duration = 0.18;
            ctx.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
            self.panel.animator.alphaValue = 1.0;
            [self.panel.animator setFrame:targetFrame display:YES];
        }];
    } else {
        self.panel.alphaValue = 1.0;
        [self.panel setFrame:targetFrame display:YES];
        [self.panel orderFrontRegardless];
    }

    if (!wasVisible && self.onVisibilityChanged) {
        self.onVisibilityChanged(YES);
    }
}

- (void)dismissAnimated:(BOOL)animated {
    [self closeQuickLookIfOwned];
    [self removeKeyMonitor];
    BOOL wasVisible = self.visible;
    self.visible = NO;
    self.pointerHoveringDropZone = NO;
    self.internalDragInProgress = NO;
    self.hoveredItemURL = nil;

    NSPanel *p = self.panel;
    self.panel = nil;
    if (p) {
        BOOL reduceMotion = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
        if (animated && !reduceMotion && wasVisible) {
            [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
                ctx.duration = 0.16;
                ctx.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseIn];
                p.animator.alphaValue = 0.0;
            } completionHandler:^{
                [p orderOut:nil];
            }];
        } else {
            [p orderOut:nil];
        }
    }
    if (wasVisible && self.onVisibilityChanged) {
        self.onVisibilityChanged(NO);
    }
}

@end
