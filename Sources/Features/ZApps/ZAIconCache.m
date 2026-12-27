#import "ZAIconCache.h"

static const CGFloat kZACacheIconPt = 77.0;
static const NSUInteger kZACacheMaxCount = 64; // Bounded deterministic LRU (~6 MB max)

@interface ZAIconCache ()
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSImage *> *lruMap;
@property (nonatomic, strong) NSMutableArray<NSString *> *lruOrder;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSMutableArray<void (^)(NSImage * _Nullable)> *> *inflight;
@property (nonatomic, strong) dispatch_queue_t workerQueue;
@property (nonatomic, strong) dispatch_semaphore_t concurrencyLimit;
@property (nonatomic, assign) CGFloat cachedBackingScale;
@property (nonatomic, strong, nullable) NSImage *cachedAppStoreIcon;
@end

@implementation ZAIconCache

+ (instancetype)sharedCache {
    static ZAIconCache *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        inst = [[ZAIconCache alloc] init];
    });
    return inst;
}

- (instancetype)init {
    self = [super init];
    if (!self) return nil;
    _lruMap = [NSMutableDictionary dictionaryWithCapacity:kZACacheMaxCount];
    _lruOrder = [NSMutableArray arrayWithCapacity:kZACacheMaxCount];
    _inflight = [NSMutableDictionary dictionary];
    _cachedBackingScale = MAX(1.0, NSScreen.mainScreen.backingScaleFactor ?: 2.0);

    dispatch_queue_attr_t attr = dispatch_queue_attr_make_with_qos_class(
        DISPATCH_QUEUE_CONCURRENT, QOS_CLASS_USER_INITIATED, 0);
    _workerQueue = dispatch_queue_create("com.william.zapps.iconcache", attr);
    _concurrencyLimit = dispatch_semaphore_create(4);

    [[NSDistributedNotificationCenter defaultCenter] addObserver:self
                                                        selector:@selector(handleAppearanceChange:)
                                                            name:@"AppleInterfaceThemeChangedNotification"
                                                          object:nil];
    return self;
}

- (void)dealloc {
    [[NSDistributedNotificationCenter defaultCenter] removeObserver:self];
}

- (void)handleAppearanceChange:(NSNotification *)note {
    (void)note;
    dispatch_async(dispatch_get_main_queue(), ^{
        [self invalidateAll];
    });
}

- (void)invalidateAll {
    [self.lruMap removeAllObjects];
    [self.lruOrder removeAllObjects];
    self.cachedAppStoreIcon = nil;
}

- (void)trimToPinnedPaths:(NSSet<NSString *> *)pinnedPaths {
    if (pinnedPaths.count == 0) {
        [self invalidateAll];
        return;
    }
    NSMutableArray<NSString *> *keep = [NSMutableArray arrayWithCapacity:pinnedPaths.count];
    for (NSString *key in self.lruOrder) {
        if ([pinnedPaths containsObject:key]) {
            [keep addObject:key];
        } else {
            [self.lruMap removeObjectForKey:key];
        }
    }
    self.lruOrder = keep;
}

- (void)storeImageOnMain:(NSImage *)img forPath:(NSString *)path {
    if (!img || path.length == 0) return;
    if (self.lruMap[path]) {
        [self.lruOrder removeObject:path];
    }
    self.lruMap[path] = img;
    [self.lruOrder addObject:path];
    while (self.lruOrder.count > kZACacheMaxCount) {
        NSString *oldest = self.lruOrder.firstObject;
        [self.lruOrder removeObjectAtIndex:0];
        if (oldest) [self.lruMap removeObjectForKey:oldest];
    }
}

/// 100% thread-safe CoreGraphics bitmap rasterizer (never relies on NSGraphicsContext off main thread!).
static NSImage * _Nullable ZARasterizeCGImageAtRetina(NSImage * _Nullable src, CGFloat ptSize, CGFloat scale) {
    if (!src) return nil;
    if (scale < 1.0) scale = 2.0;
    size_t px = (size_t)llround(ptSize * scale);
    if (px < 16) px = 128;

    NSRect proposed = NSMakeRect(0, 0, ptSize, ptSize);
    CGImageRef cgImg = [src CGImageForProposedRect:&proposed context:nil hints:@{
        NSImageHintInterpolation: @(NSImageInterpolationHigh),
    }];
    if (!cgImg) {
        // Safe fallback: return original NSImage sized cleanly so it NEVER drops blank!
        NSImage *copy = [src copy];
        copy.size = NSMakeSize(ptSize, ptSize);
        return copy;
    }

    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    if (!cs) cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(
        NULL, px, px, 8, px * 4, cs,
        kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Host);
    CGColorSpaceRelease(cs);
    if (!ctx) {
        NSImage *copy = [src copy];
        copy.size = NSMakeSize(ptSize, ptSize);
        return copy;
    }

    CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
    CGContextDrawImage(ctx, CGRectMake(0, 0, (CGFloat)px, (CGFloat)px), cgImg);
    CGImageRef baked = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    if (!baked) {
        NSImage *copy = [src copy];
        copy.size = NSMakeSize(ptSize, ptSize);
        return copy;
    }

    NSImage *out = [[NSImage alloc] initWithCGImage:baked size:NSMakeSize(ptSize, ptSize)];
    CGImageRelease(baked);
    return out;
}

- (nullable NSImage *)iconForAppPath:(NSString *)path
                          completion:(nullable void (^)(NSImage * _Nullable image))completion {
    if (path.length == 0) return nil;

    NSImage *hit = self.lruMap[path];
    if (hit) {
        return hit;
    }

    NSMutableArray *waiters = self.inflight[path];
    if (waiters) {
        if (completion) [waiters addObject:[completion copy]];
        return nil;
    }

    waiters = [NSMutableArray array];
    if (completion) [waiters addObject:[completion copy]];
    self.inflight[path] = waiters;

    NSString *pathCopy = [path copy];
    CGFloat scale = self.cachedBackingScale;
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.workerQueue, ^{
        dispatch_semaphore_wait(self.concurrencyLimit, DISPATCH_TIME_FOREVER);
        NSImage *raster = nil;
        @autoreleasepool {
            NSImage *raw = [[NSWorkspace sharedWorkspace] iconForFile:pathCopy];
            raster = ZARasterizeCGImageAtRetina(raw, kZACacheIconPt, scale);
        }
        dispatch_semaphore_signal(self.concurrencyLimit);

        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            if (raster) {
                [strongSelf storeImageOnMain:raster forPath:pathCopy];
            }
            NSArray<void (^)(NSImage * _Nullable)> *callbacks = [strongSelf.inflight[pathCopy] copy];
            [strongSelf.inflight removeObjectForKey:pathCopy];
            for (void (^cb)(NSImage * _Nullable) in callbacks) {
                cb(raster);
            }
        });
    });
    return nil;
}

- (void)prewarmAppPaths:(NSArray<NSString *> *)paths {
    for (NSString *path in paths) {
        if (path.length == 0) continue;
        [self iconForAppPath:path completion:nil];
    }
}

- (NSImage *)appStoreIcon {
    if (self.cachedAppStoreIcon) return self.cachedAppStoreIcon;
    NSString *appStorePath = @"/System/Applications/App Store.app";
    NSImage *raw = [[NSWorkspace sharedWorkspace] iconForFile:appStorePath];
    self.cachedAppStoreIcon = ZARasterizeCGImageAtRetina(raw, 40.0, self.cachedBackingScale) ?: raw;
    return self.cachedAppStoreIcon;
}

@end
