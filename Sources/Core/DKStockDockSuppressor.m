#import "DKStockDockSuppressor.h"
#import <CoreFoundation/CoreFoundation.h>
#import <dlfcn.h>
#import <errno.h>
#import <fcntl.h>
#import <math.h>
#import <os/lock.h>
#import <signal.h>
#import <spawn.h>
#import <stdatomic.h>
#import <sys/wait.h>
#import <unistd.h>

extern char **environ;

// Safe extreme suppression constants verified against macOS 14-27 Dock.app arm64e assembly:
//   - 1e6 seconds (~11.5 days) * 1e9 ns = 1e15 << INT64_MAX (9.22e18): zero fcvtzs overflow!
//   - Deliberately does NOT modify autohide-time-modifier: setting a huge time-modifier keeps
//     com.apple.dock.animation active for years and deadlocks Dock.app's SIGTERM _pthread_join!
static const float  kDKSuppressedAutoHideDelay        = 1000000.0f;
static const float  kDKSuppressedDigDuration          = 1000000.0f;
static const float  kDKSuppressedDigPerFrame          = -1.0f;
static const float  kDKSuppressedDigAngle             = 0.0f;
static const double kDKMinDockReloadIntervalSec       = 6.0;
static const double kDKCoreDockTimeoutThresholdSec    = 0.5;

typedef Boolean (*DKCoreDockGetAutoHideFn)(void);
typedef void    (*DKCoreDockSetAutoHideFn)(Boolean flag);
typedef void    (*DKCoreDockGetRectFn)(CGRect *outRect);

static DKCoreDockGetAutoHideFn gCoreDockGetAutoHide = NULL;
static DKCoreDockSetAutoHideFn gCoreDockSetAutoHide = NULL;
static DKCoreDockGetRectFn     gCoreDockGetRect     = NULL;

static void DKResolveCoreDockSymbolsOnce(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        void *appSvc = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_LAZY);
        if (appSvc) {
            gCoreDockGetAutoHide = (DKCoreDockGetAutoHideFn)dlsym(appSvc, "CoreDockGetAutoHideEnabled");
            gCoreDockSetAutoHide = (DKCoreDockSetAutoHideFn)dlsym(appSvc, "CoreDockSetAutoHideEnabled");
            gCoreDockGetRect     = (DKCoreDockGetRectFn)dlsym(appSvc, "CoreDockGetRect");
        }
        if (!gCoreDockGetAutoHide) gCoreDockGetAutoHide = (DKCoreDockGetAutoHideFn)dlsym(RTLD_DEFAULT, "CoreDockGetAutoHideEnabled");
        if (!gCoreDockSetAutoHide) gCoreDockSetAutoHide = (DKCoreDockSetAutoHideFn)dlsym(RTLD_DEFAULT, "CoreDockSetAutoHideEnabled");
        if (!gCoreDockGetRect)     gCoreDockGetRect     = (DKCoreDockGetRectFn)dlsym(RTLD_DEFAULT, "CoreDockGetRect");
    });
}

@interface DKStockDockSuppressor () {
    os_unfair_lock _watchdogLock;
    int _watchdogWriteFD;
    pid_t _watchdogPID;
    _Atomic(BOOL) _suppressingAtomic;
    _Atomic(BOOL) _pausedAtomic;
    _Atomic(BOOL) _verifyInFlightAtomic;
}
@property (nonatomic, strong) dispatch_queue_t workerQueue;
@property (nonatomic, strong, nullable) NSTimer *driftGuardTimer;
@property (nonatomic, assign) double lastDockReloadSec;
@property (nonatomic, assign) BOOL workspaceObserverInstalled;
@end

@implementation DKStockDockSuppressor

+ (NSString *)defaultBackupFilePath {
    NSArray<NSString *> *dirs = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES);
    NSString *base = dirs.firstObject ?: [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support"];
    return [[base stringByAppendingPathComponent:@"Cove"] stringByAppendingPathComponent:@"stock_dock_backup.plist"];
}

+ (NSArray<NSString *> *)managedDockPreferenceKeys {
    return @[
        @"autohide",
        @"autohide-delay",
        @"autohide-immutable",
        @"digduration-duration",
        @"digduration-perframe",
        @"digduration-angle",
        @"no-bouncing",
    ];
}

+ (BOOL)isPreferenceDictionarySuppressedByCove:(nullable NSDictionary<NSString *, id> *)dict {
    if (![dict isKindOfClass:[NSDictionary class]]) return NO;
    id delay = dict[@"autohide-delay"];
    id digPF = dict[@"digduration-perframe"];
    id immut = dict[@"autohide-immutable"];
    BOOL extremeDelay = ([delay isKindOfClass:[NSNumber class]] && [delay floatValue] >= 100000.0f);
    BOOL impossiblePF = ([digPF isKindOfClass:[NSNumber class]] && [digPF floatValue] < 0.0f);
    BOOL lockedImmut  = ([immut isKindOfClass:[NSNumber class]] && [immut boolValue]);
    return (extremeDelay && (impossiblePF || lockedImmut));
}

+ (nullable NSDictionary<NSString *, id> *)loadOriginalBackupValuesAtPath:(NSString *)backupPath {
    if (backupPath.length == 0) return nil;
    NSDictionary *raw = [NSDictionary dictionaryWithContentsOfFile:backupPath];
    if (![raw isKindOfClass:[NSDictionary class]]) return nil;
    NSDictionary *vals = raw[@"values"];
    return [vals isKindOfClass:[NSDictionary class]] ? vals : nil;
}

+ (BOOL)liveCoreDockAutoHideEnabledWithTimedOut:(BOOL * _Nullable)outTimedOut {
    if (outTimedOut) *outTimedOut = NO;
    DKResolveCoreDockSymbolsOnce();
    if (!gCoreDockGetAutoHide) return YES;
    double t0 = CACurrentMediaTime();
    BOOL enabled = gCoreDockGetAutoHide() ? YES : NO;
    double elapsed = CACurrentMediaTime() - t0;
    if (elapsed >= kDKCoreDockTimeoutThresholdSec) {
        if (outTimedOut) *outTimedOut = YES;
    }
    return enabled;
}

+ (CGRect)liveCoreDockRect {
    DKResolveCoreDockSymbolsOnce();
    CGRect r = CGRectZero;
    if (gCoreDockGetRect) {
        gCoreDockGetRect(&r);
    }
    return r;
}

+ (BOOL)isCoreDockRectVisibleOnScreen:(CGRect)dockRect {
    if (!isfinite(dockRect.size.width) || !isfinite(dockRect.size.height)) return NO;
    // Hidden stock Dock reports width==0 (left/right) or height==0 (bottom).
    return (dockRect.size.width > 1.5 && dockRect.size.height > 1.5);
}

- (instancetype)init {
    return [self initWithDockDomain:@"com.apple.dock"
                     backupFilePath:[DKStockDockSuppressor defaultBackupFilePath]
             applyLiveSystemActions:YES];
}

- (instancetype)initWithDockDomain:(NSString *)dockDomain
                    backupFilePath:(NSString *)backupFilePath
            applyLiveSystemActions:(BOOL)applyLiveSystemActions {
    self = [super init];
    if (self) {
        _dockDomain = (dockDomain.length > 0) ? [dockDomain copy] : @"com.apple.dock";
        _backupFilePath = (backupFilePath.length > 0) ? [backupFilePath copy] : [DKStockDockSuppressor defaultBackupFilePath];
        _applyLiveSystemActions = applyLiveSystemActions;
        _watchdogLock = OS_UNFAIR_LOCK_INIT;
        _watchdogWriteFD = -1;
        _watchdogPID = -1;
        atomic_init(&_suppressingAtomic, NO);
        atomic_init(&_pausedAtomic, NO);
        atomic_init(&_verifyInFlightAtomic, NO);
        dispatch_queue_attr_t attr = dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0);
        _workerQueue = dispatch_queue_create("com.william.cove.stock-dock-suppressor", attr);
    }
    return self;
}

- (void)dealloc {
    [_driftGuardTimer invalidate];
    _driftGuardTimer = nil;
    if (_workspaceObserverInstalled) {
        [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
        _workspaceObserverInstalled = NO;
    }
    [self disarmCrashRestoreWatchdog];
}

- (BOOL)isSuppressing {
    return atomic_load(&_suppressingAtomic);
}

- (BOOL)paused {
    return atomic_load(&_pausedAtomic);
}

- (void)setPaused:(BOOL)paused {
    atomic_store(&_pausedAtomic, paused);
}

- (pid_t)activeWatchdogPID {
    os_unfair_lock_lock(&_watchdogLock);
    pid_t pid = _watchdogPID;
    os_unfair_lock_unlock(&_watchdogLock);
    return pid;
}

#pragma mark - Preferences Snapshot / Suppression / Restore

- (NSDictionary<NSString *, id> *)readCurrentManagedValues {
    CFStringRef domainRef = (__bridge CFStringRef)self.dockDomain;
    CFPreferencesAppSynchronize(domainRef);
    NSMutableDictionary<NSString *, id> *out = [NSMutableDictionary dictionary];
    for (NSString *key in [DKStockDockSuppressor managedDockPreferenceKeys]) {
        CFPropertyListRef val = CFPreferencesCopyAppValue((__bridge CFStringRef)key, domainRef);
        if (val) {
            out[key] = CFBridgingRelease(val);
        }
    }
    return out;
}

- (NSDictionary<NSString *, id> *)cleanFallbackBackupRecord {
    return @{
        @"version": @1,
        @"domain": self.dockDomain,
        @"values": @{ @"autohide": @YES },
        @"absent": @[
            @"autohide-delay",
            @"autohide-immutable",
            @"digduration-duration",
            @"digduration-perframe",
            @"digduration-angle",
            @"no-bouncing",
        ],
    };
}

- (NSDictionary<NSString *, id> *)ensureBackupSnapshotLoadedOrCreated {
    NSFileManager *fm = NSFileManager.defaultManager;
    if ([fm fileExistsAtPath:self.backupFilePath]) {
        NSDictionary *existing = [NSDictionary dictionaryWithContentsOfFile:self.backupFilePath];
        if ([existing isKindOfClass:[NSDictionary class]] &&
            [existing[@"values"] isKindOfClass:[NSDictionary class]] &&
            [existing[@"absent"] isKindOfClass:[NSArray class]]) {
            if (![DKStockDockSuppressor isPreferenceDictionarySuppressedByCove:existing[@"values"]]) {
                return existing;
            }
        }
    }

    NSDictionary<NSString *, id> *current = [self readCurrentManagedValues];
    NSDictionary<NSString *, id> *record = nil;
    if ([DKStockDockSuppressor isPreferenceDictionarySuppressedByCove:current]) {
        record = [self cleanFallbackBackupRecord];
    } else {
        NSMutableDictionary<NSString *, id> *vals = [NSMutableDictionary dictionary];
        NSMutableArray<NSString *> *absent = [NSMutableArray array];
        for (NSString *key in [DKStockDockSuppressor managedDockPreferenceKeys]) {
            id v = current[key];
            if (v) {
                vals[key] = v;
            } else {
                [absent addObject:key];
            }
        }
        record = @{
            @"version": @1,
            @"domain": self.dockDomain,
            @"values": vals,
            @"absent": absent,
        };
    }

    NSString *dir = self.backupFilePath.stringByDeletingLastPathComponent;
    if (dir.length > 0) {
        [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    }
    NSData *plistData = [NSPropertyListSerialization dataWithPropertyList:record
                                                                   format:NSPropertyListXMLFormat_v1_0
                                                                  options:0
                                                                    error:nil];
    if (plistData) {
        [plistData writeToFile:self.backupFilePath options:NSDataWritingAtomic error:nil];
    }
    return record;
}

- (BOOL)areAllSuppressionKeysAppliedInDictionary:(NSDictionary<NSString *, id> *)cur {
    if (![cur[@"autohide"] isKindOfClass:[NSNumber class]] || ![cur[@"autohide"] boolValue]) return NO;
    if (![cur[@"autohide-immutable"] isKindOfClass:[NSNumber class]] || ![cur[@"autohide-immutable"] boolValue]) return NO;
    if (![cur[@"no-bouncing"] isKindOfClass:[NSNumber class]] || ![cur[@"no-bouncing"] boolValue]) return NO;

    NSNumber *delay = cur[@"autohide-delay"];
    NSNumber *digD  = cur[@"digduration-duration"];
    NSNumber *digPF = cur[@"digduration-perframe"];
    NSNumber *digA  = cur[@"digduration-angle"];

    if (![delay isKindOfClass:[NSNumber class]] || fabsf(delay.floatValue - kDKSuppressedAutoHideDelay) > 1.0f) return NO;
    if (![digD  isKindOfClass:[NSNumber class]] || fabsf(digD.floatValue - kDKSuppressedDigDuration) > 1.0f) return NO;
    if (![digPF isKindOfClass:[NSNumber class]] || digPF.floatValue >= 0.0f) return NO;
    if (![digA  isKindOfClass:[NSNumber class]] || fabsf(digA.floatValue - kDKSuppressedDigAngle) > 0.001f) return NO;
    return YES;
}

- (BOOL)writeSuppressionKeysAndReturnChanged {
    NSDictionary<NSString *, id> *before = [self readCurrentManagedValues];
    BOOL alreadyApplied = [self areAllSuppressionKeysAppliedInDictionary:before];

    CFStringRef domainRef = (__bridge CFStringRef)self.dockDomain;
    BOOL cleanedStaleTimeMod = NO;
    CFPropertyListRef staleMod = CFPreferencesCopyAppValue(CFSTR("autohide-time-modifier"), domainRef);
    if (staleMod) {
        id modObj = CFBridgingRelease(staleMod);
        // Clean up any extreme autohide-time-modifier left behind by older builds (prevents Dock animation deadlock).
        if ([modObj isKindOfClass:[NSNumber class]] && [modObj floatValue] >= 100000.0f) {
            CFPreferencesSetAppValue(CFSTR("autohide-time-modifier"), NULL, domainRef);
            cleanedStaleTimeMod = YES;
        }
    }

    CFPreferencesSetAppValue(CFSTR("autohide"), kCFBooleanTrue, domainRef);
    CFPreferencesSetAppValue(CFSTR("autohide-delay"), (__bridge CFNumberRef)@(kDKSuppressedAutoHideDelay), domainRef);
    CFPreferencesSetAppValue(CFSTR("autohide-immutable"), kCFBooleanTrue, domainRef);
    CFPreferencesSetAppValue(CFSTR("digduration-duration"), (__bridge CFNumberRef)@(kDKSuppressedDigDuration), domainRef);
    CFPreferencesSetAppValue(CFSTR("digduration-perframe"), (__bridge CFNumberRef)@(kDKSuppressedDigPerFrame), domainRef);
    CFPreferencesSetAppValue(CFSTR("digduration-angle"), (__bridge CFNumberRef)@(kDKSuppressedDigAngle), domainRef);
    CFPreferencesSetAppValue(CFSTR("no-bouncing"), kCFBooleanTrue, domainRef);
    CFPreferencesAppSynchronize(domainRef);

    return (!alreadyApplied || cleanedStaleTimeMod);
}

- (BOOL)restorePreferencesFromBackupReturningOriginalAutoHide:(BOOL * _Nullable)outOriginalAutoHide {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSDictionary *record = nil;
    if ([fm fileExistsAtPath:self.backupFilePath]) {
        record = [NSDictionary dictionaryWithContentsOfFile:self.backupFilePath];
    }
    if (![record isKindOfClass:[NSDictionary class]] ||
        ![record[@"values"] isKindOfClass:[NSDictionary class]]) {
        NSDictionary<NSString *, id> *cur = [self readCurrentManagedValues];
        if (![DKStockDockSuppressor isPreferenceDictionarySuppressedByCove:cur]) {
            if (outOriginalAutoHide) {
                *outOriginalAutoHide = [cur[@"autohide"] isKindOfClass:[NSNumber class]] ? [cur[@"autohide"] boolValue] : NO;
            }
            return NO;
        }
        record = [self cleanFallbackBackupRecord];
    }

    NSDictionary<NSString *, id> *vals = record[@"values"];
    NSArray<NSString *> *absent = [record[@"absent"] isKindOfClass:[NSArray class]] ? record[@"absent"] : @[];
    CFStringRef domainRef = (__bridge CFStringRef)self.dockDomain;

    for (NSString *key in [DKStockDockSuppressor managedDockPreferenceKeys]) {
        id orig = vals[key];
        if (orig) {
            CFPreferencesSetAppValue((__bridge CFStringRef)key, (__bridge CFPropertyListRef)orig, domainRef);
        } else if ([absent containsObject:key] || vals[key] == nil) {
            CFPreferencesSetAppValue((__bridge CFStringRef)key, NULL, domainRef);
        }
    }
    // Also clean any leftover extreme autohide-time-modifier from older builds.
    CFPropertyListRef staleMod = CFPreferencesCopyAppValue(CFSTR("autohide-time-modifier"), domainRef);
    if (staleMod) {
        id modObj = CFBridgingRelease(staleMod);
        if ([modObj isKindOfClass:[NSNumber class]] && [modObj floatValue] >= 100000.0f) {
            CFPreferencesSetAppValue(CFSTR("autohide-time-modifier"), NULL, domainRef);
        }
    }
    CFPreferencesAppSynchronize(domainRef);
    [fm removeItemAtPath:self.backupFilePath error:nil];

    if (outOriginalAutoHide) {
        id ah = vals[@"autohide"];
        *outOriginalAutoHide = [ah isKindOfClass:[NSNumber class]] ? [ah boolValue] : NO;
    }
    return YES;
}

#pragma mark - Live Dock.app Reload (SIGTERM -> 350ms -> SIGKILL Fallback; Runs Off Main Thread)

- (void)reloadStockDockProcessRateLimited:(BOOL)rateLimited {
    if (!self.applyLiveSystemActions) return;
    double now = CACurrentMediaTime();
    if (rateLimited && (now - self.lastDockReloadSec) < kDKMinDockReloadIntervalSec) {
        return;
    }
    self.lastDockReloadSec = now;

    // Collect existing com.apple.dock PIDs, send clean SIGTERM first, wait up to 350ms, and
    // escalate to SIGKILL ONLY for those exact PIDs if Dock.app failed to exit (prevents a
    // wedged Dock.app process from hanging CoreDock IPC or keeping stale prefs cached in RAM).
    NSArray<NSRunningApplication *> *docks = [NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.apple.dock"];
    NSMutableArray<NSNumber *> *targetPIDs = [NSMutableArray arrayWithCapacity:docks.count];
    for (NSRunningApplication *app in docks) {
        pid_t pid = app.processIdentifier;
        if (pid > 1) {
            [targetPIDs addObject:@(pid)];
            kill(pid, SIGTERM);
        }
    }
    if (targetPIDs.count == 0) return;

    for (int waitedMs = 0; waitedMs < 350; waitedMs += 25) {
        BOOL anyAlive = NO;
        for (NSNumber *pidNum in targetPIDs) {
            if (kill((pid_t)pidNum.intValue, 0) == 0) {
                anyAlive = YES;
                break;
            }
        }
        if (!anyAlive) return;
        usleep(25000);
    }
    for (NSNumber *pidNum in targetPIDs) {
        pid_t pid = (pid_t)pidNum.intValue;
        if (kill(pid, 0) == 0) {
            kill(pid, SIGKILL);
        }
    }
}

#pragma mark - Kernel-Guaranteed Out-of-Process Crash-Restore Pipe Watchdog

static NSString *DKFormatWatchdogSpecForKey(NSString *key, NSDictionary<NSString *, id> *vals) {
    id v = vals[key];
    if (!v || ![v isKindOfClass:[NSNumber class]]) {
        return @"__DELETE__";
    }
    BOOL isBoolKey = [key isEqualToString:@"autohide"] ||
                     [key isEqualToString:@"autohide-immutable"] ||
                     [key isEqualToString:@"no-bouncing"];
    if (isBoolKey) {
        return [v boolValue] ? @"bool:true" : @"bool:false";
    }
    double dv = [v doubleValue];
    if (!isfinite(dv)) return @"__DELETE__";
    return [NSString stringWithFormat:@"float:%.6g", dv];
}

- (BOOL)armCrashRestoreWatchdogWithOutWriteFD:(int * _Nullable)outWriteFD
                                       outPID:(pid_t * _Nullable)outPID {
    NSDictionary<NSString *, id> *record = [self ensureBackupSnapshotLoadedOrCreated];
    NSDictionary<NSString *, id> *vals = [record[@"values"] isKindOfClass:[NSDictionary class]] ? record[@"values"] : @{};

    os_unfair_lock_lock(&_watchdogLock);
    BOOL alreadyAlive = (_watchdogWriteFD >= 0 && _watchdogPID > 0 && kill(_watchdogPID, 0) == 0);
    if (alreadyAlive) {
        if (outWriteFD) *outWriteFD = _watchdogWriteFD;
        if (outPID) *outPID = _watchdogPID;
        os_unfair_lock_unlock(&_watchdogLock);
        return YES;
    }
    if (_watchdogWriteFD >= 0) {
        close(_watchdogWriteFD);
        _watchdogWriteFD = -1;
    }
    if (_watchdogPID > 0) {
        int st = 0;
        (void)waitpid(_watchdogPID, &st, WNOHANG);
        _watchdogPID = -1;
    }

    int fds[2] = { -1, -1 };
    if (pipe(fds) != 0) {
        os_unfair_lock_unlock(&_watchdogLock);
        return NO;
    }
    int rfd = fds[0];
    int wfd = fds[1];
    int wflags = fcntl(wfd, F_GETFD);
    if (wflags >= 0) {
        (void)fcntl(wfd, F_SETFD, wflags | FD_CLOEXEC);
    }

    // Pure macOS built-in /bin/sh + /usr/bin/defaults + /usr/bin/pgrep (ZERO Python/CLT dependency).
    // Uses SIGTERM -> 350ms -> targeted SIGKILL on old Dock PIDs only so newly respawned Dock is never killed.
    static const char *kWatchdogScript =
        "IFS= read -r cmd || true\n"
        "[ \"$cmd\" = \"disarm\" ] && exit 0\n"
        "restore_key() {\n"
        "  k=\"$1\"; spec=\"$2\"\n"
        "  if [ \"$spec\" = \"__DELETE__\" ]; then\n"
        "    /usr/bin/defaults delete \"$COVE_DOCK_DOMAIN\" \"$k\" 2>/dev/null || true\n"
        "  else\n"
        "    t=\"${spec%%:*}\"; v=\"${spec#*:}\"\n"
        "    /usr/bin/defaults write \"$COVE_DOCK_DOMAIN\" \"$k\" \"-$t\" \"$v\" 2>/dev/null || true\n"
        "  fi\n"
        "}\n"
        "restore_key autohide \"$COVE_R_AUTOHIDE\"\n"
        "restore_key autohide-delay \"$COVE_R_DELAY\"\n"
        "restore_key autohide-immutable \"$COVE_R_IMMUT\"\n"
        "restore_key digduration-duration \"$COVE_R_DIG_DUR\"\n"
        "restore_key digduration-perframe \"$COVE_R_DIG_PF\"\n"
        "restore_key digduration-angle \"$COVE_R_DIG_ANG\"\n"
        "restore_key no-bouncing \"$COVE_R_NOBOUNCE\"\n"
        "/bin/rm -f \"$COVE_DOCK_BACKUP\" 2>/dev/null || true\n"
        "if [ \"$COVE_DOCK_RESTART\" = \"1\" ]; then\n"
        "  OLD_PIDS=$(/usr/bin/pgrep -x Dock 2>/dev/null || true)\n"
        "  for p in $OLD_PIDS; do /bin/kill -TERM \"$p\" 2>/dev/null || true; done\n"
        "  /bin/sleep 0.35\n"
        "  for p in $OLD_PIDS; do /bin/kill -0 \"$p\" 2>/dev/null && /bin/kill -KILL \"$p\" 2>/dev/null || true; done\n"
        "fi\n";

    NSMutableDictionary<NSString *, NSString *> *envDict = [NSMutableDictionary dictionary];
    if (environ) {
        for (char **e = environ; *e != NULL; ++e) {
            NSString *entry = [NSString stringWithUTF8String:*e];
            NSRange eq = [entry rangeOfString:@"="];
            if (eq.location != NSNotFound && eq.location > 0) {
                envDict[[entry substringToIndex:eq.location]] = [entry substringFromIndex:eq.location + 1];
            }
        }
    }
    envDict[@"COVE_DOCK_DOMAIN"]  = self.dockDomain;
    envDict[@"COVE_DOCK_BACKUP"]  = self.backupFilePath;
    envDict[@"COVE_DOCK_RESTART"] = self.applyLiveSystemActions ? @"1" : @"0";
    envDict[@"COVE_R_AUTOHIDE"]   = DKFormatWatchdogSpecForKey(@"autohide", vals);
    envDict[@"COVE_R_DELAY"]      = DKFormatWatchdogSpecForKey(@"autohide-delay", vals);
    envDict[@"COVE_R_IMMUT"]      = DKFormatWatchdogSpecForKey(@"autohide-immutable", vals);
    envDict[@"COVE_R_DIG_DUR"]    = DKFormatWatchdogSpecForKey(@"digduration-duration", vals);
    envDict[@"COVE_R_DIG_PF"]     = DKFormatWatchdogSpecForKey(@"digduration-perframe", vals);
    envDict[@"COVE_R_DIG_ANG"]    = DKFormatWatchdogSpecForKey(@"digduration-angle", vals);
    envDict[@"COVE_R_NOBOUNCE"]   = DKFormatWatchdogSpecForKey(@"no-bouncing", vals);

    NSMutableArray<NSString *> *envStrings = [NSMutableArray arrayWithCapacity:envDict.count];
    for (NSString *k in envDict) {
        [envStrings addObject:[NSString stringWithFormat:@"%@=%@", k, envDict[k]]];
    }
    char **childEnv = calloc(envStrings.count + 1, sizeof(char *));
    if (!childEnv) {
        close(rfd);
        close(wfd);
        os_unfair_lock_unlock(&_watchdogLock);
        return NO;
    }
    for (NSUInteger i = 0; i < envStrings.count; ++i) {
        childEnv[i] = (char *)envStrings[i].UTF8String;
    }

    posix_spawn_file_actions_t fa;
    posix_spawn_file_actions_init(&fa);
    posix_spawn_file_actions_adddup2(&fa, rfd, STDIN_FILENO);
    posix_spawn_file_actions_addclose(&fa, rfd);
    posix_spawn_file_actions_addclose(&fa, wfd);
    posix_spawn_file_actions_addopen(&fa, STDOUT_FILENO, "/dev/null", O_WRONLY, 0);
    posix_spawn_file_actions_addopen(&fa, STDERR_FILENO, "/dev/null", O_WRONLY, 0);

    char *argv[] = { (char *)"/bin/sh", (char *)"-c", (char *)kWatchdogScript, NULL };
    pid_t pid = -1;
    int rc = posix_spawn(&pid, "/bin/sh", &fa, NULL, argv, childEnv);
    posix_spawn_file_actions_destroy(&fa);
    free(childEnv);
    close(rfd);

    if (rc != 0 || pid <= 0) {
        close(wfd);
        os_unfair_lock_unlock(&_watchdogLock);
        return NO;
    }

    _watchdogWriteFD = wfd;
    _watchdogPID = pid;
    if (outWriteFD) *outWriteFD = wfd;
    if (outPID) *outPID = pid;
    os_unfair_lock_unlock(&_watchdogLock);
    return YES;
}

- (void)disarmCrashRestoreWatchdog {
    os_unfair_lock_lock(&_watchdogLock);
    int fd = _watchdogWriteFD;
    pid_t pid = _watchdogPID;
    _watchdogWriteFD = -1;
    _watchdogPID = -1;
    os_unfair_lock_unlock(&_watchdogLock);

    if (fd >= 0) {
        const char msg[] = "disarm\n";
        ssize_t ignored = write(fd, msg, sizeof(msg) - 1);
        (void)ignored;
        close(fd);
    }
    if (pid > 0) {
        int status = 0;
        int waitedMs = 0;
        while (waitedMs < 1000) {
            pid_t r = waitpid(pid, &status, WNOHANG);
            if (r == pid || (r < 0 && errno == ECHILD)) {
                return;
            }
            usleep(5000);
            waitedMs += 5;
        }
        kill(pid, SIGKILL);
        (void)waitpid(pid, &status, 0);
    }
}

- (pid_t)simulateCrashCloseWatchdogFDForTesting {
    os_unfair_lock_lock(&_watchdogLock);
    int fd = _watchdogWriteFD;
    pid_t pid = _watchdogPID;
    _watchdogWriteFD = -1;
    _watchdogPID = -1;
    os_unfair_lock_unlock(&_watchdogLock);
    if (fd >= 0) {
        close(fd);
    }
    return pid;
}

#pragma mark - Lifecycle & Non-Blocking Background Drift Watchdog

- (void)applyInitialSuppressionOnWorker {
    if (!atomic_load(&_suppressingAtomic)) return;
    [self ensureBackupSnapshotLoadedOrCreated];
    BOOL prefsChanged = [self writeSuppressionKeysAndReturnChanged];
    [self armCrashRestoreWatchdogWithOutWriteFD:NULL outPID:NULL];

    if (self.applyLiveSystemActions) {
        BOOL timedOut = NO;
        BOOL liveAutoHide = [DKStockDockSuppressor liveCoreDockAutoHideEnabledWithTimedOut:&timedOut];
        CGRect liveRect = [DKStockDockSuppressor liveCoreDockRect];
        BOOL visibleNow = [DKStockDockSuppressor isCoreDockRectVisibleOnScreen:liveRect];

        if (prefsChanged || timedOut) {
            [self reloadStockDockProcessRateLimited:NO];
        } else if (!liveAutoHide || visibleNow) {
            // Fast 0.3ms IPC re-hide without restarting Dock.app; also clears any stale visibleFrame shrink.
            DKResolveCoreDockSymbolsOnce();
            if (gCoreDockSetAutoHide) {
                gCoreDockSetAutoHide(true);
            }
        }
    }
}

- (BOOL)startSuppressing {
    atomic_store(&_suppressingAtomic, YES);

    if (!self.applyLiveSystemActions) {
        // Synchronous path in isolated unit tests (zero live CoreDock IPC / zero Dock reload).
        [self ensureBackupSnapshotLoadedOrCreated];
        [self writeSuppressionKeysAndReturnChanged];
        [self armCrashRestoreWatchdogWithOutWriteFD:NULL outPID:NULL];
        return YES;
    }

    // Live production path: NEVER block Cove's main thread or HID EventTap!
    if (!self.workspaceObserverInstalled) {
        [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self
                                                           selector:@selector(handleWorkspaceDidLaunchApp:)
                                                               name:NSWorkspaceDidLaunchApplicationNotification
                                                             object:nil];
        self.workspaceObserverInstalled = YES;
    }
    [self ensureDriftGuardTimerRunning];

    __weak typeof(self) weakSelf = self;
    dispatch_async(self.workerQueue, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        [s applyInitialSuppressionOnWorker];
    });
    return YES;
}

- (BOOL)stopSuppressingAndRestore {
    atomic_store(&_suppressingAtomic, NO);
    [self.driftGuardTimer invalidate];
    self.driftGuardTimer = nil;
    if (self.workspaceObserverInstalled) {
        [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
        self.workspaceObserverInstalled = NO;
    }

    // Drain any in-flight background worker step so restore never races start/verify.
    __block BOOL restored = NO;
    dispatch_sync(self.workerQueue, ^{
        [self disarmCrashRestoreWatchdog];
        BOOL origAutoHide = NO;
        restored = [self restorePreferencesFromBackupReturningOriginalAutoHide:&origAutoHide];
        (void)origAutoHide;
        if (restored && self.applyLiveSystemActions) {
            [self reloadStockDockProcessRateLimited:NO];
        }
    });
    return restored;
}

- (void)ensureDriftGuardTimerRunning {
    if (self.driftGuardTimer || !self.applyLiveSystemActions || !atomic_load(&_suppressingAtomic)) return;
    __weak typeof(self) weakSelf = self;
    NSTimer *t = [NSTimer scheduledTimerWithTimeInterval:10.0 repeats:YES block:^(NSTimer * _Nonnull timer) {
        (void)timer;
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !atomic_load(&s->_suppressingAtomic) || atomic_load(&s->_pausedAtomic)) return;
        [s verifyAndReassertIfNeeded];
    }];
    t.tolerance = 2.0;
    self.driftGuardTimer = t;
}

- (void)handleWorkspaceDidLaunchApp:(NSNotification *)note {
    if (!atomic_load(&_suppressingAtomic) || !self.applyLiveSystemActions) return;
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    if (![app.bundleIdentifier isEqualToString:@"com.apple.dock"]) return;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(400 * NSEC_PER_MSEC)), self.workerQueue, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !atomic_load(&s->_suppressingAtomic) || atomic_load(&s->_pausedAtomic)) return;
        [s verifyAndReassertOnWorker];
    });
}

- (BOOL)verifyAndReassertOnWorker {
    if (!atomic_load(&_suppressingAtomic)) return NO;
    NSDictionary<NSString *, id> *cur = [self readCurrentManagedValues];
    BOOL prefsDrifted = ![self areAllSuppressionKeysAppliedInDictionary:cur];

    BOOL liveDrifted = NO;
    BOOL timedOut = NO;
    if (self.applyLiveSystemActions) {
        CGRect r = [DKStockDockSuppressor liveCoreDockRect];
        BOOL visible = [DKStockDockSuppressor isCoreDockRectVisibleOnScreen:r];
        BOOL ah = [DKStockDockSuppressor liveCoreDockAutoHideEnabledWithTimedOut:&timedOut];
        // Never misinterpret a slow transient IPC timeout as autohide==NO; only treat an
        // authoritative fast answer (ah==NO && !timedOut) or visible rect as drift.
        liveDrifted = (visible || (!ah && !timedOut));
    }

    if (!prefsDrifted && !liveDrifted && !timedOut) {
        return NO;
    }

    if (prefsDrifted) {
        [self writeSuppressionKeysAndReturnChanged];
    }
    if (self.applyLiveSystemActions) {
        if (prefsDrifted || timedOut) {
            [self reloadStockDockProcessRateLimited:YES];
        } else if (liveDrifted) {
            // Fast 0.3ms IPC re-hide without restarting Dock.app; restores full NSScreen.visibleFrame immediately.
            DKResolveCoreDockSymbolsOnce();
            if (gCoreDockSetAutoHide) {
                gCoreDockSetAutoHide(true);
            }
        }
    }
    return YES;
}

- (BOOL)verifyAndReassertIfNeeded {
    if (!atomic_load(&_suppressingAtomic)) return NO;
    if (!self.applyLiveSystemActions) {
        return [self verifyAndReassertOnWorker];
    }

    // Never block Cove's main thread or HID EventTap! Coalesce concurrent requests on workerQueue.
    BOOL expected = NO;
    if (!atomic_compare_exchange_strong(&_verifyInFlightAtomic, &expected, YES)) {
        return NO;
    }
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.workerQueue, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (s) {
            [s verifyAndReassertOnWorker];
            atomic_store(&s->_verifyInFlightAtomic, NO);
        }
    });
    return NO;
}

@end
