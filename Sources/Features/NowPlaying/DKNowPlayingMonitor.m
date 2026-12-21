#import "DKNowPlayingMonitor.h"
#import <ApplicationServices/ApplicationServices.h>
#import <CoreGraphics/CoreGraphics.h>
#import <math.h>
#import <signal.h>
#import <string.h>

static const NSUInteger kDKMaxAdapterLineBytes = 8 * 1024 * 1024;
static const NSUInteger kDKMaxArtworkBase64Chars = 8 * 1024 * 1024;
static const double kDKAdapterCommandTimeoutSec = 2.5;
static const double kDKStreamRestartBaseDelaySec = 1.2;
static const double kDKStreamRestartMaxDelaySec = 30.0;

typedef Boolean (*DKMRSendCommandFn)(int32_t command, CFDictionaryRef _Nullable options);
typedef void (*DKMRSetElapsedTimeFn)(double elapsedSeconds);

static NSString *DKTrimmedString(id _Nullable obj) {
    if (![obj isKindOfClass:[NSString class]]) return @"";
    return [(NSString *)obj stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

static double DKNumberOrZero(id _Nullable obj) {
    if ([obj respondsToSelector:@selector(doubleValue)]) {
        double v = [obj doubleValue];
        return isfinite(v) ? v : 0.0;
    }
    return 0.0;
}

static void DKExtractArtworkPalette(NSImage * _Nullable image, NSColor * _Nullable *outPrimary, NSColor * _Nullable *outSecondary) {
    if (outPrimary) *outPrimary = nil;
    if (outSecondary) *outSecondary = nil;
    if (!image) return;
    CGImageRef cg = [image CGImageForProposedRect:NULL context:nil hints:nil];
    if (!cg) return;

    enum { dim = 14 };
    uint8_t pixels[dim * dim * 4];
    memset(pixels, 0, sizeof(pixels));
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(pixels, dim, dim, 8, dim * 4, cs,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!ctx) return;

    CGContextSetInterpolationQuality(ctx, kCGInterpolationLow);
    CGContextDrawImage(ctx, CGRectMake(0, 0, dim, dim), cg);
    CGContextRelease(ctx);

    double rSum = 0.0, gSum = 0.0, bSum = 0.0, wSum = 0.0;
    double rRight = 0.0, gRight = 0.0, bRight = 0.0, wRight = 0.0;
    for (size_t y = 0; y < dim; ++y) {
        for (size_t x = 0; x < dim; ++x) {
            size_t i = y * dim + x;
            double a = pixels[i * 4 + 3] / 255.0;
            if (a < 0.25) continue;
            double r = (pixels[i * 4 + 0] / 255.0) / a;
            double g = (pixels[i * 4 + 1] / 255.0) / a;
            double b = (pixels[i * 4 + 2] / 255.0) / a;
            double maxC = fmax(r, fmax(g, b));
            double minC = fmin(r, fmin(g, b));
            double sat = (maxC > 0.001) ? ((maxC - minC) / maxC) : 0.0;
            double lum = 0.299 * r + 0.587 * g + 0.114 * b;
            // Favor vibrant mid-tone colors (like the rich purple/violet in anime/album covers)
            double midBoost = 1.0 - fabs(lum - 0.45);
            double weight = (0.18 + sat * 3.0) * fmax(0.25, midBoost);
            rSum += r * weight;
            gSum += g * weight;
            bSum += b * weight;
            wSum += weight;
            if (x >= dim / 2) {
                // Sample right edge of artwork so the gradient blends seamlessly off the feathered right side
                rRight += r * (0.4 + sat * 1.8);
                gRight += g * (0.4 + sat * 1.8);
                bRight += b * (0.4 + sat * 1.8);
                wRight += (0.4 + sat * 1.8);
            }
        }
    }
    if (wSum < 0.001) return;
    CGFloat pr = (CGFloat)fmin(1.0, fmax(0.0, rSum / wSum));
    CGFloat pg = (CGFloat)fmin(1.0, fmax(0.0, gSum / wSum));
    CGFloat pb = (CGFloat)fmin(1.0, fmax(0.0, bSum / wSum));
    NSColor *primary = [NSColor colorWithSRGBRed:pr green:pg blue:pb alpha:1.0];

    CGFloat sr = (wRight > 0.001) ? (CGFloat)fmin(1.0, fmax(0.0, rRight / wRight)) : pr * 0.65;
    CGFloat sg = (wRight > 0.001) ? (CGFloat)fmin(1.0, fmax(0.0, gRight / wRight)) : pg * 0.65;
    CGFloat sb = (wRight > 0.001) ? (CGFloat)fmin(1.0, fmax(0.0, bRight / wRight)) : pb * 0.65;
    // Deepen slightly so white bold title & controls always pop crisply
    NSColor *secondary = [NSColor colorWithSRGBRed:sr * 0.62 green:sg * 0.62 blue:sb * 0.68 alpha:1.0];

    if (outPrimary) *outPrimary = primary;
    if (outSecondary) *outSecondary = secondary;
}

#pragma mark - DKNowPlayingSnapshot

@interface DKNowPlayingSnapshot ()
@property (nonatomic, assign) BOOL favoriteWasExplicit;
@property (nonatomic, assign) NSInteger favoriteState; // -1 = unknown, 0 = not liked, 1 = liked
@end

@implementation DKNowPlayingSnapshot

- (instancetype)init {
    self = [super init];
    if (self) {
        _title = @"";
        _artist = @"";
        _album = @"";
        _refreshedAt = CFAbsoluteTimeGetCurrent();
        _favoriteState = -1;
    }
    return self;
}

- (id)copyWithZone:(nullable NSZone *)zone {
    DKNowPlayingSnapshot *c = [[DKNowPlayingSnapshot allocWithZone:zone] init];
    c.title = self.title;
    c.artist = self.artist;
    c.album = self.album;
    c.bundleIdentifier = self.bundleIdentifier;
    c.parentBundleIdentifier = self.parentBundleIdentifier;
    c.contentItemIdentifier = self.contentItemIdentifier;
    c.processIdentifier = self.processIdentifier;
    c.playing = self.playing;
    c.favorite = self.favorite;
    c.favoriteWasExplicit = self.favoriteWasExplicit;
    c.favoriteState = self.favoriteState;
    c.duration = self.duration;
    c.elapsedTime = self.elapsedTime;
    c.playbackRate = self.playbackRate;
    c.refreshedAt = self.refreshedAt;
    c.artworkData = self.artworkData;
    c.artworkImage = self.artworkImage;
    c.dominantColor = self.dominantColor;
    c.secondaryColor = self.secondaryColor;
    return c;
}

- (double)interpolatedElapsedTime {
    double base = fmax(0.0, self.elapsedTime);
    if (self.playing && self.playbackRate > 0.0 && self.refreshedAt > 0.0) {
        double dt = CFAbsoluteTimeGetCurrent() - self.refreshedAt;
        if (dt > 0.0 && dt < 3600.0) {
            base += dt * self.playbackRate;
        }
    }
    if (self.duration > 0.0 && base > self.duration) {
        base = self.duration;
    }
    return base;
}

- (NSString *)trackIdentityKey {
    return [NSString stringWithFormat:@"%@|%@|%@|%@",
            self.preferredBundleIdentifier ?: @"",
            self.title ?: @"",
            self.artist ?: @"",
            self.contentItemIdentifier ?: @""];
}

- (NSString *)displayTitle {
    if (self.title.length > 0) return self.title;
    if (self.artist.length > 0) return self.artist;
    if (self.album.length > 0) return self.album;
    return @"";
}

- (nullable NSString *)preferredBundleIdentifier {
    if (self.parentBundleIdentifier.length > 0) return self.parentBundleIdentifier;
    if (self.bundleIdentifier.length > 0) return self.bundleIdentifier;
    return nil;
}

- (BOOL)hasVisibleMetadata {
    return self.title.length > 0 || self.artist.length > 0 || self.album.length > 0 || self.artworkData.length > 0;
}

- (BOOL)isEquivalentToSnapshot:(nullable DKNowPlayingSnapshot *)other {
    if (!other) return NO;
    if (self.playing != other.playing) return NO;
    if (self.favorite != other.favorite) return NO;
    if (![self.title isEqualToString:other.title]) return NO;
    if (![self.artist isEqualToString:other.artist]) return NO;
    if (![self.album isEqualToString:other.album]) return NO;
    NSString *b1 = self.preferredBundleIdentifier ?: @"";
    NSString *b2 = other.preferredBundleIdentifier ?: @"";
    if (![b1 isEqualToString:b2]) return NO;
    NSString *c1 = self.contentItemIdentifier ?: @"";
    NSString *c2 = other.contentItemIdentifier ?: @"";
    if (![c1 isEqualToString:c2]) return NO;
    if (self.artworkData.length != other.artworkData.length) return NO;
    if (self.artworkData.length > 0 && ![self.artworkData isEqualToData:other.artworkData]) return NO;
    if (fabs(self.duration - other.duration) > 0.5) return NO;
    if (fabs(self.elapsedTime - other.elapsedTime) > 1.2) return NO;
    return YES;
}

@end

#pragma mark - DKNowPlayingMonitor

@interface DKNowPlayingMonitor ()
@property (nonatomic, copy, nullable) NSString *adapterDirectory;
@property (nonatomic, strong) dispatch_queue_t workerQueue;
@property (nonatomic, strong) dispatch_queue_t commandQueue;
@property (nonatomic, strong, nullable) NSTask *streamTask;
@property (nonatomic, strong, nullable) NSPipe *outputPipe;
@property (nonatomic, strong, nullable) NSPipe *errorPipe;
@property (nonatomic, strong) NSMutableData *lineBuffer;
@property (nonatomic, assign) BOOL discardingOversizedLine;
@property (nonatomic, assign) uint64_t streamGeneration;
@property (nonatomic, assign) NSUInteger streamRestartAttempts;
@property (nonatomic, strong, nullable) dispatch_source_t restartTimer;
@property (nonatomic, strong, nullable) DKNowPlayingSnapshot *internalSnapshot;
@property (nonatomic, strong, readwrite, nullable) DKNowPlayingSnapshot *currentSnapshot;
@property (nonatomic, assign, readwrite) BOOL isMonitoring;
@property (nonatomic, assign) BOOL workerMonitoring;
@property (nonatomic, assign) NSInteger pendingTrackDirection;
@property (nonatomic, assign) CFTimeInterval pendingDirectionTime;
@property (nonatomic, assign) CFTimeInterval optimisticPlayLockUntil;
@property (nonatomic, assign) BOOL optimisticPlayingValue;
@property (nonatomic, assign) CFTimeInterval optimisticFavLockUntil;
@property (nonatomic, assign) BOOL optimisticFavoriteValue;
@property (nonatomic, copy, nullable) NSString *optimisticFavTrackKey;
@property (nonatomic, copy, nullable) NSString *lastFavoriteRefreshTrackKey;
@property (nonatomic, assign) DKMRSendCommandFn directSendCommandFn;
@property (nonatomic, assign) DKMRSetElapsedTimeFn directSetElapsedTimeFn;
@property (nonatomic, strong) NSMutableArray<id> *distObservers;
@property (nonatomic, strong, nullable) id appTerminateObserver;
@property (nonatomic, strong) NSMutableSet<NSString *> *localFavoriteKeys;
@end

@implementation DKNowPlayingMonitor

- (instancetype)init {
    return [self initWithAdapterDirectory:nil];
}

- (instancetype)initWithAdapterDirectory:(nullable NSString *)adapterDirectory {
    self = [super init];
    if (self) {
        _adapterDirectory = [adapterDirectory copy];
        _workerQueue = dispatch_queue_create("com.william.cove.nowplaying.stream", DISPATCH_QUEUE_SERIAL);
        _commandQueue = dispatch_queue_create("com.william.cove.nowplaying.commands", DISPATCH_QUEUE_SERIAL);
        _lineBuffer = [NSMutableData dataWithCapacity:8192];
        _distObservers = [NSMutableArray array];
        _pendingTrackDirection = 1;

        NSArray *savedFavs = [[NSUserDefaults standardUserDefaults] arrayForKey:@"DKMiniPlayerLikedTracks"];
        _localFavoriteKeys = [NSMutableSet setWithArray:[savedFavs isKindOfClass:[NSArray class]] ? savedFavs : @[]];

        // Resolve direct MediaRemote.framework MRMediaRemoteSendCommand + MRMediaRemoteSetElapsedTime
        NSURL *mrURL = [NSURL fileURLWithPath:@"/System/Library/PrivateFrameworks/MediaRemote.framework"];
        CFBundleRef bundle = CFBundleCreate(kCFAllocatorDefault, (__bridge CFURLRef)mrURL);
        if (bundle) {
            void *ptr = CFBundleGetFunctionPointerForName(bundle, CFSTR("MRMediaRemoteSendCommand"));
            if (ptr) {
                _directSendCommandFn = (DKMRSendCommandFn)ptr;
            }
            void *seekPtr = CFBundleGetFunctionPointerForName(bundle, CFSTR("MRMediaRemoteSetElapsedTime"));
            if (seekPtr) {
                _directSetElapsedTimeFn = (DKMRSetElapsedTimeFn)seekPtr;
            }
            CFRelease(bundle);
        }
    }
    return self;
}

- (void)dealloc {
    [self stopMonitoring];
}

#pragma mark - Resource Discovery

- (nullable NSString *)resolvedAdapterDirectory {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSMutableArray<NSString *> *candidates = [NSMutableArray array];
    if (self.adapterDirectory.length > 0) {
        [candidates addObject:self.adapterDirectory];
    }
    NSString *resPath = NSBundle.mainBundle.resourcePath;
    if (resPath.length > 0) {
        [candidates addObject:[resPath stringByAppendingPathComponent:@"MediaRemoteAdapter"]];
    }
    NSString *execDir = NSBundle.mainBundle.executablePath.stringByDeletingLastPathComponent;
    if (execDir.length > 0) {
        [candidates addObject:[execDir stringByAppendingPathComponent:@"../Resources/MediaRemoteAdapter"]];
        [candidates addObject:[execDir stringByAppendingPathComponent:@"../../Resources/MediaRemoteAdapter"]];
    }
    NSString *cwd = fm.currentDirectoryPath;
    if (cwd.length > 0) {
        [candidates addObject:[cwd stringByAppendingPathComponent:@"Resources/MediaRemoteAdapter"]];
    }

    for (NSString *dir in candidates) {
        NSString *stdDir = dir.stringByStandardizingPath;
        NSString *pl = [stdDir stringByAppendingPathComponent:@"mediaremote-adapter.pl"];
        NSString *fw = [stdDir stringByAppendingPathComponent:@"MediaRemoteAdapter.framework/MediaRemoteAdapter"];
        if ([fm fileExistsAtPath:pl] && [fm fileExistsAtPath:fw]) {
            return stdDir;
        }
    }
    return nil;
}

- (nullable NSArray<NSString *> *)adapterArgumentsForSubcommand:(NSArray<NSString *> *)subargs {
    NSString *dir = [self resolvedAdapterDirectory];
    if (dir.length == 0) return nil;
    NSString *pl = [dir stringByAppendingPathComponent:@"mediaremote-adapter.pl"];
    NSString *fw = [dir stringByAppendingPathComponent:@"MediaRemoteAdapter.framework"];
    NSMutableArray<NSString *> *args = [NSMutableArray arrayWithObjects:pl, fw, nil];
    [args addObjectsFromArray:subargs];
    return args;
}

#pragma mark - Monitoring Lifecycle

- (void)startMonitoring {
    if (self.isMonitoring) return;
    self.isMonitoring = YES;

    [self registerDistributedObservers];

    __weak typeof(self) weakSelf = self;
    dispatch_async(self.workerQueue, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        s.workerMonitoring = YES;
        [s launchStreamHelperOnWorker];
    });
}

- (void)stopMonitoring {
    if (!self.isMonitoring) return;
    self.isMonitoring = NO;
    [self unregisterDistributedObservers];

    dispatch_sync(self.workerQueue, ^{
        self.workerMonitoring = NO;
        [self tearDownStreamHelperOnWorker];
        self.internalSnapshot = nil;
    });
}

- (void)recoverAfterSystemWake {
    if (!self.isMonitoring) return;
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.workerQueue, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.workerMonitoring) return;
        s.streamRestartAttempts = 0;
        if (!s.streamTask || !s.streamTask.isRunning) {
            [s tearDownStreamHelperOnWorker];
            [s launchStreamHelperOnWorker];
        } else {
            [s triggerOneShotRefreshIfNeeded];
        }
    });
}

- (void)registerDistributedObservers {
    if (self.distObservers.count > 0) return;
    NSArray<NSString *> *names = @[
        @"com.apple.Music.playerInfo",
        @"com.spotify.client.PlaybackStateChanged",
    ];
    __weak typeof(self) weakSelf = self;
    for (NSString *name in names) {
        id obs = [NSDistributedNotificationCenter.defaultCenter addObserverForName:name
                                                                            object:nil
                                                                             queue:nil
                                                                        usingBlock:^(NSNotification * _Nonnull note) {
            (void)note;
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            [s triggerOneShotRefreshIfNeeded];
        }];
        if (obs) [self.distObservers addObject:obs];
    }

    if (!self.appTerminateObserver) {
        self.appTerminateObserver = [NSWorkspace.sharedWorkspace.notificationCenter
            addObserverForName:NSWorkspaceDidTerminateApplicationNotification
                        object:nil
                         queue:nil
                    usingBlock:^(NSNotification * _Nonnull note) {
            NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
            if (!app) return;
            pid_t deadPID = app.processIdentifier;
            NSString *deadBundle = app.bundleIdentifier ?: @"";
            __strong typeof(weakSelf) s = weakSelf;
            if (!s) return;
            dispatch_async(s.workerQueue, ^{
                DKNowPlayingSnapshot *cur = s.internalSnapshot;
                if (!cur) return;
                BOOL samePID = (deadPID > 0 && cur.processIdentifier == deadPID);
                BOOL sameBundle = (deadBundle.length > 0 &&
                                   ([deadBundle isEqualToString:cur.preferredBundleIdentifier ?: @""] ||
                                    [deadBundle isEqualToString:cur.bundleIdentifier ?: @""] ||
                                    [deadBundle isEqualToString:cur.parentBundleIdentifier ?: @""]));
                if (!samePID && !sameBundle) return;
                s.internalSnapshot = nil;
                s.optimisticPlayLockUntil = 0.0;
                s.optimisticFavLockUntil = 0.0;
                s.optimisticFavTrackKey = nil;
                s.lastFavoriteRefreshTrackKey = nil;
                dispatch_async(dispatch_get_main_queue(), ^{
                    __strong typeof(weakSelf) m = weakSelf;
                    if (!m) return;
                    m.currentSnapshot = nil;
                    if ([m.delegate respondsToSelector:@selector(nowPlayingMonitor:didUpdateSnapshot:trackChanged:direction:)]) {
                        [m.delegate nowPlayingMonitor:m didUpdateSnapshot:nil trackChanged:NO direction:1];
                    }
                });
            });
        }];
    }
}

- (void)unregisterDistributedObservers {
    for (id obs in self.distObservers) {
        [NSDistributedNotificationCenter.defaultCenter removeObserver:obs];
    }
    [self.distObservers removeAllObjects];
    if (self.appTerminateObserver) {
        [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self.appTerminateObserver];
        self.appTerminateObserver = nil;
    }
}

- (void)tearDownStreamHelperOnWorker {
    self.streamGeneration++;
    if (self.restartTimer) {
        dispatch_source_cancel(self.restartTimer);
        self.restartTimer = nil;
    }
    if (self.outputPipe) {
        self.outputPipe.fileHandleForReading.readabilityHandler = nil;
        @try { [self.outputPipe.fileHandleForReading closeFile]; } @catch (NSException *ignored) { (void)ignored; }
    }
    if (self.errorPipe) {
        self.errorPipe.fileHandleForReading.readabilityHandler = nil;
        @try { [self.errorPipe.fileHandleForReading closeFile]; } @catch (NSException *ignored) { (void)ignored; }
    }
    if (self.streamTask) {
        NSTask *task = self.streamTask;
        task.terminationHandler = nil;
        if (task.isRunning) {
            pid_t pid = task.processIdentifier;
            [task terminate];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(250 * NSEC_PER_MSEC)),
                           dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                if (task.isRunning && pid > 0) {
                    kill(pid, SIGKILL);
                }
            });
        }
    }
    self.streamTask = nil;
    self.outputPipe = nil;
    self.errorPipe = nil;
    [self.lineBuffer setLength:0];
    self.discardingOversizedLine = NO;
}

- (void)scheduleStreamRestartOnWorker {
    if (!self.workerMonitoring) return;
    if (self.restartTimer) {
        dispatch_source_cancel(self.restartTimer);
        self.restartTimer = nil;
    }
    NSUInteger shift = MIN(self.streamRestartAttempts, (NSUInteger)5);
    double delay = fmin(kDKStreamRestartMaxDelaySec, kDKStreamRestartBaseDelaySec * (double)(1ULL << shift));
    self.streamRestartAttempts++;

    uint64_t gen = self.streamGeneration;
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, self.workerQueue);
    dispatch_source_set_timer(timer,
                              dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * (double)NSEC_PER_SEC)),
                              DISPATCH_TIME_FOREVER,
                              (uint64_t)(100 * NSEC_PER_MSEC));
    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(timer, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        dispatch_source_cancel(timer);
        if (s.restartTimer == timer) {
            s.restartTimer = nil;
        }
        if (!s.workerMonitoring || s.streamGeneration != gen || (s.streamTask && s.streamTask.isRunning)) {
            return;
        }
        [s launchStreamHelperOnWorker];
    });
    self.restartTimer = timer;
    dispatch_resume(timer);
}

- (void)launchStreamHelperOnWorker {
    if (!self.workerMonitoring) return;
    if (self.streamTask && self.streamTask.isRunning) return;
    [self tearDownStreamHelperOnWorker];

    NSArray<NSString *> *args = [self adapterArgumentsForSubcommand:@[
        @"stream", @"--no-diff", @"--debounce=35", @"--micros"
    ]];
    if (!args) return;

    uint64_t gen = self.streamGeneration;
    NSTask *task = [[NSTask alloc] init];
    NSPipe *outPipe = [NSPipe pipe];
    NSPipe *errPipe = [NSPipe pipe];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/perl"];
    task.arguments = args;
    task.standardOutput = outPipe;
    task.standardError = errPipe;

    __weak typeof(self) weakSelf = self;
    task.terminationHandler = ^(NSTask * _Nonnull finished) {
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        dispatch_async(s.workerQueue, ^{
            if (s.streamTask != finished || s.streamGeneration != gen) return;
            [s tearDownStreamHelperOnWorker];
            if (!s.workerMonitoring) return;
            [s scheduleStreamRestartOnWorker];
        });
    };

    NSError *err = nil;
    if (![task launchAndReturnError:&err]) {
        task.terminationHandler = nil;
        [self scheduleStreamRestartOnWorker];
        return;
    }

    self.streamTask = task;
    self.outputPipe = outPipe;
    self.errorPipe = errPipe;

    outPipe.fileHandleForReading.readabilityHandler = ^(NSFileHandle * _Nonnull handle) {
        NSData *chunk = nil;
        @try {
            chunk = handle.availableData;
        } @catch (NSException *ignored) {
            (void)ignored;
            handle.readabilityHandler = nil;
            return;
        }
        if (chunk.length == 0) {
            handle.readabilityHandler = nil;
            return;
        }
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        dispatch_async(s.workerQueue, ^{
            if (!s.workerMonitoring || s.streamGeneration != gen || s.streamTask != task) return;
            [s consumeOutputChunkOnWorker:chunk];
        });
    };

    // Drain stderr silently so helper never blocks on a full pipe
    errPipe.fileHandleForReading.readabilityHandler = ^(NSFileHandle * _Nonnull handle) {
        NSData *chunk = nil;
        @try {
            chunk = handle.availableData;
        } @catch (NSException *ignored) {
            (void)ignored;
            handle.readabilityHandler = nil;
            return;
        }
        if (chunk.length == 0) {
            handle.readabilityHandler = nil;
        }
    };
}

- (void)triggerOneShotRefreshIfNeeded {
    // Only used if stream helper isn't currently running or awaiting backoff retry
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.workerQueue, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.workerMonitoring) return;
        if ((s.streamTask && s.streamTask.isRunning) || s.restartTimer != nil) return;
        [s launchStreamHelperOnWorker];
    });
}

- (void)consumeOutputChunkOnWorker:(NSData *)chunk {
    if (!self.workerMonitoring || chunk.length == 0) return;

    const uint8_t *rawBytes = (const uint8_t *)chunk.bytes;
    NSUInteger offset = 0;
    NSUInteger remaining = chunk.length;

    while (remaining > 0) {
        const uint8_t *nl = memchr(rawBytes + offset, '\n', remaining);
        if (self.discardingOversizedLine) {
            if (!nl) {
                return;
            }
            NSUInteger skipLen = (NSUInteger)(nl - (rawBytes + offset)) + 1;
            offset += skipLen;
            remaining -= skipLen;
            self.discardingOversizedLine = NO;
            continue;
        }

        if (nl) {
            NSUInteger segLen = (NSUInteger)(nl - (rawBytes + offset));
            if (segLen > kDKMaxAdapterLineBytes - MIN(self.lineBuffer.length, kDKMaxAdapterLineBytes)) {
                [self.lineBuffer setLength:0];
                offset += segLen + 1;
                remaining -= segLen + 1;
                continue;
            }
            [self.lineBuffer appendBytes:rawBytes + offset length:segLen];
            offset += segLen + 1;
            remaining -= segLen + 1;

            NSUInteger lineLen = self.lineBuffer.length;
            const uint8_t *lineBytes = (const uint8_t *)self.lineBuffer.bytes;
            if (lineLen > 0 && lineBytes[lineLen - 1] == '\r') {
                lineLen--;
            }
            if (lineLen > 0) {
                NSString *line = [[NSString alloc] initWithBytes:lineBytes length:lineLen encoding:NSUTF8StringEncoding];
                if (line.length > 0) {
                    [self processAdapterLineOnWorker:line];
                }
            }
            [self.lineBuffer setLength:0];
        } else {
            if (remaining > kDKMaxAdapterLineBytes - MIN(self.lineBuffer.length, kDKMaxAdapterLineBytes)) {
                [self.lineBuffer setLength:0];
                self.discardingOversizedLine = YES;
                return;
            }
            [self.lineBuffer appendBytes:rawBytes + offset length:remaining];
            return;
        }
    }
}

+ (nullable DKNowPlayingSnapshot *)snapshotFromAdapterJSONLine:(NSString *)jsonLine {
    if (jsonLine.length == 0) return nil;
    NSData *data = [jsonLine dataUsingEncoding:NSUTF8StringEncoding];
    if (!data) return nil;

    NSError *err = nil;
    id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:&err];
    if (err || ![root isKindOfClass:[NSDictionary class]]) {
        return nil;
    }
    NSDictionary *dict = (NSDictionary *)root;
    NSString *type = [dict[@"type"] isKindOfClass:[NSString class]] ? dict[@"type"] : nil;
    if (type && ![type isEqualToString:@"data"]) {
        return nil;
    }

    id payloadObj = dict[@"payload"];
    if (!payloadObj) {
        // Support direct `get` dictionary format too
        payloadObj = dict;
    }
    if (![payloadObj isKindOfClass:[NSDictionary class]]) {
        return nil;
    }
    NSDictionary *p = (NSDictionary *)payloadObj;
    if (p.count == 0) return nil;

    NSString *title = DKTrimmedString(p[@"title"]);
    NSString *artist = DKTrimmedString(p[@"artist"]);
    NSString *album = DKTrimmedString(p[@"album"]);
    NSString *artBase64 = [p[@"artworkData"] isKindOfClass:[NSString class]] ? p[@"artworkData"] : nil;

    double duration = DKNumberOrZero(p[@"duration"]);
    if (duration <= 0.0 && p[@"durationMicros"]) {
        duration = DKNumberOrZero(p[@"durationMicros"]) / 1000000.0;
    }
    double elapsed = DKNumberOrZero(p[@"elapsedTime"]);
    if (elapsed <= 0.0 && p[@"elapsedTimeMicros"]) {
        elapsed = DKNumberOrZero(p[@"elapsedTimeMicros"]) / 1000000.0;
    }
    if (elapsed <= 0.0 && p[@"elapsedTimeNow"]) {
        elapsed = DKNumberOrZero(p[@"elapsedTimeNow"]);
    }
    if (elapsed <= 0.0 && p[@"elapsedTimeNowMicros"]) {
        elapsed = DKNumberOrZero(p[@"elapsedTimeNowMicros"]) / 1000000.0;
    }

    BOOL hasMeta = (title.length > 0 || artist.length > 0 || album.length > 0 || artBase64.length > 0 || duration > 0.0 || elapsed > 0.0);
    if (!hasMeta) return nil;

    DKNowPlayingSnapshot *snap = [[DKNowPlayingSnapshot alloc] init];
    snap.title = title;
    snap.artist = artist;
    snap.album = album;
    snap.bundleIdentifier = DKTrimmedString(p[@"bundleIdentifier"]);
    if (snap.bundleIdentifier.length == 0) snap.bundleIdentifier = nil;
    snap.parentBundleIdentifier = DKTrimmedString(p[@"parentApplicationBundleIdentifier"]);
    if (snap.parentBundleIdentifier.length == 0) snap.parentBundleIdentifier = nil;
    snap.contentItemIdentifier = DKTrimmedString(p[@"contentItemIdentifier"]);
    if (snap.contentItemIdentifier.length == 0) snap.contentItemIdentifier = nil;
    snap.processIdentifier = (pid_t)[p[@"processIdentifier"] intValue];
    snap.duration = duration;
    snap.elapsedTime = elapsed;

    // Resolve authoritative timestamp so live 120fps progress & time counter stay accurate
    CFAbsoluteTime nowAbs = CFAbsoluteTimeGetCurrent();
    double tsSec = 0.0;
    if (p[@"timestampEpochMicros"]) {
        tsSec = DKNumberOrZero(p[@"timestampEpochMicros"]) / 1000000.0;
    } else if (p[@"timestamp"]) {
        tsSec = DKNumberOrZero(p[@"timestamp"]);
    }
    if (tsSec > 946684800.0) { // Unix epoch -> CFAbsoluteTime (2001-01-01 offset)
        CFAbsoluteTime candidate = tsSec - kCFAbsoluteTimeIntervalSince1970;
        snap.refreshedAt = (fabs(candidate - nowAbs) < 3600.0) ? candidate : nowAbs;
    } else {
        snap.refreshedAt = nowAbs;
    }

    id playingObj = p[@"playing"];
    double rate = DKNumberOrZero(p[@"playbackRate"]);
    if (playingObj && ![playingObj isKindOfClass:[NSNull class]] && [playingObj respondsToSelector:@selector(boolValue)]) {
        snap.playing = [playingObj boolValue];
        snap.playbackRate = snap.playing ? (rate > 0.0 ? rate : 1.0) : 0.0;
    } else {
        snap.playbackRate = rate;
        snap.playing = (rate > 0.0);
    }

    id likedObj = p[@"isLiked"];
    if (likedObj && ![likedObj isKindOfClass:[NSNull class]] && [likedObj respondsToSelector:@selector(boolValue)]) {
        snap.favorite = [likedObj boolValue];
        snap.favoriteWasExplicit = YES;
        snap.favoriteState = snap.favorite ? 1 : 0;
    }

    if (artBase64.length > 0 && artBase64.length <= kDKMaxArtworkBase64Chars) {
        NSData *artData = [[NSData alloc] initWithBase64EncodedString:artBase64
                                                              options:NSDataBase64DecodingIgnoreUnknownCharacters];
        if (artData.length > 0) {
            snap.artworkData = artData;
            NSImage *img = [[NSImage alloc] initWithData:artData];
            if (img && img.size.width > 0 && img.size.height > 0) {
                snap.artworkImage = img;
                NSColor *pCol = nil, *sCol = nil;
                DKExtractArtworkPalette(img, &pCol, &sCol);
                snap.dominantColor = pCol;
                snap.secondaryColor = sCol;
            }
        }
    }

    return snap.hasVisibleMetadata ? snap : nil;
}

- (void)processAdapterLineOnWorker:(NSString *)line {
    DKNowPlayingSnapshot *snap = [DKNowPlayingMonitor snapshotFromAdapterJSONLine:line];
    if (snap) {
        // Healthy output received from stream helper; reset restart backoff
        self.streamRestartAttempts = 0;
    }
    // Preserve previous artwork, palette & confirmed favorite state if an incremental update omits them for the same track
    BOOL sameTrack = (snap && self.internalSnapshot &&
                      [snap.trackIdentityKey isEqualToString:self.internalSnapshot.trackIdentityKey]);
    if (sameTrack) {
        if (!snap.artworkImage) {
            snap.artworkData = self.internalSnapshot.artworkData;
            snap.artworkImage = self.internalSnapshot.artworkImage;
            snap.dominantColor = self.internalSnapshot.dominantColor;
            snap.secondaryColor = self.internalSnapshot.secondaryColor;
        }
        if (!snap.favoriteWasExplicit) {
            snap.favorite = self.internalSnapshot.favorite;
            snap.favoriteState = self.internalSnapshot.favoriteState;
        }
    } else if (snap && !snap.favoriteWasExplicit) {
        if ([self.localFavoriteKeys containsObject:snap.trackIdentityKey]) {
            snap.favorite = YES;
            snap.favoriteState = 1;
        } else {
            snap.favorite = NO;
            snap.favoriteState = -1;
        }
    }

    if (snap == nil && self.internalSnapshot == nil) return;

    BOOL trackChanged = NO;
    if (snap && self.internalSnapshot) {
        trackChanged = !sameTrack;
    } else if (snap != nil) {
        trackChanged = YES;
    }

    // Clear stale favorite refresh & optimistic locks on track switch or empty session
    if (snap == nil || trackChanged) {
        self.lastFavoriteRefreshTrackKey = nil;
        self.optimisticFavLockUntil = 0.0;
        self.optimisticFavTrackKey = nil;
    }

    // Suppress stale opposite-state playing/favorite frames right after user click so UI never jitters!
    CFTimeInterval now = CACurrentMediaTime();
    if (snap && !trackChanged && now < self.optimisticPlayLockUntil && snap.playing != self.optimisticPlayingValue) {
        snap.playing = self.optimisticPlayingValue;
        snap.playbackRate = snap.playing ? 1.0 : 0.0;
    }
    if (snap && !trackChanged &&
        now < self.optimisticFavLockUntil &&
        self.optimisticFavTrackKey != nil &&
        [snap.trackIdentityKey isEqualToString:self.optimisticFavTrackKey] &&
        snap.favorite != self.optimisticFavoriteValue) {
        snap.favorite = self.optimisticFavoriteValue;
        snap.favoriteState = snap.favorite ? 1 : 0;
    }

    if (snap && [snap isEquivalentToSnapshot:self.internalSnapshot]) return;

    NSInteger dir = 1;
    if (trackChanged && (now - self.pendingDirectionTime) < 4.5) {
        dir = self.pendingTrackDirection;
    }
    self.internalSnapshot = snap;

    if (snap && (trackChanged || ![snap.trackIdentityKey isEqualToString:self.lastFavoriteRefreshTrackKey ?: @""])) {
        self.lastFavoriteRefreshTrackKey = snap.trackIdentityKey;
        [self refreshFavoriteStateFromAppForSnapshotOnWorker:[snap copy]];
    }

    DKNowPlayingSnapshot *published = [snap copy];
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        s.currentSnapshot = published;
        if ([s.delegate respondsToSelector:@selector(nowPlayingMonitor:didUpdateSnapshot:trackChanged:direction:)]) {
            [s.delegate nowPlayingMonitor:s didUpdateSnapshot:published trackChanged:trackChanged direction:dir];
        }
    });
}

- (void)injectTestSnapshot:(nullable DKNowPlayingSnapshot *)snapshot direction:(NSInteger)direction {
    DKNowPlayingSnapshot *copy = [snapshot copy];
    if (copy && copy.artworkImage && (!copy.dominantColor || !copy.secondaryColor)) {
        NSColor *pCol = nil, *sCol = nil;
        DKExtractArtworkPalette(copy.artworkImage, &pCol, &sCol);
        if (!copy.dominantColor) copy.dominantColor = pCol;
        if (!copy.secondaryColor) copy.secondaryColor = sCol;
    }
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.workerQueue, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        BOOL trackChanged = (copy != nil && (!s.internalSnapshot || ![copy.trackIdentityKey isEqualToString:s.internalSnapshot.trackIdentityKey]));
        s.internalSnapshot = copy;
        s.optimisticPlayLockUntil = 0.0;
        s.optimisticFavLockUntil = 0.0;
        s.optimisticFavTrackKey = nil;
        if (!copy || trackChanged) {
            s.lastFavoriteRefreshTrackKey = nil;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) m = weakSelf;
            if (!m) return;
            m.currentSnapshot = copy;
            if ([m.delegate respondsToSelector:@selector(nowPlayingMonitor:didUpdateSnapshot:trackChanged:direction:)]) {
                [m.delegate nowPlayingMonitor:m didUpdateSnapshot:copy trackChanged:trackChanged direction:(direction != 0 ? direction : 1)];
            }
        });
    });
}

- (BOOL)runAdapterSubprocessWithArguments:(NSArray<NSString *> *)args
                           timeoutSeconds:(double)timeoutSec {
    if (args.count == 0) return NO;
    NSTask *task = [[NSTask alloc] init];
    NSPipe *outPipe = [NSPipe pipe];
    NSPipe *errPipe = [NSPipe pipe];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/perl"];
    task.arguments = args;
    task.standardOutput = outPipe;
    task.standardError = errPipe;

    dispatch_semaphore_t doneSem = dispatch_semaphore_create(0);
    task.terminationHandler = ^(NSTask * _Nonnull finished) {
        (void)finished;
        dispatch_semaphore_signal(doneSem);
    };

    // Drain stdout & stderr concurrently so the child can never deadlock on a full pipe buffer
    outPipe.fileHandleForReading.readabilityHandler = ^(NSFileHandle * _Nonnull handle) {
        @try {
            if (handle.availableData.length == 0) {
                handle.readabilityHandler = nil;
            }
        } @catch (NSException *ignored) {
            (void)ignored;
            handle.readabilityHandler = nil;
        }
    };
    errPipe.fileHandleForReading.readabilityHandler = ^(NSFileHandle * _Nonnull handle) {
        @try {
            if (handle.availableData.length == 0) {
                handle.readabilityHandler = nil;
            }
        } @catch (NSException *ignored) {
            (void)ignored;
            handle.readabilityHandler = nil;
        }
    };

    NSError *launchErr = nil;
    if (![task launchAndReturnError:&launchErr]) {
        task.terminationHandler = nil;
        outPipe.fileHandleForReading.readabilityHandler = nil;
        errPipe.fileHandleForReading.readabilityHandler = nil;
        @try { [outPipe.fileHandleForReading closeFile]; } @catch (NSException *ignored) { (void)ignored; }
        @try { [errPipe.fileHandleForReading closeFile]; } @catch (NSException *ignored) { (void)ignored; }
        return NO;
    }

    int64_t ns = (int64_t)(fmax(0.1, timeoutSec) * (double)NSEC_PER_SEC);
    long waitRes = dispatch_semaphore_wait(doneSem, dispatch_time(DISPATCH_TIME_NOW, ns));
    BOOL timedOut = (waitRes != 0);
    if (timedOut) {
        task.terminationHandler = nil;
        pid_t pid = task.processIdentifier;
        if (task.isRunning) {
            [task terminate];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(250 * NSEC_PER_MSEC)),
                           dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                if (task.isRunning && pid > 0) {
                    kill(pid, SIGKILL);
                }
            });
        }
    }

    outPipe.fileHandleForReading.readabilityHandler = nil;
    errPipe.fileHandleForReading.readabilityHandler = nil;
    @try { [outPipe.fileHandleForReading closeFile]; } @catch (NSException *ignored) { (void)ignored; }
    @try { [errPipe.fileHandleForReading closeFile]; } @catch (NSException *ignored) { (void)ignored; }

    return (!timedOut && task.terminationStatus == 0);
}

#pragma mark - Playback Commands

- (void)sendCommand:(DKMediaCommand)command {
    // Remember directional intent so incoming track switch animates smoothly left vs right
    NSInteger dir = 0;
    if (command == DKMediaCommandNextTrack) dir = 1;
    else if (command == DKMediaCommandPreviousTrack) dir = -1;

    if (dir != 0) {
        dispatch_async(self.workerQueue, ^{
            self.pendingTrackDirection = dir;
            self.pendingDirectionTime = CACurrentMediaTime();
        });
    }

    // Optimistically flip play/pause state AND synchronize workerQueue lock window to eliminate pause jitter
    if ((command == DKMediaCommandTogglePlayPause || command == DKMediaCommandPlay || command == DKMediaCommandPause) &&
        self.currentSnapshot) {
        DKNowPlayingSnapshot *opt = [self.currentSnapshot copy];
        double liveElapsed = [opt interpolatedElapsedTime];
        BOOL nextPlay = (command == DKMediaCommandTogglePlayPause) ? !opt.playing : (command == DKMediaCommandPlay);
        opt.playing = nextPlay;
        opt.elapsedTime = liveElapsed;
        opt.playbackRate = nextPlay ? 1.0 : 0.0;
        opt.refreshedAt = CFAbsoluteTimeGetCurrent();
        self.currentSnapshot = opt;

        DKNowPlayingSnapshot *workerCopy = [opt copy];
        dispatch_async(self.workerQueue, ^{
            self.optimisticPlayingValue = nextPlay;
            self.optimisticPlayLockUntil = CACurrentMediaTime() + 0.55;
            if (self.internalSnapshot) {
                self.internalSnapshot.playing = nextPlay;
                self.internalSnapshot.elapsedTime = workerCopy.elapsedTime;
                self.internalSnapshot.playbackRate = workerCopy.playbackRate;
                self.internalSnapshot.refreshedAt = workerCopy.refreshedAt;
            }
        });

        if ([self.delegate respondsToSelector:@selector(nowPlayingMonitor:didUpdateSnapshot:trackChanged:direction:)]) {
            [self.delegate nowPlayingMonitor:self didUpdateSnapshot:opt trackChanged:NO direction:1];
        }
    }

    __weak typeof(self) weakSelf = self;
    dispatch_async(self.commandQueue, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;

        // 1. Direct MediaRemote.framework call (sub-millisecond)
        if (s.directSendCommandFn && s.directSendCommandFn((int32_t)command, NULL)) {
            return;
        }

        // 2. MediaRemoteAdapter perl bridge (`send <cmd>`) with bounded timeout & drained pipes
        NSArray<NSString *> *args = [s adapterArgumentsForSubcommand:@[
            @"send", [NSString stringWithFormat:@"%ld", (long)command]
        ]];
        if (args && [s runAdapterSubprocessWithArguments:args timeoutSeconds:kDKAdapterCommandTimeoutSec]) {
            return;
        }

        // 3. Fallback: synthetic HID media key if event posting is already permitted
        [s postMediaKeyFallbackIfPermitted:command];
    });
}

- (void)seekToSeconds:(double)seconds {
    if (!isfinite(seconds) || seconds < 0.0) return;
    DKNowPlayingSnapshot *cur = self.currentSnapshot;
    if (cur && cur.duration > 0.0 && seconds > cur.duration) {
        seconds = cur.duration;
    }
    if (cur) {
        DKNowPlayingSnapshot *opt = [cur copy];
        opt.elapsedTime = seconds;
        opt.refreshedAt = CFAbsoluteTimeGetCurrent();
        self.currentSnapshot = opt;
        if ([self.delegate respondsToSelector:@selector(nowPlayingMonitor:didUpdateSnapshot:trackChanged:direction:)]) {
            [self.delegate nowPlayingMonitor:self didUpdateSnapshot:opt trackChanged:NO direction:1];
        }
    }

    __weak typeof(self) weakSelf = self;
    dispatch_async(self.commandQueue, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        if (s.directSetElapsedTimeFn) {
            s.directSetElapsedTimeFn(seconds);
            return;
        }
        int64_t micros = (int64_t)llround(seconds * 1000000.0);
        NSArray<NSString *> *args = [s adapterArgumentsForSubcommand:@[
            @"seek", [NSString stringWithFormat:@"%lld", (long long)micros]
        ]];
        if (args) {
            [s runAdapterSubprocessWithArguments:args timeoutSeconds:kDKAdapterCommandTimeoutSec];
        }
    });
}

- (void)postMediaKeyFallbackIfPermitted:(DKMediaCommand)command {
    if (!CGPreflightPostEventAccess()) return;
    int32_t keyCode = -1;
    if (command == DKMediaCommandTogglePlayPause || command == DKMediaCommandPlay || command == DKMediaCommandPause) {
        keyCode = 16; // NX_KEYTYPE_PLAY
    } else if (command == DKMediaCommandNextTrack) {
        keyCode = 17; // NX_KEYTYPE_NEXT
    } else if (command == DKMediaCommandPreviousTrack) {
        keyCode = 18; // NX_KEYTYPE_PREVIOUS
    }
    if (keyCode < 0) return;

    dispatch_async(dispatch_get_main_queue(), ^{
        for (int step = 0; step < 2; ++step) {
            BOOL down = (step == 0);
            NSEventModifierFlags flags = down ? 0xA00 : 0xB00;
            int32_t keyState = down ? 0xA : 0xB;
            NSInteger data1 = (NSInteger)((keyCode << 16) | (keyState << 8));
            NSEvent *ev = [NSEvent otherEventWithType:NSEventTypeSystemDefined
                                             location:NSZeroPoint
                                        modifierFlags:flags
                                            timestamp:NSProcessInfo.processInfo.systemUptime
                                         windowNumber:0
                                              context:nil
                                              subtype:8
                                                data1:data1
                                                data2:-1];
            CGEventRef cg = ev.CGEvent;
            if (cg) {
                CGEventPost(kCGHIDEventTap, cg);
            }
        }
    });
}

static NSString * _Nullable DKNowPlayingAXString(AXUIElementRef el, CFStringRef attr) {
    if (!el) return nil;
    CFTypeRef v = NULL;
    if (AXUIElementCopyAttributeValue(el, attr, &v) != kAXErrorSuccess || !v) return nil;
    NSString *s = (CFGetTypeID(v) == CFStringGetTypeID()) ? [(__bridge NSString *)v copy] : nil;
    CFRelease(v);
    return s;
}

static NSString *DKNowPlayingAXClassList(AXUIElementRef el) {
    if (!el) return @"";
    CFTypeRef v = NULL;
    if (AXUIElementCopyAttributeValue(el, CFSTR("AXDOMClassList"), &v) != kAXErrorSuccess || !v) return @"";
    NSString *s = (CFGetTypeID(v) == CFArrayGetTypeID())
        ? [[(__bridge NSArray *)v componentsJoinedByString:@"."] lowercaseString]
        : @"";
    CFRelease(v);
    return s ?: @"";
}

static BOOL DKNowPlayingAXHasAction(AXUIElementRef el, NSString *actionName) {
    if (!el) return NO;
    CFArrayRef acts = NULL;
    if (AXUIElementCopyActionNames(el, &acts) != kAXErrorSuccess || !acts) return NO;
    BOOL ok = [(__bridge NSArray *)acts containsObject:actionName];
    CFRelease(acts);
    return ok;
}

static BOOL DKStringMatchesLikePositive(NSString *s) {
    if (s.length == 0) return NO;
    NSString *l = s.lowercaseString;
    if ([l containsString:@"playlist"] || [l containsString:@"我喜欢的音乐"] || [l containsString:@"收藏的音乐"]) return NO;
    return [l containsString:@"unlike"] || [l containsString:@"unfavorite"] || [l containsString:@"remove from your library"] ||
           [l containsString:@"remove from liked"] || [l containsString:@"取消喜欢"] || [l containsString:@"取消收藏"] ||
           [l containsString:@"已喜欢"] || [l containsString:@"已收藏"] || [l containsString:@"bỏ thích"];
}

static BOOL DKStringMatchesLikeControl(NSString *s) {
    if (s.length == 0) return NO;
    NSString *l = s.lowercaseString;
    if ([l containsString:@"playlist"] || [l containsString:@"我喜欢的音乐"] || [l containsString:@"收藏的音乐"]) return NO;
    if (DKStringMatchesLikePositive(l)) return YES;
    return [l isEqualToString:@"like"] || [l isEqualToString:@"love"] || [l isEqualToString:@"favorite"] ||
           [l containsString:@"like track"] || [l containsString:@"like song"] || [l containsString:@"love track"] ||
           [l containsString:@"favorite song"] || [l containsString:@"save to your library"] ||
           [l containsString:@"add to liked"] || [l isEqualToString:@"喜欢"] || [l isEqualToString:@"红心"] ||
           [l containsString:@"喜欢歌曲"] || [l containsString:@"收藏歌曲"] || [l isEqualToString:@"thích"];
}

// Returns: 1 = explicitly liked, 0 = explicitly not liked, -1 = unknown / no state marker.
// Matches whole dot-separated DOM class tokens so "unliked"/"inactive"/"uncollected"
// never falsely trigger substring matches for "liked"/"active"/"collected".
static NSInteger DKDOMClassListIndicatesLikeState(NSString *cls) {
    if (cls.length == 0) return -1;
    NSArray<NSString *> *tokens = [cls.lowercaseString componentsSeparatedByString:@"."];
    BOOL sawPositive = NO;
    for (NSString *raw in tokens) {
        if (raw.length == 0) continue;
        // Split hyphen/underscore sub-variants while preserving full token checks
        if ([raw isEqualToString:@"unliked"] || [raw isEqualToString:@"not-liked"] ||
            [raw isEqualToString:@"not_liked"] || [raw isEqualToString:@"inactive"] ||
            [raw isEqualToString:@"is-inactive"] || [raw isEqualToString:@"uncollected"] ||
            [raw isEqualToString:@"unchecked"] || [raw isEqualToString:@"unselected"] ||
            [raw isEqualToString:@"dislike"] || [raw isEqualToString:@"disliked"] ||
            [raw hasSuffix:@"-unliked"] || [raw hasSuffix:@"-inactive"] ||
            [raw hasSuffix:@"-uncollected"] || [raw hasSuffix:@"-unchecked"] ||
            [raw hasSuffix:@"-unselected"]) {
            return 0;
        }
        if ([raw isEqualToString:@"active"] || [raw isEqualToString:@"is-active"] ||
            [raw isEqualToString:@"collected"] || [raw isEqualToString:@"is-collected"] ||
            [raw isEqualToString:@"liked"] || [raw isEqualToString:@"is-liked"] ||
            [raw isEqualToString:@"checked"] || [raw isEqualToString:@"is-checked"] ||
            [raw isEqualToString:@"selected"] || [raw isEqualToString:@"is-selected"] ||
            [raw hasSuffix:@"-active"] || [raw hasSuffix:@"-collected"] ||
            [raw hasSuffix:@"-liked"] || [raw hasSuffix:@"-checked"] ||
            [raw hasSuffix:@"-selected"]) {
            sawPositive = YES;
        }
    }
    return sawPositive ? 1 : -1;
}

static AXUIElementRef _Nullable DKFindPressableLikeElementInTree(AXUIElementRef root,
                                                                 BOOL *outKnownState,
                                                                 BOOL *outIsLiked) CF_RETURNS_RETAINED {
    if (!root) return NULL;
    if (outKnownState) *outKnownState = NO;
    if (outIsLiked) *outIsLiked = NO;

    NSMutableArray *queue = [NSMutableArray arrayWithObject:(__bridge id)root];
    NSMutableArray<NSNumber *> *depths = [NSMutableArray arrayWithObject:@0];
    NSUInteger cursor = 0;
    NSUInteger visited = 0;

    while (cursor < queue.count && visited < 420) {
        AXUIElementRef el = (__bridge AXUIElementRef)queue[cursor];
        int depth = depths[cursor].intValue;
        cursor++;
        visited++;

        NSString *role = DKNowPlayingAXString(el, kAXRoleAttribute) ?: @"";
        NSString *cls = DKNowPlayingAXClassList(el);

        // 1. Electron / Web music players with explicit heart DOM class (e.g. SodaMusic / NetEase / QQ Music)
        if ([cls containsString:@"collect-heart"] || [cls containsString:@"collect-root"] ||
            [cls containsString:@"like-btn"] || [cls containsString:@"heart-btn"] ||
            [cls containsString:@"favorite-btn"]) {
            NSInteger likeState = DKDOMClassListIndicatesLikeState(cls);
            // Walk up to nearest ancestor supporting AXPress (SodaMusic's collect-root parent AXGroup cls=button)
            AXUIElementRef cur = (AXUIElementRef)CFRetain(el);
            for (int up = 0; up < 5 && cur; ++up) {
                if (likeState < 0 && up > 0) {
                    likeState = DKDOMClassListIndicatesLikeState(DKNowPlayingAXClassList(cur));
                }
                if (DKNowPlayingAXHasAction(cur, (__bridge NSString *)kAXPressAction)) {
                    if (likeState >= 0) {
                        if (outKnownState) *outKnownState = YES;
                        if (outIsLiked) *outIsLiked = (likeState == 1);
                    }
                    return cur;
                }
                CFTypeRef p = NULL;
                if (AXUIElementCopyAttributeValue(cur, kAXParentAttribute, &p) != kAXErrorSuccess || !p) {
                    CFRelease(cur);
                    cur = NULL;
                    break;
                }
                CFRelease(cur);
                cur = (AXUIElementRef)p;
            }
            if (cur) CFRelease(cur);
        }

        // 2. Native / Web AXButton or AXCheckBox matching Like / Favorite / Save to Your Library
        if ([role isEqualToString:@"AXButton"] || [role isEqualToString:@"AXCheckBox"] || [role isEqualToString:@"AXMenuItem"]) {
            NSString *title = DKNowPlayingAXString(el, kAXTitleAttribute) ?: @"";
            NSString *desc = DKNowPlayingAXString(el, kAXDescriptionAttribute) ?: @"";
            NSString *help = DKNowPlayingAXString(el, kAXHelpAttribute) ?: @"";
            NSString *comb = [NSString stringWithFormat:@"%@ %@ %@", title, desc, help];
            if (DKStringMatchesLikeControl(title) || DKStringMatchesLikeControl(desc) || DKStringMatchesLikeControl(help)) {
                if (DKStringMatchesLikePositive(comb)) {
                    if (outKnownState) *outKnownState = YES;
                    if (outIsLiked) *outIsLiked = YES;
                } else {
                    CFTypeRef v = NULL;
                    if (AXUIElementCopyAttributeValue(el, kAXValueAttribute, &v) == kAXErrorSuccess && v) {
                        if (CFGetTypeID(v) == CFNumberGetTypeID()) {
                            if (outKnownState) *outKnownState = YES;
                            if (outIsLiked) *outIsLiked = ([(__bridge NSNumber *)v intValue] != 0);
                        } else if (CFGetTypeID(v) == CFBooleanGetTypeID()) {
                            if (outKnownState) *outKnownState = YES;
                            if (outIsLiked) *outIsLiked = CFBooleanGetValue((CFBooleanRef)v);
                        }
                        CFRelease(v);
                    }
                }
                return (AXUIElementRef)CFRetain(el);
            }
        }

        if (depth >= 16) continue;
        CFTypeRef kidsVal = NULL;
        if (AXUIElementCopyAttributeValue(el, kAXChildrenAttribute, &kidsVal) == kAXErrorSuccess && kidsVal) {
            if (CFGetTypeID(kidsVal) == CFArrayGetTypeID()) {
                CFArrayRef arr = (CFArrayRef)kidsVal;
                CFIndex n = MIN(CFArrayGetCount(arr), (CFIndex)48);
                for (CFIndex i = 0; i < n && queue.count < 600; ++i) {
                    [queue addObject:(__bridge id)CFArrayGetValueAtIndex(arr, i)];
                    [depths addObject:@(depth + 1)];
                }
            }
            CFRelease(kidsVal);
        }
    }
    return NULL;
}

- (pid_t)resolvePlayerPIDForSnapshot:(DKNowPlayingSnapshot *)snap {
    if (snap.processIdentifier > 0) {
        NSRunningApplication *a = [NSRunningApplication runningApplicationWithProcessIdentifier:snap.processIdentifier];
        if (a && !a.isTerminated) return a.processIdentifier;
    }
    NSString *bid = snap.preferredBundleIdentifier;
    if (bid.length > 0) {
        NSRunningApplication *a = [NSRunningApplication runningApplicationsWithBundleIdentifier:bid].firstObject;
        if (a && !a.isTerminated) return a.processIdentifier;
    }
    return 0;
}

- (BOOL)performAXLikeForSnapshot:(DKNowPlayingSnapshot *)snap
                      pressAction:(BOOL)pressAction
                   outKnownState:(BOOL *)outKnownState
                      outIsLiked:(BOOL *)outIsLiked {
    if (outKnownState) *outKnownState = NO;
    if (outIsLiked) *outIsLiked = NO;
    if (!AXIsProcessTrusted()) return NO;
    pid_t pid = [self resolvePlayerPIDForSnapshot:snap];
    if (pid <= 0) return NO;

    AXUIElementRef appEl = AXUIElementCreateApplication(pid);
    AXUIElementSetMessagingTimeout(appEl, 0.14f);
    // Unlock Chromium / Electron web DOM accessibility tree lazily (SodaMusic, Spotify, YouTube Music, NetEase)
    AXUIElementSetAttributeValue(appEl, CFSTR("AXManualAccessibility"), kCFBooleanTrue);

    BOOL handled = NO;
    // Pass 1: Menu bar Like/Favorite item (fast, zero window traversal)
    CFTypeRef mbVal = NULL;
    if (AXUIElementCopyAttributeValue(appEl, kAXMenuBarAttribute, &mbVal) == kAXErrorSuccess && mbVal) {
        AXUIElementRef found = DKFindPressableLikeElementInTree((AXUIElementRef)mbVal, outKnownState, outIsLiked);
        if (found) {
            if (pressAction) {
                handled = (AXUIElementPerformAction(found, kAXPressAction) == kAXErrorSuccess);
            } else {
                handled = YES;
            }
            CFRelease(found);
        }
        CFRelease(mbVal);
    }

    // Pass 2: Main / visible window DOM button (e.g. SodaMusic collect-heart, Spotify Save to Library)
    if (!handled) {
        CFTypeRef winsVal = NULL;
        if (AXUIElementCopyAttributeValue(appEl, kAXWindowsAttribute, &winsVal) == kAXErrorSuccess && winsVal) {
            if (CFGetTypeID(winsVal) == CFArrayGetTypeID()) {
                CFArrayRef arr = (CFArrayRef)winsVal;
                CFIndex n = MIN(CFArrayGetCount(arr), (CFIndex)2);
                for (CFIndex i = 0; i < n && !handled; ++i) {
                    AXUIElementRef w = (AXUIElementRef)CFArrayGetValueAtIndex(arr, i);
                    AXUIElementRef found = DKFindPressableLikeElementInTree(w, outKnownState, outIsLiked);
                    if (found) {
                        if (pressAction) {
                            handled = (AXUIElementPerformAction(found, kAXPressAction) == kAXErrorSuccess);
                        } else {
                            handled = YES;
                        }
                        CFRelease(found);
                    }
                }
            }
            CFRelease(winsVal);
        }
    }

    CFRelease(appEl);
    return handled;
}

- (void)persistLocalFavorite:(BOOL)favorite forTrackKey:(NSString *)trackKey {
    if (trackKey.length == 0) return;
    if (favorite) {
        [self.localFavoriteKeys addObject:trackKey];
        while (self.localFavoriteKeys.count > 256) {
            NSString *any = self.localFavoriteKeys.anyObject;
            if (!any) break;
            [self.localFavoriteKeys removeObject:any];
        }
    } else {
        [self.localFavoriteKeys removeObject:trackKey];
    }
    [[NSUserDefaults standardUserDefaults] setObject:self.localFavoriteKeys.allObjects forKey:@"DKMiniPlayerLikedTracks"];
}

- (void)refreshFavoriteStateFromAppForSnapshotOnWorker:(DKNowPlayingSnapshot *)snap {
    NSString *bid = snap.preferredBundleIdentifier;
    NSString *trackKey = [snap.trackIdentityKey copy];
    __weak typeof(self) weakSelf = self;

    dispatch_async(self.commandQueue, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;

        BOOL known = NO;
        BOOL isFav = NO;

        if ([bid isEqualToString:@"com.apple.Music"] &&
            [NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.apple.Music"].count > 0) {
            NSString *src = @"tell application \"Music\"\n"
                             "  try\n"
                             "    return favorited of current track\n"
                             "  on error\n"
                             "    try\n"
                             "      return loved of current track\n"
                             "    on error\n"
                             "      return missing value\n"
                             "    end try\n"
                             "  end try\n"
                             "end tell";
            NSAppleScript *script = [[NSAppleScript alloc] initWithSource:src];
            NSDictionary *err = nil;
            NSAppleEventDescriptor *res = [script executeAndReturnError:&err];
            if (res && !err && res.descriptorType == typeBoolean) {
                known = YES;
                isFav = res.booleanValue;
            }
        } else {
            [s performAXLikeForSnapshot:snap pressAction:NO outKnownState:&known outIsLiked:&isFav];
        }

        if (!known) return;
        dispatch_async(s.workerQueue, ^{
            if (!s.internalSnapshot || ![s.internalSnapshot.trackIdentityKey isEqualToString:trackKey]) return;
            if (CACurrentMediaTime() < s.optimisticFavLockUntil &&
                [trackKey isEqualToString:s.optimisticFavTrackKey ?: @""]) return;
            [s persistLocalFavorite:isFav forTrackKey:trackKey];
            if (s.internalSnapshot.favoriteState == (isFav ? 1 : 0) && s.internalSnapshot.favorite == isFav) return;
            s.internalSnapshot.favorite = isFav;
            s.internalSnapshot.favoriteState = isFav ? 1 : 0;
            DKNowPlayingSnapshot *pub = [s.internalSnapshot copy];
            dispatch_async(dispatch_get_main_queue(), ^{
                s.currentSnapshot = pub;
                if ([s.delegate respondsToSelector:@selector(nowPlayingMonitor:didUpdateSnapshot:trackChanged:direction:)]) {
                    [s.delegate nowPlayingMonitor:s didUpdateSnapshot:pub trackChanged:NO direction:1];
                }
            });
        });
    });
}

- (void)toggleFavorite {
    DKNowPlayingSnapshot *cur = self.currentSnapshot;
    if (!cur) return;

    BOOL nextFav = !cur.favorite;
    DKNowPlayingSnapshot *opt = [cur copy];
    opt.favorite = nextFav;
    opt.favoriteState = nextFav ? 1 : 0;
    self.currentSnapshot = opt;

    NSString *bid = opt.preferredBundleIdentifier;
    NSString *trackKey = [opt.trackIdentityKey copy];
    dispatch_async(self.workerQueue, ^{
        self.optimisticFavoriteValue = nextFav;
        self.optimisticFavTrackKey = trackKey;
        self.optimisticFavLockUntil = CACurrentMediaTime() + 1.4;
        [self persistLocalFavorite:nextFav forTrackKey:trackKey];
        if (self.internalSnapshot && [self.internalSnapshot.trackIdentityKey isEqualToString:trackKey]) {
            self.internalSnapshot.favorite = nextFav;
            self.internalSnapshot.favoriteState = nextFav ? 1 : 0;
        }
    });

    if ([self.delegate respondsToSelector:@selector(nowPlayingMonitor:didUpdateSnapshot:trackChanged:direction:)]) {
        [self.delegate nowPlayingMonitor:self didUpdateSnapshot:opt trackChanged:NO direction:1];
    }

    // 4-tier native player Like backend:
    // 1. Apple Music AppleScript (`favorited`/`loved`)
    // 2. Background AXMenuBar + AX Window/DOM Like press (SodaMusic collect-heart, Spotify, YouTube Music, NetEase, QQ Music)
    // 3. Direct MediaRemote command 21/22 fallback if permitted
    // 4. Local persistent favorites cache (already updated above)
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.commandQueue, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        if ([bid isEqualToString:@"com.apple.Music"] &&
            [NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.apple.Music"].count > 0) {
            NSString *boolStr = nextFav ? @"true" : @"false";
            NSString *src = [NSString stringWithFormat:
                @"tell application \"Music\"\n"
                 "  try\n"
                 "    set favorited of current track to %@\n"
                 "  on error\n"
                 "    try\n"
                 "      set loved of current track to %@\n"
                 "    end try\n"
                 "  end try\n"
                 "end tell", boolStr, boolStr];
            NSAppleScript *script = [[NSAppleScript alloc] initWithSource:src];
            NSDictionary *err = nil;
            [script executeAndReturnError:&err];
            return;
        }

        BOOL known = NO, ignored = NO;
        if ([s performAXLikeForSnapshot:opt pressAction:YES outKnownState:&known outIsLiked:&ignored]) {
            return;
        }

        if (s.directSendCommandFn && nextFav) {
            s.directSendCommandFn(21, NULL);
        }
    });
}

- (void)activateSourceApplication {
    DKNowPlayingSnapshot *snap = self.currentSnapshot;
    if (!snap) return;

    if (snap.processIdentifier > 0) {
        NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:snap.processIdentifier];
        if (app && !app.isTerminated) {
            [app activateWithOptions:0];
            return;
        }
    }
    NSString *bid = snap.preferredBundleIdentifier;
    if (bid.length > 0) {
        NSArray<NSRunningApplication *> *apps = [NSRunningApplication runningApplicationsWithBundleIdentifier:bid];
        if (apps.firstObject) {
            [apps.firstObject activateWithOptions:0];
            return;
        }
        NSURL *appURL = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:bid];
        if (appURL) {
            NSWorkspaceOpenConfiguration *cfg = [NSWorkspaceOpenConfiguration configuration];
            [NSWorkspace.sharedWorkspace openApplicationAtURL:appURL configuration:cfg completionHandler:nil];
        }
    }
}

@end
