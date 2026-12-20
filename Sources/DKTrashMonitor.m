#import "DKTrashMonitor.h"
#import <fcntl.h>
#import <unistd.h>

@interface DKTrashMonitor ()
@property (nonatomic, copy) NSString *trashPath;
@property (nonatomic, assign) BOOL readSystemDockFlag;
@property (nonatomic, assign, readwrite) BOOL trashFull;
@property (nonatomic, assign) int trashFD;
@property (nonatomic, strong, nullable) dispatch_source_t vnodeSource;
@property (nonatomic, strong, nullable) dispatch_source_t pollTimer;
@property (nonatomic, assign) BOOL hasObservedState;
@end

@implementation DKTrashMonitor

- (instancetype)init {
    return [self initWithTrashPath:nil readSystemDockFlag:YES];
}

- (instancetype)initWithTrashPath:(nullable NSString *)trashPath readSystemDockFlag:(BOOL)readDockFlag {
    self = [super init];
    if (self) {
        _trashPath = trashPath.length > 0
            ? [trashPath copy]
            : [NSHomeDirectory() stringByAppendingPathComponent:@".Trash"];
        _readSystemDockFlag = readDockFlag;
        _trashFD = -1;
        _trashFull = NO;
        _hasObservedState = NO;
    }
    return self;
}

- (void)dealloc {
    [self stop];
}

- (BOOL)probeTrashFullWithValidFlag:(BOOL *)outValid {
    if (outValid) *outValid = NO;

    // 1. Try direct directory emptiness check if path is readable (works for test dirs & permitted ~/.Trash)
    if (!self.readSystemDockFlag || ![self.trashPath isEqualToString:[NSHomeDirectory() stringByAppendingPathComponent:@".Trash"]]) {
        NSError *err = nil;
        NSArray<NSString *> *items = [NSFileManager.defaultManager contentsOfDirectoryAtPath:self.trashPath error:&err];
        if (!err && items != nil) {
            if (outValid) *outValid = YES;
            for (NSString *name in items) {
                if (![name isEqualToString:@".DS_Store"] && ![name isEqualToString:@".localized"]) {
                    return YES;
                }
            }
            return NO;
        }
    }

    // 2. Read aggregate com.apple.dock trash-full flag (matches DOCKTrashTile @ 0x100070e60)
    if (self.readSystemDockFlag) {
        CFPropertyListRef val = CFPreferencesCopyAppValue(CFSTR("trash-full"), CFSTR("com.apple.dock"));
        if (val != NULL) {
            BOOL full = NO;
            if (CFGetTypeID(val) == CFBooleanGetTypeID()) {
                full = CFBooleanGetValue((CFBooleanRef)val);
                if (outValid) *outValid = YES;
            }
            CFRelease(val);
            if (outValid && *outValid) {
                return full;
            }
        }
    }

    // 3. Fallback: try reading ~/.Trash directly
    NSError *err = nil;
    NSArray<NSString *> *items = [NSFileManager.defaultManager contentsOfDirectoryAtPath:self.trashPath error:&err];
    if (!err && items != nil) {
        if (outValid) *outValid = YES;
        for (NSString *name in items) {
            if (![name isEqualToString:@".DS_Store"] && ![name isEqualToString:@".localized"]) {
                return YES;
            }
        }
        return NO;
    }

    return self.trashFull;
}

- (BOOL)refreshNow {
    BOOL valid = NO;
    BOOL next = [self probeTrashFullWithValidFlag:&valid];
    if (!valid && self.hasObservedState) {
        return NO;
    }
    BOOL changed = (!self.hasObservedState || next != self.trashFull);
    self.hasObservedState = YES;
    self.trashFull = next;
    if (changed && self.onChange) {
        self.onChange(next);
    }
    return changed;
}

- (void)start {
    [self stop];
    [self refreshNow];

    // Watch directory via O_EVTONLY vnode source (no directory listing needed to watch)
    int fd = open(self.trashPath.fileSystemRepresentation, O_EVTONLY);
    if (fd >= 0) {
        self.trashFD = fd;
        dispatch_source_t src = dispatch_source_create(
            DISPATCH_SOURCE_TYPE_VNODE,
            (uintptr_t)fd,
            DISPATCH_VNODE_WRITE | DISPATCH_VNODE_EXTEND | DISPATCH_VNODE_ATTRIB | DISPATCH_VNODE_DELETE | DISPATCH_VNODE_RENAME,
            dispatch_get_main_queue()
        );
        __weak typeof(self) weakSelf = self;
        dispatch_source_set_event_handler(src, ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            [strongSelf refreshNow];
            // Re-check after 150ms for Dock.app's asynchronous CFPreferences flush
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(150 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
                [weakSelf refreshNow];
            });
        });
        int closeFD = fd;
        dispatch_source_set_cancel_handler(src, ^{
            close(closeFD);
        });
        self.vnodeSource = src;
        dispatch_resume(src);
    }

    // Low-cost 1.0s fallback timer (handles Dock's trash-full updates without com.apple.dock.prefchanged)
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, 1 * NSEC_PER_SEC), 1 * NSEC_PER_SEC, 200 * NSEC_PER_MSEC);
    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(timer, ^{
        [weakSelf refreshNow];
    });
    self.pollTimer = timer;
    dispatch_resume(timer);
}

- (void)stop {
    if (self.vnodeSource) {
        dispatch_source_cancel(self.vnodeSource);
        self.vnodeSource = nil;
        self.trashFD = -1;
    } else if (self.trashFD >= 0) {
        close(self.trashFD);
        self.trashFD = -1;
    }
    if (self.pollTimer) {
        dispatch_source_cancel(self.pollTimer);
        self.pollTimer = nil;
    }
}

+ (NSImage *)trashIconForFull:(BOOL)full darkAppearance:(BOOL)dark {
    // Load system Dock.app runtime assets (never bundled inside DockClone)
    NSString *resDir = @"/System/Library/CoreServices/Dock.app/Contents/Resources";
    NSString *base = full ? @"s-trashfull" : @"s-trashempty";
    NSArray<NSString *> *candidates = dark
        ? @[ [NSString stringWithFormat:@"%@-dark@2x.png", base],
             [NSString stringWithFormat:@"%@-dark.png", base],
             [NSString stringWithFormat:@"%@@2x.png", base],
             [NSString stringWithFormat:@"%@.png", base] ]
        : @[ [NSString stringWithFormat:@"%@@2x.png", base],
             [NSString stringWithFormat:@"%@.png", base] ];

    for (NSString *file in candidates) {
        NSString *fullPath = [resDir stringByAppendingPathComponent:file];
        if ([NSFileManager.defaultManager fileExistsAtPath:fullPath]) {
            NSImage *img = [[NSImage alloc] initWithContentsOfFile:fullPath];
            if (img && img.size.width > 0) {
                return img;
            }
        }
    }

    NSImageName fallbackName = full ? NSImageNameTrashFull : NSImageNameTrashEmpty;
    NSImage *fallback = [NSImage imageNamed:fallbackName];
    return fallback ?: [[NSImage alloc] initWithSize:NSMakeSize(128, 128)];
}

+ (NSImage *)ejectIconForDarkAppearance:(BOOL)dark {
    (void)dark;
    NSString *resDir = @"/System/Library/CoreServices/Dock.app/Contents/Resources";
    NSArray<NSString *> *candidates = @[ @"ejectmedia@2x.png", @"ejectmedia.png" ];
    for (NSString *file in candidates) {
        NSString *fullPath = [resDir stringByAppendingPathComponent:file];
        if ([NSFileManager.defaultManager fileExistsAtPath:fullPath]) {
            NSImage *img = [[NSImage alloc] initWithContentsOfFile:fullPath];
            if (img && img.size.width > 0) {
                return img;
            }
        }
    }
    if (@available(macOS 11.0, *)) {
        NSImage *sym = [NSImage imageWithSystemSymbolName:@"eject.fill" accessibilityDescription:@"Eject"];
        if (sym) {
            NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:72.0 weight:NSFontWeightMedium];
            NSImage *configured = [sym imageWithSymbolConfiguration:cfg];
            if (configured) return configured;
        }
    }
    return [[NSImage alloc] initWithSize:NSMakeSize(128, 128)];
}

+ (NSImage *)calendarIconForDate:(NSDate *)date size:(CGFloat)size {
    CGFloat pt = (size >= 128.0) ? size : 256.0;
    NSImage *image = [NSImage imageWithSize:NSMakeSize(pt, pt) flipped:NO drawingHandler:^BOOL(NSRect dstRect) {
        CGFloat w = dstRect.size.width;
        CGFloat h = dstRect.size.height;
        CGFloat pad = w * 0.095;
        NSRect card = NSMakeRect(pad, pad, w - 2.0 * pad, h - 2.0 * pad);
        CGFloat radius = card.size.width * 0.225;

        [NSGraphicsContext saveGraphicsState];

        NSShadow *shadow = [[NSShadow alloc] init];
        shadow.shadowColor = [NSColor colorWithWhite:0.0 alpha:0.24];
        shadow.shadowOffset = NSMakeSize(0, -w * 0.018);
        shadow.shadowBlurRadius = w * 0.035;
        [shadow set];

        // macOS 26/27 Calendar icon: crisp white squircle card, red full weekday label, bold dark day number
        NSBezierPath *cardPath = [NSBezierPath bezierPathWithRoundedRect:card xRadius:radius yRadius:radius];
        NSGradient *bgGrad = [[NSGradient alloc]
            initWithStartingColor:[NSColor colorWithSRGBRed:1.0 green:1.0 blue:1.0 alpha:1.0]
                      endingColor:[NSColor colorWithSRGBRed:0.945 green:0.948 blue:0.96 alpha:1.0]];
        [bgGrad drawInBezierPath:cardPath angle:-90.0];

        [NSGraphicsContext restoreGraphicsState];

        [NSGraphicsContext saveGraphicsState];
        [cardPath addClip];

        // Subtle glass rim around icon card
        [[NSColor colorWithWhite:0.0 alpha:0.08] setStroke];
        cardPath.lineWidth = MAX(1.0, w * 0.008);
        [cardPath stroke];

        // Full localized weekday name (e.g. "Chủ Nhật" / "Sunday") like macOS 27 Calendar
        NSDateFormatter *wf = [[NSDateFormatter alloc] init];
        wf.locale = NSLocale.currentLocale;
        wf.dateFormat = @"EEEE";
        NSString *weekday = [wf stringFromDate:date];
        if (weekday.length > 0) {
            weekday = [weekday capitalizedStringWithLocale:NSLocale.currentLocale];
        }

        NSDateFormatter *df = [[NSDateFormatter alloc] init];
        df.locale = NSLocale.currentLocale;
        df.dateFormat = @"d";
        NSString *dayStr = [df stringFromDate:date];

        NSMutableParagraphStyle *para = [[NSMutableParagraphStyle alloc] init];
        para.alignment = NSTextAlignmentCenter;

        // Fit weekday font cleanly inside card width
        CGFloat maxTextW = card.size.width * 0.86;
        CGFloat headerFontSize = card.size.height * 0.175;
        NSDictionary *headerAttrs = nil;
        NSSize hsz = NSZeroSize;
        for (int tries = 0; tries < 6; ++tries) {
            headerAttrs = @{
                NSFontAttributeName: [NSFont systemFontOfSize:headerFontSize weight:NSFontWeightSemibold],
                NSForegroundColorAttributeName: [NSColor colorWithSRGBRed:0.92 green:0.22 blue:0.20 alpha:1.0],
                NSParagraphStyleAttributeName: para,
            };
            hsz = [weekday sizeWithAttributes:headerAttrs];
            if (hsz.width <= maxTextW) break;
            headerFontSize *= (maxTextW / hsz.width) * 0.96;
        }

        NSRect hRect = NSMakeRect(card.origin.x + (card.size.width - maxTextW) * 0.5,
                                  NSMaxY(card) - card.size.height * 0.11 - hsz.height,
                                  maxTextW,
                                  hsz.height + 4.0);
        [weekday drawInRect:hRect withAttributes:headerAttrs];

        NSDictionary *dayAttrs = @{
            NSFontAttributeName: [NSFont systemFontOfSize:card.size.height * 0.56 weight:NSFontWeightRegular],
            NSForegroundColorAttributeName: [NSColor colorWithWhite:0.08 alpha:1.0],
            NSParagraphStyleAttributeName: para,
        };
        NSSize dsz = [dayStr sizeWithAttributes:dayAttrs];
        NSRect dRect = NSMakeRect(card.origin.x,
                                  card.origin.y + card.size.height * 0.08,
                                  card.size.width,
                                  dsz.height);
        [dayStr drawInRect:dRect withAttributes:dayAttrs];

        [NSGraphicsContext restoreGraphicsState];
        return YES;
    }];
    return image;
}

+ (NSImage *)clockIconForDate:(NSDate *)date size:(CGFloat)size darkAppearance:(BOOL)dark {
    (void)dark;
    CGFloat pt = (size >= 128.0) ? size : 256.0;
    NSCalendar *cal = NSCalendar.currentCalendar;
    NSDateComponents *comps = [cal components:(NSCalendarUnitHour | NSCalendarUnitMinute | NSCalendarUnitSecond | NSCalendarUnitNanosecond)
                                     fromDate:date ?: NSDate.date];
    double sec  = (double)comps.second + (double)comps.nanosecond / 1e9;
    double min  = (double)comps.minute + sec / 60.0;
    double hour = (double)(comps.hour % 12) + min / 60.0;

    return [NSImage imageWithSize:NSMakeSize(pt, pt) flipped:NO drawingHandler:^BOOL(NSRect dstRect) {
        CGFloat w = dstRect.size.width;
        CGFloat h = dstRect.size.height;
        CGFloat pad = w * 0.095;
        NSRect card = NSMakeRect(pad, pad, w - 2.0 * pad, h - 2.0 * pad);
        CGFloat radius = card.size.width * 0.225;
        CGFloat cx = NSMidX(card);
        CGFloat cy = NSMidY(card);
        CGFloat dialR = card.size.width * 0.43;

        // 1. Dark squircle body (exact macOS Clock.app bezel)
        [NSGraphicsContext saveGraphicsState];
        NSShadow *shadow = [[NSShadow alloc] init];
        shadow.shadowColor = [NSColor colorWithWhite:0.0 alpha:0.28];
        shadow.shadowOffset = NSMakeSize(0.0, -w * 0.018);
        shadow.shadowBlurRadius = w * 0.035;
        [shadow set];

        NSBezierPath *cardPath = [NSBezierPath bezierPathWithRoundedRect:card xRadius:radius yRadius:radius];
        NSGradient *bezelGrad = [[NSGradient alloc]
            initWithStartingColor:[NSColor colorWithSRGBRed:0.17 green:0.175 blue:0.19 alpha:1.0]
                      endingColor:[NSColor colorWithSRGBRed:0.08 green:0.085 blue:0.10 alpha:1.0]];
        [bezelGrad drawInBezierPath:cardPath angle:-90.0];
        [NSGraphicsContext restoreGraphicsState];

        // Subtle rim on bezel
        [[NSColor colorWithWhite:1.0 alpha:0.14] setStroke];
        cardPath.lineWidth = MAX(1.0, w * 0.008);
        [cardPath stroke];

        // 2. Crisp white circular clock face
        NSRect dialRect = NSMakeRect(cx - dialR, cy - dialR, dialR * 2.0, dialR * 2.0);
        NSBezierPath *dialPath = [NSBezierPath bezierPathWithOvalInRect:dialRect];
        NSGradient *faceGrad = [[NSGradient alloc]
            initWithStartingColor:[NSColor colorWithSRGBRed:1.0 green:1.0 blue:1.0 alpha:1.0]
                      endingColor:[NSColor colorWithSRGBRed:0.955 green:0.958 blue:0.97 alpha:1.0]];
        [faceGrad drawInBezierPath:dialPath angle:-90.0];

        // 3. Hour numerals 1..12 cleanly positioned inside dial
        NSFont *numFont = [NSFont systemFontOfSize:dialR * 0.265 weight:NSFontWeightMedium];
        NSMutableParagraphStyle *para = [[NSMutableParagraphStyle alloc] init];
        para.alignment = NSTextAlignmentCenter;
        NSDictionary *numAttrs = @{
            NSFontAttributeName: numFont,
            NSForegroundColorAttributeName: [NSColor colorWithWhite:0.10 alpha:1.0],
            NSParagraphStyleAttributeName: para,
        };
        CGFloat numR = dialR * 0.77;
        for (int n = 1; n <= 12; ++n) {
            double ang = M_PI_2 - (double)n * (M_PI / 6.0);
            NSString *s = [NSString stringWithFormat:@"%d", n];
            NSSize sz = [s sizeWithAttributes:numAttrs];
            CGFloat nx = cx + (CGFloat)cos(ang) * numR - sz.width * 0.5;
            CGFloat ny = cy + (CGFloat)sin(ang) * numR - sz.height * 0.5;
            [s drawAtPoint:NSMakePoint(nx, ny) withAttributes:numAttrs];
        }

        // Helper to draw a rounded hand from center at clockwise angle (0 = 12 o'clock)
        void (^drawHand)(double angleRad, CGFloat length, CGFloat tail, CGFloat width, NSColor *color) =
            ^(double angleRad, CGFloat length, CGFloat tail, CGFloat width, NSColor *color) {
                double mathRad = M_PI_2 - angleRad;
                CGFloat dx = (CGFloat)cos(mathRad);
                CGFloat dy = (CGFloat)sin(mathRad);
                NSBezierPath *p = [NSBezierPath bezierPath];
                [p moveToPoint:NSMakePoint(cx - dx * tail, cy - dy * tail)];
                [p lineToPoint:NSMakePoint(cx + dx * length, cy + dy * length)];
                p.lineWidth = width;
                p.lineCapStyle = NSLineCapStyleRound;
                [color setStroke];
                [p stroke];
            };

        double hourAngle = (hour / 12.0) * 2.0 * M_PI;
        double minAngle  = (min  / 60.0) * 2.0 * M_PI;
        double secAngle  = (sec  / 60.0) * 2.0 * M_PI;

        // 4. Hour & minute hands (crisp dark graphite)
        NSColor *handDark = [NSColor colorWithWhite:0.08 alpha:1.0];
        drawHand(hourAngle, dialR * 0.50, 0.0, dialR * 0.085, handDark);
        drawHand(minAngle,  dialR * 0.78, 0.0, dialR * 0.062, handDark);

        // Center black hub
        CGFloat hubR = dialR * 0.075;
        [[NSColor colorWithWhite:0.08 alpha:1.0] setFill];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(cx - hubR, cy - hubR, hubR * 2.0, hubR * 2.0)] fill];

        // 5. Authentic Apple orange sweeping second hand + center pin
        NSColor *appleOrange = [NSColor colorWithSRGBRed:1.0 green:0.58 blue:0.0 alpha:1.0];
        drawHand(secAngle, dialR * 0.86, dialR * 0.19, MAX(1.5, dialR * 0.028), appleOrange);

        CGFloat pinOuterR = dialR * 0.052;
        [appleOrange setFill];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(cx - pinOuterR, cy - pinOuterR, pinOuterR * 2.0, pinOuterR * 2.0)] fill];

        CGFloat pinInnerR = dialR * 0.022;
        [NSColor.whiteColor setFill];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(cx - pinInnerR, cy - pinInnerR, pinInnerR * 2.0, pinInnerR * 2.0)] fill];

        return YES;
    }];
}

@end
