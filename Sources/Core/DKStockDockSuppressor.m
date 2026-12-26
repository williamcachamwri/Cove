#import "DKStockDockSuppressor.h"
#import <CoreFoundation/CoreFoundation.h>
#import <dlfcn.h>
#import <errno.h>
#import <fcntl.h>
#import <math.h>
#import <os/lock.h>
#import <signal.h>
#import <spawn.h>
#import <sys/wait.h>
#import <unistd.h>

extern char **environ;

// Safe extreme suppression constants verified against macOS 14-27 Dock.app arm64e assembly:
//   - 1e6 seconds (~11.5 days) * 1e9 ns = 1e15 << INT64_MAX (9.22e18): zero fcvtzs overflow!
static const float kDKSuppressedAutoHideDelay        = 1000000.0f;
static const float kDKSuppressedAutoHideTimeModifier = 1000000.0f;
static const float kDKSuppressedDigDuration          = 1000000.0f;
static const float kDKSuppressedDigPerFrame          = -1.0f;
static const float kDKSuppressedDigAngle             = 0.0f;
static const double kDKMinDockReloadIntervalSec      = 4.0;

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
}
@property (nonatomic, assign, readwrite, getter=isSuppressing) BOOL suppressing;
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
        @"autohide-time-modifier",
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
    id mod   = dict[@"autohide-time-modifier"];
    id digPF = dict[@"digduration-perframe"];
    BOOL extremeDelay = ([delay isKindOfClass:[NSNumber class]] && [delay floatValue] >= 100000.0f);
    BOOL extremeMod   = ([mod isKindOfClass:[NSNumber class]] && [mod floatValue] >= 100000.0f);
    BOOL impossiblePF = ([digPF isKindOfClass:[NSNumber class]] && [digPF floatValue] < 0.0f);
    return (extremeDelay && (extremeMod || impossiblePF));
}

+ (nullable NSDictionary<NSString *, id> *)loadOriginalBackupValuesAtPath:(NSString *)backupPath {
    if (backupPath.length == 0) return nil;
    NSDictionary *raw = [NSDictionary dictionaryWithContentsOfFile:backupPath];
    if (![raw isKindOfClass:[NSDictionary class]]) return nil;
    NSDictionary *vals = raw[@"values"];
    return [vals isKindOfClass:[NSDictionary class]] ? vals : nil;
}

+ (BOOL)liveCoreDockAutoHideEnabled {
    DKResolveCoreDockSymbolsOnce();
    return gCoreDockGetAutoHide ? (gCoreDockGetAutoHide() ? YES : NO) : YES;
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
    // Used ONLY if backup file was lost while com.apple.dock still held Cove's extreme values
    // (e.g., manual deletion of backup file after power loss): never preserves sentinel values.
    return @{
        @"version": @1,
        @"domain": self.dockDomain,
        @"values": @{ @"autohide": @YES },
        @"absent": @[
            @"autohide-delay",
            @"autohide-time-modifier",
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
    NSNumber *mod   = cur[@"autohide-time-modifier"];
    NSNumber *digD  = cur[@"digduration-duration"];
    NSNumber *digPF = cur[@"digduration-perframe"];
    NSNumber *digA  = cur[@"digduration-angle"];

    if (![delay isKindOfClass:[NSNumber class]] || fabsf(delay.floatValue - kDKSuppressedAutoHideDelay) > 1.0f) return NO;
    if (![mod   isKindOfClass:[NSNumber class]] || fabsf(mod.floatValue - kDKSuppressedAutoHideTimeModifier) > 1.0f) return NO;
    if (![digD  isKindOfClass:[NSNumber class]] || fabsf(digD.floatValue - kDKSuppressedDigDuration) > 1.0f) return NO;
    if (![digPF isKindOfClass:[NSNumber class]] || digPF.floatValue >= 0.0f) return NO;
    if (![digA  isKindOfClass:[NSNumber class]] || fabsf(digA.floatValue - kDKSuppressedDigAngle) > 0.001f) return NO;
    return YES;
}

- (BOOL)writeSuppressionKeysAndReturnChanged {
    NSDictionary<NSString *, id> *before = [self readCurrentManagedValues];
    BOOL alreadyApplied = [self areAllSuppressionKeysAppliedInDictionary:before];

    CFStringRef domainRef = (__bridge CFStringRef)self.dockDomain;
    CFPreferencesSetAppValue(CFSTR("autohide"), kCFBooleanTrue, domainRef);
    CFPreferencesSetAppValue(CFSTR("autohide-delay"), (__bridge CFNumberRef)@(kDKSuppressedAutoHideDelay), domainRef);
    CFPreferencesSetAppValue(CFSTR("autohide-time-modifier"), (__bridge CFNumberRef)@(kDKSuppressedAutoHideTimeModifier), domainRef);
    CFPreferencesSetAppValue(CFSTR("autohide-immutable"), kCFBooleanTrue, domainRef);
    CFPreferencesSetAppValue(CFSTR("digduration-duration"), (__bridge CFNumberRef)@(kDKSuppressedDigDuration), domainRef);
    CFPreferencesSetAppValue(CFSTR("digduration-perframe"), (__bridge CFNumberRef)@(kDKSuppressedDigPerFrame), domainRef);
    CFPreferencesSetAppValue(CFSTR("digduration-angle"), (__bridge CFNumberRef)@(kDKSuppressedDigAngle), domainRef);
    CFPreferencesSetAppValue(CFSTR("no-bouncing"), kCFBooleanTrue, domainRef);
    CFPreferencesAppSynchronize(domainRef);

    return !alreadyApplied;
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
    CFPreferencesAppSynchronize(domainRef);
    [fm removeItemAtPath:self.backupFilePath error:nil];

    if (outOriginalAutoHide) {
        id ah = vals[@"autohide"];
        *outOriginalAutoHide = [ah isKindOfClass:[NSNumber class]] ? [ah boolValue] : NO;
    }
    return YES;
}

#pragma mark - Live Dock.app Reload (Keeps Dock.app Running in Background)

- (void)reloadStockDockProcessRateLimited:(BOOL)rateLimited {
    if (!self.applyLiveSystemActions) return;
    double now = CACurrentMediaTime();
    if (rateLimited && (now - self.lastDockReloadSec) < kDKMinDockReloadIntervalSec) {
        return;
    }
    self.lastDockReloadSec = now;

    // Send a single clean SIGTERM to com.apple.dock so launchd immediately respawns Dock.app
    // in the background (~120ms) with our updated com.apple.dock preferences loaded from frame 0.
    // Never SIGSTOP or kill-loop Dock.app: Spaces, Mission Control, Wallpaper & Cmd+Tab need it alive!
    NSArray<NSRunningApplication *> *docks = [NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.apple.dock"];
    for (NSRunningApplication *app in docks) {
        pid_t pid = app.processIdentifier;
        if (pid > 1) {
            kill(pid, SIGTERM);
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

    // Pure macOS built-in /bin/sh + /usr/bin/defaults + /usr/bin/killall (ZERO Python/CLT dependency).
    // All values are strictly typed env vars ("__DELETE__", "bool:true|false", or "float:<num>").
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
        "restore_key autohide-time-modifier \"$COVE_R_MOD\"\n"
        "restore_key autohide-immutable \"$COVE_R_IMMUT\"\n"
        "restore_key digduration-duration \"$COVE_R_DIG_DUR\"\n"
        "restore_key digduration-perframe \"$COVE_R_DIG_PF\"\n"
        "restore_key digduration-angle \"$COVE_R_DIG_ANG\"\n"
        "restore_key no-bouncing \"$COVE_R_NOBOUNCE\"\n"
        "/bin/rm -f \"$COVE_DOCK_BACKUP\" 2>/dev/null || true\n"
        "if [ \"$COVE_DOCK_RESTART\" = \"1\" ]; then\n"
        "  /usr/bin/killall -TERM Dock 2>/dev/null || true\n"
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
    envDict[@"COVE_R_MOD"]        = DKFormatWatchdogSpecForKey(@"autohide-time-modifier", vals);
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

#pragma mark - Lifecycle & Active Drift Watchdog

- (BOOL)startSuppressing {
    [self ensureBackupSnapshotLoadedOrCreated];
    BOOL liveAutoHide = YES;
    BOOL visibleNow = NO;
    if (self.applyLiveSystemActions) {
        DKResolveCoreDockSymbolsOnce();
        liveAutoHide = [DKStockDockSuppressor liveCoreDockAutoHideEnabled];
        CGRect liveRect = [DKStockDockSuppressor liveCoreDockRect];
        visibleNow = [DKStockDockSuppressor isCoreDockRectVisibleOnScreen:liveRect];
        if (!liveAutoHide && gCoreDockSetAutoHide) {
            gCoreDockSetAutoHide(true);
        }
    }
    BOOL prefsChanged = [self writeSuppressionKeysAndReturnChanged];
    [self armCrashRestoreWatchdogWithOutWriteFD:NULL outPID:NULL];
    self.suppressing = YES;

    if (self.applyLiveSystemActions) {
        // Reload Dock.app once if keys changed OR if Dock was currently visible / non-autohide
        // so DockBarMouseEventHandler & DockBar pick up all 8 suppression keys from frame 0.
        if (prefsChanged || !liveAutoHide || visibleNow) {
            [self reloadStockDockProcessRateLimited:NO];
        }

        if (!self.workspaceObserverInstalled) {
            [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self
                                                               selector:@selector(handleWorkspaceDidLaunchApp:)
                                                                   name:NSWorkspaceDidLaunchApplicationNotification
                                                                 object:nil];
            self.workspaceObserverInstalled = YES;
        }
        [self ensureDriftGuardTimerRunning];
    }
    return YES;
}

- (BOOL)stopSuppressingAndRestore {
    self.suppressing = NO;
    [self.driftGuardTimer invalidate];
    self.driftGuardTimer = nil;
    if (self.workspaceObserverInstalled) {
        [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
        self.workspaceObserverInstalled = NO;
    }

    // Disarm crash watchdog BEFORE restoring so it never races our synchronous restore.
    [self disarmCrashRestoreWatchdog];

    BOOL origAutoHide = NO;
    BOOL restored = [self restorePreferencesFromBackupReturningOriginalAutoHide:&origAutoHide];
    (void)origAutoHide;
    if (restored && self.applyLiveSystemActions) {
        // Reload Dock.app cleanly so autohide-immutable is unlocked and user's original
        // autohide / autohide-delay / autohide-time-modifier / digduration-* / no-bouncing are loaded.
        [self reloadStockDockProcessRateLimited:NO];
    }
    return restored;
}

- (void)ensureDriftGuardTimerRunning {
    if (self.driftGuardTimer || !self.applyLiveSystemActions || !self.suppressing) return;
    __weak typeof(self) weakSelf = self;
    NSTimer *t = [NSTimer scheduledTimerWithTimeInterval:3.0 repeats:YES block:^(NSTimer * _Nonnull timer) {
        (void)timer;
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.suppressing || s.paused) return;
        [s verifyAndReassertIfNeeded];
    }];
    t.tolerance = 0.8;
    self.driftGuardTimer = t;
}

- (void)handleWorkspaceDidLaunchApp:(NSNotification *)note {
    if (!self.suppressing || !self.applyLiveSystemActions) return;
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    if (![app.bundleIdentifier isEqualToString:@"com.apple.dock"]) return;
    // Wait briefly for newly respawned Dock.app to initialize, then confirm it stayed hidden.
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(350 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.suppressing || s.paused) return;
        [s verifyAndReassertIfNeeded];
    });
}

- (BOOL)verifyAndReassertIfNeeded {
    if (!self.suppressing) return NO;
    NSDictionary<NSString *, id> *cur = [self readCurrentManagedValues];
    BOOL prefsDrifted = ![self areAllSuppressionKeysAppliedInDictionary:cur];

    BOOL liveDrifted = NO;
    if (self.applyLiveSystemActions) {
        BOOL ah = [DKStockDockSuppressor liveCoreDockAutoHideEnabled];
        CGRect r = [DKStockDockSuppressor liveCoreDockRect];
        BOOL visible = [DKStockDockSuppressor isCoreDockRectVisibleOnScreen:r];
        liveDrifted = (!ah || visible);
    }

    if (!prefsDrifted && !liveDrifted) {
        return NO;
    }

    [self writeSuppressionKeysAndReturnChanged];
    if (self.applyLiveSystemActions) {
        DKResolveCoreDockSymbolsOnce();
        if (gCoreDockSetAutoHide) {
            gCoreDockSetAutoHide(true);
        }
        [self reloadStockDockProcessRateLimited:YES];
    }
    return YES;
}

@end
