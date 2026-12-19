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

@end
