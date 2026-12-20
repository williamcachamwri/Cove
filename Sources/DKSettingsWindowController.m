#import "DKSettingsWindowController.h"
#import <ApplicationServices/ApplicationServices.h>
#import <Contacts/Contacts.h>
#import <QuartzCore/QuartzCore.h>

#pragma mark - Flipped Scroll Document & Styled Card Views

@interface DKFlippedView : NSView
@end
@implementation DKFlippedView
- (BOOL)isFlipped { return YES; }
@end

@interface DKSettingsCardView : NSView
@end
@implementation DKSettingsCardView
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    BOOL dark = [[self.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]]
                 isEqualToString:NSAppearanceNameDarkAqua];
    NSRect r = NSInsetRect(self.bounds, 0.5, 0.5);
    NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:r xRadius:11.0 yRadius:11.0];
    [(dark ? [NSColor colorWithWhite:1.0 alpha:0.055] : [NSColor colorWithWhite:1.0 alpha:0.78]) setFill];
    [path fill];
    path.lineWidth = 0.75;
    [(dark ? [NSColor colorWithWhite:1.0 alpha:0.11] : [NSColor colorWithWhite:0.0 alpha:0.08]) setStroke];
    [path stroke];
}
@end

@interface DKSettingsSidebarRowView : NSView
@property (nonatomic, assign) DKSettingsTab tab;
@property (nonatomic, assign) BOOL selected;
@property (nonatomic, assign) BOOL hovered;
@property (nonatomic, copy) void (^onSelect)(DKSettingsTab tab);
@property (nonatomic, strong) NSTextField *titleLabel;
@property (nonatomic, strong) NSView *badgeView;
@end

@implementation DKSettingsSidebarRowView

- (instancetype)initWithTab:(DKSettingsTab)tab
                      title:(NSString *)title
                 symbolName:(NSString *)symbolName
                 badgeColor:(NSColor *)badgeColor {
    self = [super initWithFrame:NSMakeRect(0, 0, 196, 34)];
    if (self) {
        _tab = tab;
        self.wantsLayer = YES;
        self.layer.cornerRadius = 8.0;
        self.layer.cornerCurve = kCACornerCurveContinuous;

        NSView *badge = [[NSView alloc] initWithFrame:NSMakeRect(8, 5, 24, 24)];
        badge.wantsLayer = YES;
        badge.layer.cornerRadius = 6.0;
        badge.layer.cornerCurve = kCACornerCurveContinuous;
        badge.layer.backgroundColor = badgeColor.CGColor;
        [self addSubview:badge];
        _badgeView = badge;

        NSImageView *iv = [[NSImageView alloc] initWithFrame:NSMakeRect(4, 4, 16, 16)];
        NSImage *sym = [NSImage imageWithSystemSymbolName:symbolName accessibilityDescription:title];
        NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:12.0 weight:NSFontWeightSemibold];
        iv.image = [sym imageWithSymbolConfiguration:cfg];
        iv.contentTintColor = NSColor.whiteColor;
        [badge addSubview:iv];

        NSTextField *lbl = [NSTextField labelWithString:title];
        lbl.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightMedium];
        lbl.textColor = NSColor.labelColor;
        lbl.frame = NSMakeRect(40, 8, 148, 18);
        lbl.lineBreakMode = NSLineBreakByTruncatingTail;
        [self addSubview:lbl];
        _titleLabel = lbl;
    }
    return self;
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *ta in self.trackingAreas) [self removeTrackingArea:ta];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:self.bounds
                                                       options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow
                                                         owner:self
                                                      userInfo:nil]];
}

- (void)mouseEntered:(NSEvent *)event { (void)event; self.hovered = YES; [self refreshBackground]; }
- (void)mouseExited:(NSEvent *)event  { (void)event; self.hovered = NO;  [self refreshBackground]; }
- (void)mouseDown:(NSEvent *)event    { (void)event; if (self.onSelect) self.onSelect(self.tab); }

- (void)setSelected:(BOOL)selected {
    _selected = selected;
    [self refreshBackground];
}

- (void)refreshBackground {
    BOOL dark = [[self.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]]
                 isEqualToString:NSAppearanceNameDarkAqua];
    if (self.selected) {
        self.layer.backgroundColor = [NSColor.controlAccentColor colorWithAlphaComponent:(dark ? 0.24 : 0.16)].CGColor;
        self.titleLabel.textColor = dark ? NSColor.whiteColor : NSColor.controlAccentColor;
    } else if (self.hovered) {
        self.layer.backgroundColor = (dark ? [NSColor colorWithWhite:1.0 alpha:0.06] : [NSColor colorWithWhite:0.0 alpha:0.045]).CGColor;
        self.titleLabel.textColor = NSColor.labelColor;
    } else {
        self.layer.backgroundColor = NSColor.clearColor.CGColor;
        self.titleLabel.textColor = NSColor.labelColor;
    }
}

@end

@interface DKSettingsProfileHeaderView : NSView
@property (nonatomic, copy) void (^onClick)(void);
@property (nonatomic, assign) BOOL hovered;
@property (nonatomic, assign) BOOL selected;
@end

@implementation DKSettingsProfileHeaderView

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.wantsLayer = YES;
        self.layer.cornerRadius = 10.0;
        self.layer.cornerCurve = kCACornerCurveContinuous;

        NSImageView *iconView = [[NSImageView alloc] initWithFrame:NSMakeRect(8, 8, 38, 38)];
        iconView.image = NSApp.applicationIconImage;
        iconView.imageScaling = NSImageScaleProportionallyUpOrDown;
        [self addSubview:iconView];

        NSTextField *nameLbl = [NSTextField labelWithString:@"Cove"];
        NSFont *rf = [NSFont systemFontOfSize:14.0 weight:NSFontWeightBold];
        NSFontDescriptor *rd = [rf.fontDescriptor fontDescriptorWithDesign:NSFontDescriptorSystemDesignRounded];
        if (rd) rf = [NSFont fontWithDescriptor:rd size:14.0] ?: rf;
        nameLbl.font = rf;
        nameLbl.textColor = NSColor.labelColor;
        nameLbl.frame = NSMakeRect(54, 27, 134, 18);
        [self addSubview:nameLbl];

        NSView *dot = [[NSView alloc] initWithFrame:NSMakeRect(55, 13, 7, 7)];
        dot.wantsLayer = YES;
        dot.layer.cornerRadius = 3.5;
        dot.layer.backgroundColor = [NSColor colorWithSRGBRed:0.20 green:0.78 blue:0.35 alpha:1.0].CGColor;
        [self addSubview:dot];

        NSTextField *subLbl = [NSTextField labelWithString:@"v1.0 · Stable"];
        subLbl.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightRegular];
        subLbl.textColor = NSColor.secondaryLabelColor;
        subLbl.frame = NSMakeRect(66, 9, 122, 15);
        [self addSubview:subLbl];
    }
    return self;
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *ta in self.trackingAreas) [self removeTrackingArea:ta];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:self.bounds
                                                       options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow
                                                         owner:self
                                                      userInfo:nil]];
}

- (void)mouseEntered:(NSEvent *)e { (void)e; self.hovered = YES; [self refreshBg]; }
- (void)mouseExited:(NSEvent *)e  { (void)e; self.hovered = NO;  [self refreshBg]; }
- (void)mouseDown:(NSEvent *)e    { (void)e; if (self.onClick) self.onClick(); }

- (void)setSelected:(BOOL)selected {
    _selected = selected;
    [self refreshBg];
}

- (void)refreshBg {
    BOOL dark = [[self.effectiveAppearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameDarkAqua, NSAppearanceNameAqua]]
                 isEqualToString:NSAppearanceNameDarkAqua];
    if (self.selected) {
        self.layer.backgroundColor = [NSColor.controlAccentColor colorWithAlphaComponent:(dark ? 0.22 : 0.14)].CGColor;
    } else if (self.hovered) {
        self.layer.backgroundColor = (dark ? [NSColor colorWithWhite:1.0 alpha:0.06] : [NSColor colorWithWhite:0.0 alpha:0.045]).CGColor;
    } else {
        self.layer.backgroundColor = NSColor.clearColor.CGColor;
    }
}

@end

#pragma mark - DKSettingsWindowController

static NSToolbarItemIdentifier const DKToolbarBackForwardID = @"DKToolbarBackForward";

@interface DKSettingsWindowController ()
@property (nonatomic, weak, readwrite) DKDockBarController *dockController;
@property (nonatomic, assign, readwrite) DKSettingsTab selectedTab;
@property (nonatomic, strong) NSMutableArray<NSNumber *> *backStack;
@property (nonatomic, strong) NSMutableArray<NSNumber *> *forwardStack;
@property (nonatomic, strong) NSSegmentedControl *navSegment;
@property (nonatomic, strong) NSSearchField *searchField;
@property (nonatomic, strong) DKSettingsProfileHeaderView *profileHeader;
@property (nonatomic, strong) NSArray<DKSettingsSidebarRowView *> *sidebarRows;
@property (nonatomic, strong) NSScrollView *detailScrollView;
@property (nonatomic, strong) DKFlippedView *detailDocView;
@property (nonatomic, assign) BOOL previewingMessagesPill;

// Live readout references on active detail page
@property (nonatomic, weak, nullable) NSTextField *tileSizeValueLabel;
@property (nonatomic, weak, nullable) NSTextField *largeSizeValueLabel;
@property (nonatomic, weak, nullable) NSTextField *autohideDelayValueLabel;
@end

@implementation DKSettingsWindowController

- (instancetype)initWithDockController:(DKDockBarController *)dockController {
    NSRect frame = NSMakeRect(0, 0, 800, 620);
    NSWindow *win = [[NSWindow alloc] initWithContentRect:frame
                                                styleMask:NSWindowStyleMaskTitled |
                                                          NSWindowStyleMaskClosable |
                                                          NSWindowStyleMaskMiniaturizable |
                                                          NSWindowStyleMaskResizable |
                                                          NSWindowStyleMaskFullSizeContentView
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    self = [super initWithWindow:win];
    if (self) {
        _dockController = dockController;
        _selectedTab = DKSettingsTabAppearance;
        _backStack = [NSMutableArray array];
        _forwardStack = [NSMutableArray array];

        win.minSize = NSMakeSize(720, 520);
        win.title = @"Cove Settings";
        win.titlebarAppearsTransparent = YES;
        win.titleVisibility = NSWindowTitleHidden;
        win.toolbarStyle = NSWindowToolbarStyleUnified;
        win.releasedWhenClosed = NO;

        NSToolbar *tb = [[NSToolbar alloc] initWithIdentifier:@"CoveSettingsToolbar"];
        tb.delegate = self;
        tb.displayMode = NSToolbarDisplayModeIconOnly;
        win.toolbar = tb;

        [self buildLayout];
        [self selectTab:DKSettingsTabAppearance recordHistory:NO];

        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(appDidBecomeActive:)
                                                   name:NSApplicationDidBecomeActiveNotification
                                                 object:nil];
    }
    return self;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)appDidBecomeActive:(NSNotification *)note {
    (void)note;
    if (self.window.isVisible) {
        [self refreshLiveState];
    }
}

#pragma mark - Toolbar (Snapzy Back / Forward History)

- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar {
    (void)toolbar;
    return @[DKToolbarBackForwardID, NSToolbarFlexibleSpaceItemIdentifier];
}

- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar {
    (void)toolbar;
    return @[DKToolbarBackForwardID, NSToolbarFlexibleSpaceItemIdentifier];
}

- (nullable NSToolbarItem *)toolbar:(NSToolbar *)toolbar
              itemForItemIdentifier:(NSToolbarItemIdentifier)itemIdentifier
          willBeInsertedIntoToolbar:(BOOL)flag {
    (void)toolbar; (void)flag;
    if ([itemIdentifier isEqualToString:DKToolbarBackForwardID]) {
        NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:itemIdentifier];
        NSSegmentedControl *seg = [NSSegmentedControl segmentedControlWithImages:@[
            [NSImage imageWithSystemSymbolName:@"chevron.left" accessibilityDescription:@"Back"],
            [NSImage imageWithSystemSymbolName:@"chevron.right" accessibilityDescription:@"Forward"],
        ] trackingMode:NSSegmentSwitchTrackingMomentary target:self action:@selector(historySegmentClicked:)];
        seg.segmentStyle = NSSegmentStyleSeparated;
        [seg setEnabled:NO forSegment:0];
        [seg setEnabled:NO forSegment:1];
        self.navSegment = seg;
        item.view = seg;
        item.label = @"Navigation";
        return item;
    }
    return nil;
}

- (void)historySegmentClicked:(NSSegmentedControl *)sender {
    if (sender.selectedSegment == 0 && self.backStack.count > 0) {
        [self.forwardStack addObject:@(self.selectedTab)];
        DKSettingsTab prev = (DKSettingsTab)self.backStack.lastObject.integerValue;
        [self.backStack removeLastObject];
        [self selectTab:prev recordHistory:NO];
    } else if (sender.selectedSegment == 1 && self.forwardStack.count > 0) {
        [self.backStack addObject:@(self.selectedTab)];
        DKSettingsTab next = (DKSettingsTab)self.forwardStack.lastObject.integerValue;
        [self.forwardStack removeLastObject];
        [self selectTab:next recordHistory:NO];
    }
    [self updateHistoryButtons];
}

- (void)updateHistoryButtons {
    [self.navSegment setEnabled:(self.backStack.count > 0) forSegment:0];
    [self.navSegment setEnabled:(self.forwardStack.count > 0) forSegment:1];
}

#pragma mark - Split Layout (Fixed 220pt Snapzy Sidebar + Scrollable Detail Pane)

- (void)buildLayout {
    NSView *root = self.window.contentView;
    root.wantsLayer = YES;

    // 1. Fixed 220pt Sidebar with native Liquid Glass / Sidebar material extending behind traffic lights
    NSVisualEffectView *sidebar = [[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0, 0, 220, 620)];
    sidebar.material = NSVisualEffectMaterialSidebar;
    sidebar.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    sidebar.state = NSVisualEffectStateFollowsWindowActiveState;
    sidebar.autoresizingMask = NSViewHeightSizable | NSViewMaxXMargin;
    [root addSubview:sidebar];

    // Hairline vertical divider between sidebar and detail pane
    NSBox *vSep = [[NSBox alloc] initWithFrame:NSMakeRect(220, 0, 1, 620)];
    vSep.boxType = NSBoxSeparator;
    vSep.autoresizingMask = NSViewHeightSizable | NSViewMaxXMargin;
    [root addSubview:vSep];

    // Sidebar stack (anchored from top via flipped container)
    DKFlippedView *sideContent = [[DKFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 220, 620)];
    sideContent.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [sidebar addSubview:sideContent];

    // Capsule Search Field cleanly below macOS traffic lights & icon-only toolbar (Snapzy style)
    NSSearchField *sf = [[NSSearchField alloc] initWithFrame:NSMakeRect(12, 54, 196, 28)];
    sf.placeholderString = NSLocalizedString(@"Search", nil);
    sf.delegate = self;
    sf.focusRingType = NSFocusRingTypeNone;
    sf.sendsSearchStringImmediately = YES;
    [sideContent addSubview:sf];
    self.searchField = sf;

    // Snapzy Profile Header Card (38pt Cove icon + "Cove" + green "v1.0 · Stable")
    DKSettingsProfileHeaderView *profile = [[DKSettingsProfileHeaderView alloc] initWithFrame:NSMakeRect(12, 94, 196, 54)];
    __weak typeof(self) weakSelf = self;
    profile.onClick = ^{
        [weakSelf selectTab:DKSettingsTabAbout recordHistory:YES];
    };
    [sideContent addSubview:profile];
    self.profileHeader = profile;

    NSBox *hSep = [[NSBox alloc] initWithFrame:NSMakeRect(16, 156, 188, 1)];
    hSep.boxType = NSBoxSeparator;
    [sideContent addSubview:hSep];

    // Colored Squircle Icon Rows
    struct { DKSettingsTab tab; NSString *title; NSString *sym; CGFloat r, g, b; } defs[] = {
        { DKSettingsTabAppearance,  @"Appearance",  @"dock.rectangle",   0.04, 0.52, 1.00 },
        { DKSettingsTabBehavior,    @"Behavior",    @"sparkles",         1.00, 0.62, 0.04 },
        { DKSettingsTabMiniPlayer,  @"Mini Player", @"music.note",       1.00, 0.22, 0.37 },
        { DKSettingsTabMessages,    @"Messages",    @"message.fill",     0.19, 0.82, 0.35 },
        { DKSettingsTabPermissions, @"Permissions", @"lock.shield.fill", 0.37, 0.36, 0.90 },
        { DKSettingsTabAbout,       @"About",       @"info.circle.fill", 0.05, 0.56, 0.76 },
    };

    NSMutableArray<DKSettingsSidebarRowView *> *rows = [NSMutableArray array];
    CGFloat y = 166.0;
    for (size_t i = 0; i < sizeof(defs) / sizeof(defs[0]); ++i) {
        NSColor *col = [NSColor colorWithSRGBRed:defs[i].r green:defs[i].g blue:defs[i].b alpha:1.0];
        DKSettingsSidebarRowView *row = [[DKSettingsSidebarRowView alloc] initWithTab:defs[i].tab
                                                                                title:NSLocalizedString(defs[i].title, nil)
                                                                           symbolName:defs[i].sym
                                                                           badgeColor:col];
        row.frame = NSMakeRect(12, y, 196, 34);
        row.onSelect = ^(DKSettingsTab t) {
            [weakSelf selectTab:t recordHistory:YES];
        };
        [sideContent addSubview:row];
        [rows addObject:row];
        y += 38.0;
    }
    self.sidebarRows = rows;

    // 2. Right Detail Pane
    NSVisualEffectView *detailBg = [[NSVisualEffectView alloc] initWithFrame:NSMakeRect(221, 0, 579, 620)];
    detailBg.material = NSVisualEffectMaterialWindowBackground;
    detailBg.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    detailBg.state = NSVisualEffectStateFollowsWindowActiveState;
    detailBg.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [root addSubview:detailBg];

    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 579, 588)];
    scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    scroll.drawsBackground = NO;
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.borderType = NSNoBorder;

    DKFlippedView *doc = [[DKFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 579, 588)];
    doc.autoresizingMask = NSViewWidthSizable;
    scroll.documentView = doc;
    [detailBg addSubview:scroll];

    self.detailScrollView = scroll;
    self.detailDocView = doc;
}

#pragma mark - Search Filter

- (void)controlTextDidChange:(NSNotification *)obj {
    if (obj.object != self.searchField) return;
    NSString *q = [self.searchField.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].lowercaseString;
    NSDictionary<NSNumber *, NSString *> *keywords = @{
        @(DKSettingsTabAppearance):  @"appearance dock position bottom left right size magnification tile",
        @(DKSettingsTabBehavior):    @"behavior genie scale suck minimize autohide delay bounce recent indicator",
        @(DKSettingsTabMiniPlayer):  @"mini player music now playing song artwork like heart soda spotify",
        @(DKSettingsTabMessages):    @"messages imessage unread avatars pill contacts chat",
        @(DKSettingsTabPermissions): @"permissions accessibility screen recording full disk access contacts privacy",
        @(DKSettingsTabAbout):       @"about cove version onboarding tour import reset",
    };

    CGFloat y = 166.0;
    DKSettingsSidebarRowView *firstVisible = nil;
    for (DKSettingsSidebarRowView *row in self.sidebarRows) {
        NSString *kw = keywords[@(row.tab)] ?: @"";
        BOOL match = (q.length == 0 || [kw containsString:q]);
        row.hidden = !match;
        if (match) {
            row.frame = NSMakeRect(12, y, 196, 34);
            y += 38.0;
            if (!firstVisible) firstVisible = row;
        }
    }
    if (q.length > 0 && firstVisible && firstVisible.tab != self.selectedTab) {
        [self selectTab:firstVisible.tab recordHistory:NO];
    }
}

#pragma mark - Navigation & Public API

- (void)showSettingsWindowSelectingTab:(DKSettingsTab)tab {
    [self selectTab:tab recordHistory:NO];
    [self.window center];
    [NSApp activate];
    [self showWindow:nil];
    [self.window makeKeyAndOrderFront:nil];
}

- (void)selectTab:(DKSettingsTab)tab recordHistory:(BOOL)recordHistory {
    if (recordHistory && tab != self.selectedTab) {
        [self.backStack addObject:@(self.selectedTab)];
        [self.forwardStack removeAllObjects];
    }
    self.selectedTab = tab;
    [self updateHistoryButtons];

    for (DKSettingsSidebarRowView *row in self.sidebarRows) {
        row.selected = (row.tab == tab);
    }
    self.profileHeader.selected = (tab == DKSettingsTabAbout);

    [self rebuildDetailPage];
}

- (void)refreshLiveState {
    [self rebuildDetailPage];
}

#pragma mark - Snapzy Page Hero & Grouped Card Builders

- (NSFont *)roundedFontOfSize:(CGFloat)pt weight:(NSFontWeight)w {
    NSFont *f = [NSFont systemFontOfSize:pt weight:w];
    NSFontDescriptor *d = [f.fontDescriptor fontDescriptorWithDesign:NSFontDescriptorSystemDesignRounded];
    return d ? ([NSFont fontWithDescriptor:d size:pt] ?: f) : f;
}

- (CGFloat)addPageHeroInView:(NSView *)parent
                  symbolName:(NSString *)symbolName
                 accentColor:(NSColor *)accentColor
                       title:(NSString *)title
                    subtitle:(NSString *)subtitle
                  columnWidth:(CGFloat)colW
                     originX:(CGFloat)ox {
    CGFloat y = 8.0;
    CGFloat iconSz = 56.0;
    NSView *heroTile = [[NSView alloc] initWithFrame:NSMakeRect(ox + floor((colW - iconSz) * 0.5), y, iconSz, iconSz)];
    heroTile.wantsLayer = YES;
    heroTile.layer.cornerRadius = 14.0;
    heroTile.layer.cornerCurve = kCACornerCurveContinuous;
    heroTile.layer.backgroundColor = [accentColor colorWithAlphaComponent:0.16].CGColor;
    heroTile.layer.borderWidth = 0.75;
    heroTile.layer.borderColor = [accentColor colorWithAlphaComponent:0.32].CGColor;
    [parent addSubview:heroTile];

    NSImageView *iv = [[NSImageView alloc] initWithFrame:NSMakeRect(11, 11, 34, 34)];
    NSImage *sym = [NSImage imageWithSystemSymbolName:symbolName accessibilityDescription:title];
    NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:24.0 weight:NSFontWeightMedium];
    iv.image = [sym imageWithSymbolConfiguration:cfg];
    iv.contentTintColor = accentColor;
    [heroTile addSubview:iv];
    y += iconSz + 10.0;

    NSTextField *tLbl = [NSTextField labelWithString:title];
    tLbl.font = [self roundedFontOfSize:22.0 weight:NSFontWeightBold];
    tLbl.alignment = NSTextAlignmentCenter;
    tLbl.textColor = NSColor.labelColor;
    tLbl.frame = NSMakeRect(ox, y, colW, 26);
    [parent addSubview:tLbl];
    y += 28.0;

    NSTextField *sLbl = [NSTextField wrappingLabelWithString:subtitle];
    sLbl.font = [NSFont systemFontOfSize:12.5 weight:NSFontWeightRegular];
    sLbl.alignment = NSTextAlignmentCenter;
    sLbl.textColor = NSColor.secondaryLabelColor;
    CGFloat subW = MIN(colW, 440.0);
    sLbl.frame = NSMakeRect(ox + floor((colW - subW) * 0.5), y, subW, 32);
    [parent addSubview:sLbl];
    y += 38.0;
    return y;
}

- (CGFloat)addSectionHeader:(NSString *)title inView:(NSView *)parent x:(CGFloat)x y:(CGFloat)y width:(CGFloat)w {
    NSTextField *hdr = [NSTextField labelWithString:title];
    hdr.font = [NSFont systemFontOfSize:12.0 weight:NSFontWeightSemibold];
    hdr.textColor = NSColor.secondaryLabelColor;
    hdr.frame = NSMakeRect(x + 6.0, y, w - 12.0, 16.0);
    [parent addSubview:hdr];
    return y + 22.0;
}

- (void)addDividerInCard:(NSView *)card atY:(CGFloat)y width:(CGFloat)w {
    NSBox *sep = [[NSBox alloc] initWithFrame:NSMakeRect(16, y, w - 32, 1)];
    sep.boxType = NSBoxSeparator;
    [card addSubview:sep];
}

- (CGFloat)addToggleRowInCard:(NSView *)card
                            y:(CGFloat)y
                        width:(CGFloat)w
                        title:(NSString *)title
                     subtitle:(nullable NSString *)subtitle
                           on:(BOOL)isOn
                       action:(SEL)action {
    CGFloat rowH = subtitle.length > 0 ? 54.0 : 44.0;
    NSTextField *t = [NSTextField labelWithString:title];
    t.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightMedium];
    t.textColor = NSColor.labelColor;
    t.frame = NSMakeRect(16, subtitle.length > 0 ? y + 9.0 : y + 13.0, w - 92.0, 18.0);
    [card addSubview:t];

    if (subtitle.length > 0) {
        NSTextField *sub = [NSTextField labelWithString:subtitle];
        sub.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightRegular];
        sub.textColor = NSColor.secondaryLabelColor;
        sub.frame = NSMakeRect(16, y + 29.0, w - 92.0, 16.0);
        sub.lineBreakMode = NSLineBreakByTruncatingTail;
        [card addSubview:sub];
    }

    NSSwitch *sw = [[NSSwitch alloc] initWithFrame:NSMakeRect(w - 56.0, y + floor((rowH - 24.0) * 0.5), 40, 24)];
    sw.state = isOn ? NSControlStateValueOn : NSControlStateValueOff;
    sw.target = self;
    sw.action = action;
    [card addSubview:sw];
    return y + rowH;
}

- (CGFloat)addSliderRowInCard:(NSView *)card
                            y:(CGFloat)y
                        width:(CGFloat)w
                        title:(NSString *)title
                          min:(double)minVal
                          max:(double)maxVal
                        value:(double)val
                  valueString:(NSString *)valStr
                     outLabel:(NSTextField * _Nullable * _Nullable)outLbl
                       action:(SEL)action {
    CGFloat rowH = 56.0;
    NSTextField *t = [NSTextField labelWithString:title];
    t.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightMedium];
    t.textColor = NSColor.labelColor;
    t.frame = NSMakeRect(16, y + 8.0, w - 110.0, 18.0);
    [card addSubview:t];

    NSTextField *v = [NSTextField labelWithString:valStr];
    v.font = [NSFont monospacedDigitSystemFontOfSize:12.0 weight:NSFontWeightMedium];
    v.textColor = NSColor.secondaryLabelColor;
    v.alignment = NSTextAlignmentRight;
    v.frame = NSMakeRect(w - 92.0, y + 8.0, 76.0, 18.0);
    [card addSubview:v];
    if (outLbl) *outLbl = v;

    NSSlider *sl = [NSSlider sliderWithValue:val minValue:minVal maxValue:maxVal target:self action:action];
    sl.continuous = YES;
    sl.frame = NSMakeRect(16, y + 30.0, w - 32.0, 20.0);
    [card addSubview:sl];
    return y + rowH;
}

- (CGFloat)addPermissionRowInCard:(NSView *)card
                                y:(CGFloat)y
                            width:(CGFloat)w
                            title:(NSString *)title
                         subtitle:(NSString *)subtitle
                          granted:(BOOL)granted
                           action:(SEL)action {
    CGFloat rowH = 60.0;
    NSTextField *t = [NSTextField labelWithString:title];
    t.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightMedium];
    t.textColor = NSColor.labelColor;
    t.frame = NSMakeRect(16, y + 10.0, w - 150.0, 18.0);
    [card addSubview:t];

    NSTextField *sub = [NSTextField labelWithString:subtitle];
    sub.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightRegular];
    sub.textColor = NSColor.secondaryLabelColor;
    sub.frame = NSMakeRect(16, y + 30.0, w - 150.0, 18.0);
    sub.lineBreakMode = NSLineBreakByTruncatingTail;
    [card addSubview:sub];

    if (granted) {
        NSView *pill = [[NSView alloc] initWithFrame:NSMakeRect(w - 102.0, y + 17.0, 86.0, 26.0)];
        pill.wantsLayer = YES;
        pill.layer.cornerRadius = 13.0;
        pill.layer.backgroundColor = [[NSColor colorWithSRGBRed:0.19 green:0.82 blue:0.35 alpha:1.0] colorWithAlphaComponent:0.16].CGColor;
        [card addSubview:pill];

        NSImageView *chk = [[NSImageView alloc] initWithFrame:NSMakeRect(9, 6, 14, 14)];
        chk.image = [NSImage imageWithSystemSymbolName:@"checkmark.circle.fill" accessibilityDescription:@"Allowed"];
        chk.contentTintColor = [NSColor colorWithSRGBRed:0.19 green:0.82 blue:0.35 alpha:1.0];
        [pill addSubview:chk];

        NSTextField *ok = [NSTextField labelWithString:NSLocalizedString(@"Allowed", nil)];
        ok.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightSemibold];
        ok.textColor = [NSColor colorWithSRGBRed:0.19 green:0.82 blue:0.35 alpha:1.0];
        ok.frame = NSMakeRect(27, 5, 54, 16);
        [pill addSubview:ok];
    } else {
        NSButton *btn = [NSButton buttonWithTitle:NSLocalizedString(@"Open Settings", nil) target:self action:action];
        btn.bezelStyle = NSBezelStyleRounded;
        btn.controlSize = NSControlSizeRegular;
        btn.frame = NSMakeRect(w - 128.0, y + 15.0, 112.0, 28.0);
        [card addSubview:btn];
    }
    return y + rowH;
}

#pragma mark - Rebuild Active Detail Tab

- (void)rebuildDetailPage {
    for (NSView *sub in [self.detailDocView.subviews copy]) {
        [sub removeFromSuperview];
    }
    self.tileSizeValueLabel = nil;
    self.largeSizeValueLabel = nil;
    self.autohideDelayValueLabel = nil;

    DKPreferences *prefs = self.dockController.model.preferences;
    CGFloat docW = MAX(520.0, NSWidth(self.detailScrollView.bounds));
    CGFloat colW = MIN(508.0, docW - 56.0);
    CGFloat ox = floor((docW - colW) * 0.5);
    CGFloat y = 0.0;

    switch (self.selectedTab) {
        case DKSettingsTabAppearance: {
            y = [self addPageHeroInView:self.detailDocView
                             symbolName:@"dock.rectangle"
                            accentColor:[NSColor colorWithSRGBRed:0.04 green:0.52 blue:1.0 alpha:1.0]
                                  title:NSLocalizedString(@"Appearance", nil)
                               subtitle:NSLocalizedString(@"Tune Cove's position, Liquid Glass sizing, and Apple fisheye magnification.", nil)
                            columnWidth:colW
                                originX:ox];

            y = [self addSectionHeader:NSLocalizedString(@"POSITION & SIZE", nil) inView:self.detailDocView x:ox y:y width:colW];
            DKSettingsCardView *card1 = [[DKSettingsCardView alloc] initWithFrame:NSMakeRect(ox, y, colW, 214)];
            [self.detailDocView addSubview:card1];
            CGFloat cy = 0.0;

            // Position on screen segmented row
            NSTextField *posLbl = [NSTextField labelWithString:NSLocalizedString(@"Position on Screen", nil)];
            posLbl.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightMedium];
            posLbl.frame = NSMakeRect(16, 14, 180, 18);
            [card1 addSubview:posLbl];

            NSSegmentedControl *posSeg = [NSSegmentedControl segmentedControlWithLabels:@[
                NSLocalizedString(@"Left", nil),
                NSLocalizedString(@"Bottom", nil),
                NSLocalizedString(@"Right", nil),
            ] trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(orientationChanged:)];
            posSeg.selectedSegment = (prefs.orientation == DKOrientationLeft) ? 0 : (prefs.orientation == DKOrientationRight ? 2 : 1);
            posSeg.frame = NSMakeRect(colW - 226.0, 10, 210, 26);
            [card1 addSubview:posSeg];
            cy = 46.0;
            [self addDividerInCard:card1 atY:cy width:colW];

            NSTextField *tsLbl = nil;
            cy = [self addSliderRowInCard:card1 y:cy width:colW
                                    title:NSLocalizedString(@"Icon Size", nil)
                                      min:28.0 max:96.0 value:prefs.tileSize
                              valueString:[NSString stringWithFormat:@"%.0f pt", prefs.tileSize]
                                 outLabel:&tsLbl
                                   action:@selector(tileSizeSliderChanged:)];
            self.tileSizeValueLabel = tsLbl;
            [self addDividerInCard:card1 atY:cy width:colW];

            cy = [self addToggleRowInCard:card1 y:cy width:colW
                                    title:NSLocalizedString(@"Magnification", nil)
                                 subtitle:NSLocalizedString(@"Smooth sine-integrated fisheye wave on hover", nil)
                                       on:prefs.magnification
                                   action:@selector(magnificationToggled:)];
            [self addDividerInCard:card1 atY:cy width:colW];

            NSTextField *lsLbl = nil;
            cy = [self addSliderRowInCard:card1 y:cy width:colW
                                    title:NSLocalizedString(@"Magnified Size", nil)
                                      min:44.0 max:128.0 value:prefs.largeSize
                              valueString:[NSString stringWithFormat:@"%.0f pt", prefs.largeSize]
                                 outLabel:&lsLbl
                                   action:@selector(largeSizeSliderChanged:)];
            self.largeSizeValueLabel = lsLbl;

            card1.frame = NSMakeRect(ox, y, colW, cy);
            y += cy + 20.0;

            y = [self addSectionHeader:NSLocalizedString(@"INDICATORS & RECENTS", nil) inView:self.detailDocView x:ox y:y width:colW];
            DKSettingsCardView *card2 = [[DKSettingsCardView alloc] initWithFrame:NSMakeRect(ox, y, colW, 134)];
            [self.detailDocView addSubview:card2];
            cy = 0.0;
            cy = [self addToggleRowInCard:card2 y:cy width:colW
                                    title:NSLocalizedString(@"Show Indicators for Open Apps", nil)
                                 subtitle:nil
                                       on:prefs.showProcessIndicators
                                   action:@selector(indicatorsToggled:)];
            [self addDividerInCard:card2 atY:cy width:colW];
            cy = [self addToggleRowInCard:card2 y:cy width:colW
                                    title:NSLocalizedString(@"Show Suggested and Recent Apps", nil)
                                 subtitle:nil
                                       on:prefs.showRecents
                                   action:@selector(recentsToggled:)];
            [self addDividerInCard:card2 atY:cy width:colW];
            cy = [self addToggleRowInCard:card2 y:cy width:colW
                                    title:NSLocalizedString(@"Dim Hidden Application Icons", nil)
                                 subtitle:NSLocalizedString(@"Off by default so minimized apps stay crisp", nil)
                                       on:prefs.showHidden
                                   action:@selector(showHiddenToggled:)];
            card2.frame = NSMakeRect(ox, y, colW, cy);
            y += cy + 24.0;
            break;
        }

        case DKSettingsTabBehavior: {
            y = [self addPageHeroInView:self.detailDocView
                             symbolName:@"sparkles"
                            accentColor:[NSColor colorWithSRGBRed:1.0 green:0.62 blue:0.04 alpha:1.0]
                                  title:NSLocalizedString(@"Behavior", nil)
                               subtitle:NSLocalizedString(@"Configure Metal Genie/Scale/Suck minimize physics, autohide timing, and launch bounce.", nil)
                            columnWidth:colW
                                originX:ox];

            y = [self addSectionHeader:NSLocalizedString(@"WINDOW MINIMIZE", nil) inView:self.detailDocView x:ox y:y width:colW];
            DKSettingsCardView *card1 = [[DKSettingsCardView alloc] initWithFrame:NSMakeRect(ox, y, colW, 110)];
            [self.detailDocView addSubview:card1];
            CGFloat cy = 0.0;

            NSTextField *effLbl = [NSTextField labelWithString:NSLocalizedString(@"Minimize Effect", nil)];
            effLbl.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightMedium];
            effLbl.frame = NSMakeRect(16, 14, 180, 18);
            [card1 addSubview:effLbl];

            NSSegmentedControl *effSeg = [NSSegmentedControl segmentedControlWithLabels:@[
                NSLocalizedString(@"Genie", nil),
                NSLocalizedString(@"Scale", nil),
                NSLocalizedString(@"Suck", nil),
            ] trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(minimizeEffectChanged:)];
            effSeg.selectedSegment = (NSInteger)prefs.minimizeEffect;
            effSeg.frame = NSMakeRect(colW - 226.0, 10, 210, 26);
            [card1 addSubview:effSeg];
            cy = 46.0;
            [self addDividerInCard:card1 atY:cy width:colW];

            cy = [self addToggleRowInCard:card1 y:cy width:colW
                                    title:NSLocalizedString(@"Minimize Windows into App Icon", nil)
                                 subtitle:NSLocalizedString(@"Fold windows straight into their app tile instead of a separate thumbnail", nil)
                                       on:prefs.minimizeToApplication
                                   action:@selector(minToAppToggled:)];
            card1.frame = NSMakeRect(ox, y, colW, cy);
            y += cy + 20.0;

            y = [self addSectionHeader:NSLocalizedString(@"AUTOHIDE & MOTION", nil) inView:self.detailDocView x:ox y:y width:colW];
            DKSettingsCardView *card2 = [[DKSettingsCardView alloc] initWithFrame:NSMakeRect(ox, y, colW, 180)];
            [self.detailDocView addSubview:card2];
            cy = 0.0;
            cy = [self addToggleRowInCard:card2 y:cy width:colW
                                    title:NSLocalizedString(@"Automatically Hide and Show Cove", nil)
                                 subtitle:nil
                                       on:prefs.autohide
                                   action:@selector(autohideToggled:)];
            [self addDividerInCard:card2 atY:cy width:colW];
            NSTextField *adLbl = nil;
            cy = [self addSliderRowInCard:card2 y:cy width:colW
                                    title:NSLocalizedString(@"Auto-Hide Delay", nil)
                                      min:0.0 max:1.0 value:prefs.autohideDelay
                              valueString:[NSString stringWithFormat:@"%.2f s", prefs.autohideDelay]
                                 outLabel:&adLbl
                                   action:@selector(autohideDelayChanged:)];
            self.autohideDelayValueLabel = adLbl;
            [self addDividerInCard:card2 atY:cy width:colW];
            cy = [self addToggleRowInCard:card2 y:cy width:colW
                                    title:NSLocalizedString(@"Animate Opening Applications", nil)
                                 subtitle:NSLocalizedString(@"Parabolic launch bounce for cold app launches", nil)
                                       on:prefs.launchAnimation
                                   action:@selector(launchAnimToggled:)];
            [self addDividerInCard:card2 atY:cy width:colW];
            cy = [self addToggleRowInCard:card2 y:cy width:colW
                                    title:NSLocalizedString(@"Press Scale Bounce", nil)
                                 subtitle:NSLocalizedString(@"1.2x spring press feedback when clicking icons", nil)
                                       on:prefs.enablePressScale
                                   action:@selector(pressScaleToggled:)];
            card2.frame = NSMakeRect(ox, y, colW, cy);
            y += cy + 24.0;
            break;
        }

        case DKSettingsTabMiniPlayer: {
            y = [self addPageHeroInView:self.detailDocView
                             symbolName:@"music.note"
                            accentColor:[NSColor colorWithSRGBRed:1.0 green:0.22 blue:0.37 alpha:1.0]
                                  title:NSLocalizedString(@"Mini Player", nil)
                               subtitle:NSLocalizedString(@"Inline Liquid Glass playback card that glides open automatically when audio plays and vanishes cleanly when idle.", nil)
                            columnWidth:colW
                                originX:ox];

            y = [self addSectionHeader:NSLocalizedString(@"INLINE PLAYER", nil) inView:self.detailDocView x:ox y:y width:colW];
            DKSettingsCardView *card1 = [[DKSettingsCardView alloc] initWithFrame:NSMakeRect(ox, y, colW, 108)];
            [self.detailDocView addSubview:card1];
            CGFloat cy = 0.0;
            cy = [self addToggleRowInCard:card1 y:cy width:colW
                                    title:NSLocalizedString(@"Show Inline Mini Player", nil)
                                 subtitle:NSLocalizedString(@"Supports Apple Music, Spotify, SodaMusic, Safari, Chrome, and all MediaRemote apps", nil)
                                       on:prefs.showMiniPlayer
                                   action:@selector(miniPlayerToggled:)];
            [self addDividerInCard:card1 atY:cy width:colW];

            DKNowPlayingSnapshot *snap = self.dockController.nowPlayingMonitor.currentSnapshot;
            NSString *statusLine = (snap && snap.hasVisibleMetadata)
                ? [NSString stringWithFormat:@"%@ — %@", snap.displayTitle, snap.artist.length > 0 ? snap.artist : (snap.preferredBundleIdentifier ?: @"Playing")]
                : NSLocalizedString(@"Idle — start playing music in any app to reveal the Mini Player", nil);
            NSTextField *stTitle = [NSTextField labelWithString:NSLocalizedString(@"Now Playing Status", nil)];
            stTitle.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightMedium];
            stTitle.frame = NSMakeRect(16, cy + 10, colW - 32, 18);
            [card1 addSubview:stTitle];
            NSTextField *stSub = [NSTextField labelWithString:statusLine];
            stSub.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightRegular];
            stSub.textColor = NSColor.secondaryLabelColor;
            stSub.lineBreakMode = NSLineBreakByTruncatingTail;
            stSub.frame = NSMakeRect(16, cy + 30, colW - 32, 16);
            [card1 addSubview:stSub];
            cy += 56.0;
            card1.frame = NSMakeRect(ox, y, colW, cy);
            y += cy + 24.0;
            break;
        }

        case DKSettingsTabMessages: {
            y = [self addPageHeroInView:self.detailDocView
                             symbolName:@"message.fill"
                            accentColor:[NSColor colorWithSRGBRed:0.19 green:0.82 blue:0.35 alpha:1.0]
                                  title:NSLocalizedString(@"Messages", nil)
                               subtitle:NSLocalizedString(@"Expand the Messages icon into a Liquid Glass pill showing unread contact avatars with one-click jump to chat.", nil)
                            columnWidth:colW
                                originX:ox];

            y = [self addSectionHeader:NSLocalizedString(@"UNREAD AVATARS PILL", nil) inView:self.detailDocView x:ox y:y width:colW];
            DKSettingsCardView *card1 = [[DKSettingsCardView alloc] initWithFrame:NSMakeRect(ox, y, colW, 154)];
            [self.detailDocView addSubview:card1];
            CGFloat cy = 0.0;
            cy = [self addToggleRowInCard:card1 y:cy width:colW
                                    title:NSLocalizedString(@"Show Unread Contact Avatars", nil)
                                 subtitle:NSLocalizedString(@"Displays circular portraits with red unread dots beside Messages", nil)
                                       on:prefs.showMessagesPill
                                   action:@selector(messagesPillToggled:)];
            [self addDividerInCard:card1 atY:cy width:colW];

            NSTextField *maxLbl = [NSTextField labelWithString:NSLocalizedString(@"Maximum Avatars Shown", nil)];
            maxLbl.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightMedium];
            maxLbl.frame = NSMakeRect(16, cy + 14, 220, 18);
            [card1 addSubview:maxLbl];

            NSSegmentedControl *maxSeg = [NSSegmentedControl segmentedControlWithLabels:@[@"1", @"2", @"3"]
                                                                          trackingMode:NSSegmentSwitchTrackingSelectOne
                                                                                target:self
                                                                                action:@selector(maxMessagesAvatarsChanged:)];
            maxSeg.selectedSegment = MIN(2, MAX(0, prefs.maxMessagesAvatars - 1));
            maxSeg.frame = NSMakeRect(colW - 148.0, cy + 10, 132, 26);
            [card1 addSubview:maxSeg];
            cy += 46.0;
            [self addDividerInCard:card1 atY:cy width:colW];

            cy = [self addToggleRowInCard:card1 y:cy width:colW
                                    title:NSLocalizedString(@"Preview Unread Pill in Dock", nil)
                                 subtitle:NSLocalizedString(@"Temporarily displays sample unread contacts so you can inspect the look", nil)
                                       on:self.previewingMessagesPill
                                   action:@selector(previewMessagesPillToggled:)];
            card1.frame = NSMakeRect(ox, y, colW, cy);
            y += cy + 20.0;

            y = [self addSectionHeader:NSLocalizedString(@"DATA ACCESS", nil) inView:self.detailDocView x:ox y:y width:colW];
            DKSettingsCardView *card2 = [[DKSettingsCardView alloc] initWithFrame:NSMakeRect(ox, y, colW, 120)];
            [self.detailDocView addSubview:card2];
            cy = 0.0;
            cy = [self addPermissionRowInCard:card2 y:cy width:colW
                                        title:NSLocalizedString(@"Full Disk Access", nil)
                                     subtitle:NSLocalizedString(@"Read-only access to ~/Library/Messages/chat.db for live unread threads", nil)
                                      granted:self.dockController.messagesMonitor.hasFullDiskAccess
                                       action:@selector(openFullDiskAccess:)];
            [self addDividerInCard:card2 atY:cy width:colW];
            cy = [self addPermissionRowInCard:card2 y:cy width:colW
                                        title:NSLocalizedString(@"Contacts", nil)
                                     subtitle:NSLocalizedString(@"Optional — resolves real contact photos (falls back to clean monograms)", nil)
                                      granted:self.dockController.messagesMonitor.hasContactsAccess
                                       action:@selector(requestContactsAccess:)];
            card2.frame = NSMakeRect(ox, y, colW, cy);
            y += cy + 24.0;
            break;
        }

        case DKSettingsTabPermissions: {
            y = [self addPageHeroInView:self.detailDocView
                             symbolName:@"lock.shield.fill"
                            accentColor:[NSColor colorWithSRGBRed:0.37 green:0.36 blue:0.90 alpha:1.0]
                                  title:NSLocalizedString(@"Permissions", nil)
                               subtitle:NSLocalizedString(@"Cove stays 100% SIP-safe and uses standard macOS privacy permissions. Status refreshes automatically when you return.", nil)
                            columnWidth:colW
                                originX:ox];

            DKSettingsCardView *card = [[DKSettingsCardView alloc] initWithFrame:NSMakeRect(ox, y, colW, 240)];
            [self.detailDocView addSubview:card];
            CGFloat cy = 0.0;
            cy = [self addPermissionRowInCard:card y:cy width:colW
                                        title:NSLocalizedString(@"Accessibility", nil)
                                     subtitle:NSLocalizedString(@"Required for zero-duplicate Genie/Scale/Suck minimize & Mini Player Like sync", nil)
                                      granted:AXIsProcessTrusted()
                                       action:@selector(openAccessibility:)];
            [self addDividerInCard:card atY:cy width:colW];
            cy = [self addPermissionRowInCard:card y:cy width:colW
                                        title:NSLocalizedString(@"Screen Recording", nil)
                                     subtitle:NSLocalizedString(@"Captures crisp 2x Retina window textures during Genie minimize", nil)
                                      granted:CGPreflightScreenCaptureAccess()
                                       action:@selector(openScreenCapture:)];
            [self addDividerInCard:card atY:cy width:colW];
            cy = [self addPermissionRowInCard:card y:cy width:colW
                                        title:NSLocalizedString(@"Full Disk Access", nil)
                                     subtitle:NSLocalizedString(@"Optional — powers live unread Messages contact avatars pill", nil)
                                      granted:self.dockController.messagesMonitor.hasFullDiskAccess
                                       action:@selector(openFullDiskAccess:)];
            [self addDividerInCard:card atY:cy width:colW];
            cy = [self addPermissionRowInCard:card y:cy width:colW
                                        title:NSLocalizedString(@"Contacts", nil)
                                     subtitle:NSLocalizedString(@"Optional — shows real contact portraits in the Messages pill", nil)
                                      granted:self.dockController.messagesMonitor.hasContactsAccess
                                       action:@selector(requestContactsAccess:)];
            card.frame = NSMakeRect(ox, y, colW, cy);
            y += cy + 24.0;
            break;
        }

        case DKSettingsTabAbout: {
            CGFloat topY = 20.0;
            NSImageView *appIcon = [[NSImageView alloc] initWithFrame:NSMakeRect(ox + floor((colW - 84.0) * 0.5), topY, 84, 84)];
            appIcon.image = NSApp.applicationIconImage;
            appIcon.imageScaling = NSImageScaleProportionallyUpOrDown;
            [self.detailDocView addSubview:appIcon];
            topY += 96.0;

            NSTextField *nameLbl = [NSTextField labelWithString:@"Cove"];
            nameLbl.font = [self roundedFontOfSize:26.0 weight:NSFontWeightBold];
            nameLbl.alignment = NSTextAlignmentCenter;
            nameLbl.frame = NSMakeRect(ox, topY, colW, 32);
            [self.detailDocView addSubview:nameLbl];
            topY += 34.0;

            NSTextField *verLbl = [NSTextField labelWithString:@"Version 1.0  ·  com.william.cove"];
            verLbl.font = [NSFont monospacedSystemFontOfSize:12.0 weight:NSFontWeightRegular];
            verLbl.textColor = NSColor.secondaryLabelColor;
            verLbl.alignment = NSTextAlignmentCenter;
            verLbl.frame = NSMakeRect(ox, topY, colW, 18);
            [self.detailDocView addSubview:verLbl];
            topY += 26.0;

            NSTextField *descLbl = [NSTextField wrappingLabelWithString:NSLocalizedString(@"A native C & Objective-C macOS Liquid Glass Dock with Metal Genie physics, inline Mini Player, and Messages unread avatars.", nil)];
            descLbl.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightRegular];
            descLbl.textColor = NSColor.secondaryLabelColor;
            descLbl.alignment = NSTextAlignmentCenter;
            CGFloat dw = MIN(colW, 420.0);
            descLbl.frame = NSMakeRect(ox + floor((colW - dw) * 0.5), topY, dw, 36);
            [self.detailDocView addSubview:descLbl];
            topY += 52.0;

            DKSettingsCardView *card = [[DKSettingsCardView alloc] initWithFrame:NSMakeRect(ox, topY, colW, 148)];
            [self.detailDocView addSubview:card];
            CGFloat cy = 0.0;

            struct { NSString *title; NSString *btn; SEL sel; } rows[] = {
                { NSLocalizedString(@"Guided First-Launch Tour", nil),     NSLocalizedString(@"Open Tour", nil),     @selector(openOnboardingTour:) },
                { NSLocalizedString(@"Import Layout from macOS Dock", nil), NSLocalizedString(@"Import Now", nil),    @selector(importFromSystemDock:) },
                { NSLocalizedString(@"System Dock Settings", nil),         NSLocalizedString(@"Open System", nil),   @selector(openSystemDockSettings:) },
            };
            for (size_t i = 0; i < 3; ++i) {
                if (i > 0) [self addDividerInCard:card atY:cy width:colW];
                NSTextField *rl = [NSTextField labelWithString:rows[i].title];
                rl.font = [NSFont systemFontOfSize:13.0 weight:NSFontWeightMedium];
                rl.frame = NSMakeRect(16, cy + 14, colW - 146, 18);
                [card addSubview:rl];

                NSButton *b = [NSButton buttonWithTitle:rows[i].btn target:self action:rows[i].sel];
                b.bezelStyle = NSBezelStyleRounded;
                b.frame = NSMakeRect(colW - 122.0, cy + 10, 106, 26);
                [card addSubview:b];
                cy += 46.0;
            }
            card.frame = NSMakeRect(ox, topY, colW, cy);
            y = topY + cy + 28.0;
            break;
        }
    }

    CGFloat finalH = MAX(NSHeight(self.detailScrollView.bounds), y);
    self.detailDocView.frame = NSMakeRect(0, 0, docW, finalH);
}

#pragma mark - Live Preference Handlers

- (void)commitPreferences {
    [self.dockController.model.preferences save];
    [self.dockController actionsDidChangeDockPreferences:self.dockController.actions];
}

- (void)orientationChanged:(NSSegmentedControl *)sender {
    DKPreferences *p = self.dockController.model.preferences;
    if (sender.selectedSegment == 0) p.orientation = DKOrientationLeft;
    else if (sender.selectedSegment == 2) p.orientation = DKOrientationRight;
    else p.orientation = DKOrientationBottom;
    [self commitPreferences];
}

- (void)tileSizeSliderChanged:(NSSlider *)sender {
    DKPreferences *p = self.dockController.model.preferences;
    p.tileSize = roundf((float)sender.doubleValue);
    self.tileSizeValueLabel.stringValue = [NSString stringWithFormat:@"%.0f pt", p.tileSize];
    [self commitPreferences];
}

- (void)largeSizeSliderChanged:(NSSlider *)sender {
    DKPreferences *p = self.dockController.model.preferences;
    p.largeSize = roundf((float)sender.doubleValue);
    self.largeSizeValueLabel.stringValue = [NSString stringWithFormat:@"%.0f pt", p.largeSize];
    [self commitPreferences];
}

- (void)magnificationToggled:(NSSwitch *)sender {
    self.dockController.model.preferences.magnification = (sender.state == NSControlStateValueOn);
    [self commitPreferences];
}

- (void)indicatorsToggled:(NSSwitch *)sender {
    self.dockController.model.preferences.showProcessIndicators = (sender.state == NSControlStateValueOn);
    [self commitPreferences];
}

- (void)recentsToggled:(NSSwitch *)sender {
    self.dockController.model.preferences.showRecents = (sender.state == NSControlStateValueOn);
    [self.dockController.model.preferences save];
    [self.dockController.model syncRunningApplications];
}

- (void)showHiddenToggled:(NSSwitch *)sender {
    self.dockController.model.preferences.showHidden = (sender.state == NSControlStateValueOn);
    [self.dockController.model.preferences save];
    [self.dockController.model syncRunningApplications];
    [self.dockController relayoutImmediate];
}

- (void)minimizeEffectChanged:(NSSegmentedControl *)sender {
    self.dockController.model.preferences.minimizeEffect = (DKMinimizeEffect)sender.selectedSegment;
    [self commitPreferences];
}

- (void)minToAppToggled:(NSSwitch *)sender {
    self.dockController.model.preferences.minimizeToApplication = (sender.state == NSControlStateValueOn);
    [self commitPreferences];
}

- (void)autohideToggled:(NSSwitch *)sender {
    self.dockController.model.preferences.autohide = (sender.state == NSControlStateValueOn);
    [self commitPreferences];
}

- (void)autohideDelayChanged:(NSSlider *)sender {
    DKPreferences *p = self.dockController.model.preferences;
    p.autohideDelay = (float)sender.doubleValue;
    self.autohideDelayValueLabel.stringValue = [NSString stringWithFormat:@"%.2f s", p.autohideDelay];
    [self commitPreferences];
}

- (void)launchAnimToggled:(NSSwitch *)sender {
    self.dockController.model.preferences.launchAnimation = (sender.state == NSControlStateValueOn);
    [self commitPreferences];
}

- (void)pressScaleToggled:(NSSwitch *)sender {
    self.dockController.model.preferences.enablePressScale = (sender.state == NSControlStateValueOn);
    [self commitPreferences];
}

- (void)miniPlayerToggled:(NSSwitch *)sender {
    self.dockController.model.preferences.showMiniPlayer = (sender.state == NSControlStateValueOn);
    [self commitPreferences];
}

- (void)messagesPillToggled:(NSSwitch *)sender {
    self.dockController.model.preferences.showMessagesPill = (sender.state == NSControlStateValueOn);
    [self commitPreferences];
}

- (void)maxMessagesAvatarsChanged:(NSSegmentedControl *)sender {
    self.dockController.model.preferences.maxMessagesAvatars = sender.selectedSegment + 1;
    [self commitPreferences];
    if (self.previewingMessagesPill) {
        [self.dockController.messagesMonitor injectTestThreads:[DKMessagesMonitor samplePreviewThreads]];
    }
}

- (void)previewMessagesPillToggled:(NSSwitch *)sender {
    self.previewingMessagesPill = (sender.state == NSControlStateValueOn);
    if (self.previewingMessagesPill) {
        self.dockController.model.preferences.showMessagesPill = YES;
        [self.dockController.messagesMonitor injectTestThreads:[DKMessagesMonitor samplePreviewThreads]];
    } else {
        [self.dockController.messagesMonitor injectTestThreads:nil];
    }
}

- (void)openAccessibility:(id)sender {
    (void)sender;
    NSDictionary *opts = @{ (__bridge id)kAXTrustedCheckOptionPrompt: @YES };
    AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)opts);
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]];
}

- (void)openScreenCapture:(id)sender {
    (void)sender;
    CGRequestScreenCaptureAccess();
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"]];
}

- (void)openFullDiskAccess:(id)sender {
    (void)sender;
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"]];
}

- (void)requestContactsAccess:(id)sender {
    (void)sender;
    CNContactStore *store = [[CNContactStore alloc] init];
    __weak typeof(self) weakSelf = self;
    [store requestAccessForEntityType:CNEntityTypeContacts completionHandler:^(BOOL granted, NSError * _Nullable error) {
        (void)granted; (void)error;
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf.dockController.messagesMonitor refreshNow];
            [weakSelf refreshLiveState];
        });
    }];
}

- (void)openOnboardingTour:(id)sender {
    (void)sender;
    if (self.dockController.onRequestOpenOnboarding) {
        self.dockController.onRequestOpenOnboarding();
    }
}

- (void)importFromSystemDock:(id)sender {
    (void)sender;
    [self.dockController.actions executeCommand:DKMenuCommandImportFromDock forTile:nil];
}

- (void)openSystemDockSettings:(id)sender {
    (void)sender;
    [self.dockController.actions executeCommand:DKMenuCommandDockSettings forTile:nil];
}

@end
