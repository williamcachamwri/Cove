#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#import <assert.h>
#import <math.h>
#import <sqlite3.h>
#import <stdio.h>
#import <string.h>
#import <unistd.h>
#import <PDFKit/PDFKit.h>
#import <signal.h>
#import <sys/wait.h>
#import "DKWindowMinimizeManager.h"
#import "DKNowPlayingMonitor.h"
#import "DKMessagesMonitor.h"
#import "DKSystemHUDMonitor.h"
#import "DKDropShelfController.h"
#import "DKStockDockSuppressor.h"
#import "DKPreferences.h"
#import "DKZAppsController.h"
#import "ZATrackpadGestureMonitor.h"
#import "ZAMultitouch.h"

// Private white-box declarations for focused regression testing without changing any public headers.
@interface DKWindowMinimizeManager (HardeningTest)
@property (nonatomic, strong) NSMutableArray<DKMinimizedWindowEntry *> *entries;
@property (nonatomic, strong) NSMutableSet<NSNumber *> *parkedWindowIDs;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSDictionary *> *pendingRecoveryByWID;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSDictionary *> *hiddenAppsRecoveryByPID;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSNumber *> *restoreRetryCountByWID;
@property (nonatomic, strong) dispatch_queue_t syncQueue;
- (BOOL)handleTappedKeyEvent:(CGEventRef)event;
- (BOOL)handleTappedMouseUpEvent:(CGEventRef)event;
- (void)armMinimizePressForWindowID:(CGWindowID)windowID
                                pid:(pid_t)pid
                              title:(nullable NSString *)title
                       windowBounds:(CGRect)windowBounds
                       buttonBounds:(CGRect)buttonBounds
                              flags:(CGEventFlags)flags;
- (void)recordPendingRecoveryForWindowID:(CGWindowID)wid
                                     pid:(pid_t)pid
                        bundleIdentifier:(nullable NSString *)bid
                            originalRect:(CGRect)origRect
                             parkedPoint:(CGPoint)parkPt
                                 retries:(NSInteger)retries;
- (void)recordHiddenAppRecoveryForPID:(pid_t)pid bundleIdentifier:(nullable NSString *)bid;
- (void)clearHiddenAppRecoveryForPID:(pid_t)pid;
- (void)persistParkedWindowsRecovery;
- (void)recoverOrphanedParkedWindowsOnQueue;
- (void)workspaceDidUnhideApp:(NSNotification *)note;
- (void)workspaceDidTerminateApp:(NSNotification *)note;
- (void)revealRealWindowForEntry:(DKMinimizedWindowEntry *)entry app:(NSRunningApplication *)app;
@end

@interface DKNowPlayingSnapshot (HardeningTest)
@property (nonatomic, assign) BOOL favoriteWasExplicit;
@property (nonatomic, assign) NSInteger favoriteState;
@end

@interface DKNowPlayingMonitor (HardeningTest)
@property (nonatomic, strong) dispatch_queue_t workerQueue;
@property (nonatomic, strong) NSMutableData *lineBuffer;
@property (nonatomic, assign) BOOL discardingOversizedLine;
@property (nonatomic, assign) BOOL workerMonitoring;
@property (nonatomic, assign) uint64_t streamGeneration;
@property (nonatomic, assign) NSUInteger streamRestartAttempts;
@property (nonatomic, strong, nullable) dispatch_source_t restartTimer;
@property (nonatomic, strong, nullable) DKNowPlayingSnapshot *internalSnapshot;
@property (nonatomic, assign) CFTimeInterval optimisticFavLockUntil;
@property (nonatomic, assign) BOOL optimisticFavoriteValue;
@property (nonatomic, copy, nullable) NSString *optimisticFavTrackKey;
@property (nonatomic, copy, nullable) NSString *lastFavoriteRefreshTrackKey;
- (BOOL)runAdapterSubprocessWithArguments:(NSArray<NSString *> *)args timeoutSeconds:(double)timeoutSec;
- (void)consumeOutputChunkOnWorker:(NSData *)chunk;
- (void)processAdapterLineOnWorker:(NSString *)line;
- (void)scheduleStreamRestartOnWorker;
- (void)tearDownStreamHelperOnWorker;
@end

@interface DKMessagesMonitor (HardeningTest)
@property (nonatomic, strong) dispatch_queue_t workerQueue;
@property (nonatomic, assign, readonly) uint64_t monitoringGeneration;
- (NSString *)chatDatabasePath;
- (void)refreshOnWorker;
@end

@interface DKTestMessagesMonitor : DKMessagesMonitor
@property (nonatomic, copy) NSString *customDBPath;
@end

@implementation DKTestMessagesMonitor
- (NSString *)chatDatabasePath {
    return self.customDBPath;
}
@end

static void drainMainAndQueue(dispatch_queue_t q) {
    dispatch_sync(q, ^{});
    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
}

@interface DKTestMinimizeManager : DKWindowMinimizeManager
@property (nonatomic, assign) NSUInteger minimizeCount;
@property (nonatomic, assign) NSUInteger minimizeAllCount;
@property (nonatomic, assign) BOOL minimizeShiftHeld;
@end

@implementation DKTestMinimizeManager
- (BOOL)minimizeWindowWithID:(CGWindowID)wid
                         pid:(pid_t)pid
                       title:(nullable NSString *)title
                 fallbackRect:(CGRect)rect
                   shiftHeld:(BOOL)shiftHeld
                 controlHeld:(BOOL)controlHeld
                  optionHeld:(BOOL)optionHeld
                 commandHeld:(BOOL)commandHeld {
    assert(wid == 123 && pid == 456);
    assert([title isEqualToString:@"Test window"]);
    assert(CGRectEqualToRect(rect, CGRectMake(100, 90, 800, 600)));
    assert(!controlHeld && !optionHeld && !commandHeld);
    self.minimizeShiftHeld = shiftHeld;
    self.minimizeCount++;
    return YES;
}
- (BOOL)minimizeAllWindowsForPID:(pid_t)pid
                 primaryWindowID:(CGWindowID)primaryWID
                       shiftHeld:(BOOL)shiftHeld
                     controlHeld:(BOOL)controlHeld {
    assert(pid == 456 && primaryWID == 123);
    (void)shiftHeld; (void)controlHeld;
    self.minimizeAllCount++;
    return YES;
}
@end

static void testMinimizeInput(void) {
    DKTestMinimizeManager *mgr = [[DKTestMinimizeManager alloc] init];
    CGEventRef key = CGEventCreateKeyboardEvent(NULL, kVK_ANSI_M, true);
    assert(key);
    // Cmd+Shift+M and Cmd+Ctrl+M remain reserved for foreground apps (Opt+Cmd+M is now batch minimize-all).
    const CGEventFlags modified[] = {
        kCGEventFlagMaskShift,
        kCGEventFlagMaskControl,
    };
    for (NSUInteger i = 0; i < sizeof(modified) / sizeof(modified[0]); ++i) {
        CGEventSetFlags(key, kCGEventFlagMaskCommand | modified[i]);
        assert(![mgr handleTappedKeyEvent:key]);
    }
    CFRelease(key);

    CGRect button = CGRectMake(130, 100, 12, 12);
    CGRect window = CGRectMake(100, 90, 800, 600);
    CGEventRef up = CGEventCreateMouseEvent(NULL, kCGEventLeftMouseUp,
                                           CGPointMake(147, 106), kCGMouseButtonLeft);
    assert(up);
    assert(![mgr handleTappedMouseUpEvent:up]);
    [mgr armMinimizePressForWindowID:123 pid:456 title:@"Test window"
                        windowBounds:window buttonBounds:button flags:kCGEventFlagMaskShift];
    // A long hold must neither minimize on down nor expire the matching release.
    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.65]];
    assert(mgr.minimizeCount == 0);
    assert([mgr handleTappedMouseUpEvent:up]); // Just outside the button, inside 6pt tolerance.
    assert(![mgr handleTappedMouseUpEvent:up]); // No duplicate swallow or action.
    drainMainAndQueue(mgr.syncQueue);
    assert(mgr.minimizeCount == 1 && mgr.minimizeShiftHeld);

    // Option+Click on yellow minimize button triggers synchronized batch minimize-all
    [mgr armMinimizePressForWindowID:123 pid:456 title:@"Test window"
                        windowBounds:window buttonBounds:button flags:kCGEventFlagMaskAlternate];
    assert([mgr handleTappedMouseUpEvent:up]);
    drainMainAndQueue(mgr.syncQueue);
    assert(mgr.minimizeAllCount == 1);

    [mgr armMinimizePressForWindowID:123 pid:456 title:@"Test window"
                        windowBounds:window buttonBounds:button flags:0];
    CGEventSetLocation(up, CGPointMake(149, 106)); // Drag-out release beyond 6pt.
    assert([mgr handleTappedMouseUpEvent:up]);
    drainMainAndQueue(mgr.syncQueue);
    assert(mgr.minimizeCount == 1);
    CFRelease(up);
    printf("  Minimize keyboard, Option+Click batch-all and paired mouse event tests passed\n");
}

#pragma mark - Window Recovery Tests

static void testWindowRecoverySafety(void) {
    NSString *parkedKey = @"dk.parked-windows-recovery";
    NSString *hiddenKey = @"dk.hidden-apps-recovery";
    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    id savedParkedOrig = [ud objectForKey:parkedKey];
    id savedHiddenOrig = [ud objectForKey:hiddenKey];
    [ud removeObjectForKey:parkedKey];
    [ud removeObjectForKey:hiddenKey];

    DKWindowMinimizeManager *mgr = [[DKWindowMinimizeManager alloc] init];

    // 1. Live non-terminated PID (current process) with bogus windowID that fails AX lookup
    //    must preserve recovery metadata if AX is unavailable, or clear conclusively if gone when AX trusted.
    //    Test bundleID mismatch (PID reuse) MUST discard stale record without touching current process!
    pid_t selfPID = NSProcessInfo.processInfo.processIdentifier;
    [mgr recordHiddenAppRecoveryForPID:selfPID bundleIdentifier:@"com.example.stale-reused-pid"];
    assert([ud arrayForKey:hiddenKey].count == 1);
    dispatch_sync(mgr.syncQueue, ^{
        [mgr recoverOrphanedParkedWindowsOnQueue];
    });
    assert([ud arrayForKey:hiddenKey].count == 0);

    // 2. Terminated PID recovery record MUST be discarded cleanly on recovery
    [mgr recordHiddenAppRecoveryForPID:999999 bundleIdentifier:@"com.example.dead"];
    [mgr recordPendingRecoveryForWindowID:888888
                                      pid:999999
                         bundleIdentifier:@"com.example.dead"
                             originalRect:CGRectMake(100, 100, 800, 600)
                              parkedPoint:CGPointMake(1679, 1049)
                                  retries:0];
    [mgr persistParkedWindowsRecovery];
    assert([ud arrayForKey:parkedKey].count == 1);
    assert([ud arrayForKey:hiddenKey].count == 1);
    dispatch_sync(mgr.syncQueue, ^{
        [mgr recoverOrphanedParkedWindowsOnQueue];
    });
    assert([ud arrayForKey:parkedKey].count == 0);
    assert([ud arrayForKey:hiddenKey].count == 0);

    // 3. Clearing hidden-app recovery on unhide prevents unhiding later manual Cmd+H
    [mgr recordHiddenAppRecoveryForPID:selfPID bundleIdentifier:@""];
    assert([ud arrayForKey:hiddenKey].count == 1);
    NSRunningApplication *selfApp = NSRunningApplication.currentApplication;
    NSNotification *unhideNote = [NSNotification notificationWithName:NSWorkspaceDidUnhideApplicationNotification
                                                               object:NSWorkspace.sharedWorkspace
                                                             userInfo:@{ NSWorkspaceApplicationKey: selfApp }];
    [mgr workspaceDidUnhideApp:unhideNote];
    assert([ud arrayForKey:hiddenKey].count == 0);

    // 4. Terminating an app clears both its pending parked recovery and hidden recovery
    [mgr recordHiddenAppRecoveryForPID:selfPID bundleIdentifier:@""];
    [mgr recordPendingRecoveryForWindowID:777771
                                      pid:selfPID
                         bundleIdentifier:@""
                             originalRect:CGRectMake(50, 50, 400, 300)
                              parkedPoint:CGPointMake(1439, 899)
                                  retries:0];
    [mgr persistParkedWindowsRecovery];
    assert([ud arrayForKey:parkedKey].count == 1);
    NSNotification *termNote = [NSNotification notificationWithName:NSWorkspaceDidTerminateApplicationNotification
                                                             object:NSWorkspace.sharedWorkspace
                                                           userInfo:@{ NSWorkspaceApplicationKey: selfApp }];
    [mgr workspaceDidTerminateApp:termNote];
    assert([ud arrayForKey:parkedKey].count == 0);
    assert([ud arrayForKey:hiddenKey].count == 0);

    // 5. Failed restore (when AX is untrusted or window cannot be verified restored) must NOT delete record
    //    and stop must preserve pending records rather than wiping NSUserDefaults unconditionally.
    [mgr recordPendingRecoveryForWindowID:777772
                                      pid:selfPID
                         bundleIdentifier:@""
                             originalRect:CGRectMake(50, 50, 400, 300)
                              parkedPoint:CGPointMake(1439, 899)
                                  retries:0];
    [mgr persistParkedWindowsRecovery];
    if (!AXIsProcessTrusted()) {
        // Without AX permission, recovery MUST retain the record and bump bounded retry count
        dispatch_sync(mgr.syncQueue, ^{
            [mgr recoverOrphanedParkedWindowsOnQueue];
        });
        NSArray<NSDictionary *> *kept = [ud arrayForKey:parkedKey];
        assert(kept.count == 1);
        assert([kept.firstObject[@"retries"] integerValue] == 1);
    }
    [mgr stop];
    if (!AXIsProcessTrusted()) {
        assert([ud arrayForKey:parkedKey].count == 1);
    }

    // 6. Multi-display offscreen parking geometry remains accurate
    NSArray<NSValue *> *dual = @[
        [NSValue valueWithRect:NSMakeRect(0, 0, 1440, 900)],
        [NSValue valueWithRect:NSMakeRect(1440, 0, 1920, 1080)],
    ];
    CGPoint pt = [DKWindowMinimizeManager computeOffscreenParkPointForWindowRect:CGRectMake(200, 200, 800, 600)
                                                                   screensQuartz:dual];
    assert(fabs(pt.x - 3359.0) < 0.5 && fabs(pt.y - 1079.0) < 0.5);

    // Restore original defaults keys
    if (savedParkedOrig) [ud setObject:savedParkedOrig forKey:parkedKey];
    else [ud removeObjectForKey:parkedKey];
    if (savedHiddenOrig) [ud setObject:savedHiddenOrig forKey:hiddenKey];
    else [ud removeObjectForKey:hiddenKey];

    printf("  Window recovery hardening tests passed (AXTrusted=%d)\n", AXIsProcessTrusted());
}

#pragma mark - Now Playing Reliability & Favorite-State Tests

static void testNowPlayingHardening(void) {
    DKNowPlayingMonitor *mon = [[DKNowPlayingMonitor alloc] initWithAdapterDirectory:@"/nonexistent"];

    // 1. Subprocess timeout kills hung process promptly instead of wedging commandQueue
    CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
    BOOL okTimeout = [mon runAdapterSubprocessWithArguments:@[@"-e", @"sleep 10"] timeoutSeconds:0.3];
    double elapsed = CFAbsoluteTimeGetCurrent() - t0;
    assert(okTimeout == NO);
    assert(elapsed < 2.0);

    // 2. Heavy stdout/stderr output (>256KB) drains concurrently without pipe deadlock
    BOOL okDrain = [mon runAdapterSubprocessWithArguments:@[
        @"-e", @"print 'A' x 300000; print STDERR 'B' x 300000; exit 0;"
    ] timeoutSeconds:3.0];
    assert(okDrain == YES);

    // 3. Non-zero exit returns NO cleanly
    BOOL okFail = [mon runAdapterSubprocessWithArguments:@[@"-e", @"exit 42"] timeoutSeconds:2.0];
    assert(okFail == NO);

    // 4. Streaming buffer: partial reads, multiple lines in one chunk, CRLF, malformed JSON
    mon.workerMonitoring = YES;
    NSString *lineA = @"{\"type\":\"data\",\"payload\":{\"title\":\"Alpha\",\"artist\":\"One\",\"bundleIdentifier\":\"com.spotify.client\",\"playing\":true,\"isLiked\":true}}";
    NSString *lineB = @"{\"type\":\"data\",\"payload\":{\"title\":\"Beta\",\"artist\":\"Two\",\"bundleIdentifier\":\"com.spotify.client\",\"playing\":false,\"isLiked\":false}}";
    NSString *badLine = @"{not-valid-json";
    NSString *split1 = [lineA substringToIndex:25];
    NSString *split2 = [[lineA substringFromIndex:25] stringByAppendingFormat:@"\r\n%@\n%@\n", badLine, lineB];

    dispatch_sync(mon.workerQueue, ^{
        [mon consumeOutputChunkOnWorker:[split1 dataUsingEncoding:NSUTF8StringEncoding]];
        assert(mon.lineBuffer.length == 25);
        [mon consumeOutputChunkOnWorker:[split2 dataUsingEncoding:NSUTF8StringEncoding]];
        assert(mon.lineBuffer.length == 0);
        assert([mon.internalSnapshot.title isEqualToString:@"Beta"]);
        assert(mon.internalSnapshot.favorite == NO);
        assert(mon.internalSnapshot.favoriteState == 0);
        assert(mon.internalSnapshot.playing == NO);
    });

    // 5. Oversized un-terminated line (>8MB) caps buffer memory and discards tail until next newline
    dispatch_sync(mon.workerQueue, ^{
        NSMutableData *giant = [NSMutableData dataWithLength:(9 * 1024 * 1024)];
        memset(giant.mutableBytes, 'x', giant.length);
        [mon consumeOutputChunkOnWorker:giant];
        assert(mon.discardingOversizedLine == YES);
        assert(mon.lineBuffer.length == 0);

        NSString *tailAndNext = @"ignored-tail-fragment\n{\"type\":\"data\",\"payload\":{\"title\":\"Recovered\",\"artist\":\"Three\",\"bundleIdentifier\":\"com.spotify.client\",\"playing\":true}}\n";
        [mon consumeOutputChunkOnWorker:[tailAndNext dataUsingEncoding:NSUTF8StringEncoding]];
        assert(mon.discardingOversizedLine == NO);
        assert([mon.internalSnapshot.title isEqualToString:@"Recovered"]);
        // Omitted isLiked on a new track must NOT inherit Beta's state
        assert(mon.internalSnapshot.favoriteState == -1);
    });

    // 6. Track switch clears stale optimistic favorite lock so Track A cannot pollute Track B
    dispatch_sync(mon.workerQueue, ^{
        mon.optimisticFavLockUntil = CACurrentMediaTime() + 5.0;
        mon.optimisticFavoriteValue = YES;
        mon.optimisticFavTrackKey = mon.internalSnapshot.trackIdentityKey;
        [mon processAdapterLineOnWorker:@"{\"type\":\"data\",\"payload\":{\"title\":\"Gamma\",\"artist\":\"Four\",\"bundleIdentifier\":\"com.apple.Music\",\"playing\":true,\"isLiked\":false}}"];
        assert(mon.optimisticFavLockUntil == 0.0);
        assert(mon.optimisticFavTrackKey == nil);
        // Second incremental update for Gamma with explicit isLiked:false must stay NO
        [mon processAdapterLineOnWorker:@"{\"type\":\"data\",\"payload\":{\"title\":\"Gamma\",\"artist\":\"Four\",\"bundleIdentifier\":\"com.apple.Music\",\"playing\":false,\"isLiked\":false}}"];
        assert(mon.internalSnapshot.favorite == NO);
        assert(mon.internalSnapshot.favoriteState == 0);
    });

    // 7. copyWithZone preserves favoriteWasExplicit & favoriteState
    DKNowPlayingSnapshot *likedSnap = [DKNowPlayingMonitor snapshotFromAdapterJSONLine:
        @"{\"type\":\"data\",\"payload\":{\"title\":\"Liked\",\"artist\":\"Art\",\"isLiked\":true}}"];
    assert(likedSnap.favoriteWasExplicit == YES);
    assert(likedSnap.favoriteState == 1);
    DKNowPlayingSnapshot *likedCopy = [likedSnap copy];
    assert(likedCopy.favoriteWasExplicit == YES);
    assert(likedCopy.favoriteState == 1);

    // 8. Oversized artworkData base64 (>8MB) is ignored safely
    NSMutableString *hugeB64 = [NSMutableString stringWithCapacity:(8 * 1024 * 1024 + 64)];
    NSString *chunk1k = [@"" stringByPaddingToLength:1024 withString:@"A" startingAtIndex:0];
    for (int i = 0; i < (8 * 1024 + 1); ++i) {
        [hugeB64 appendString:chunk1k];
    }
    NSString *artJSON = [NSString stringWithFormat:@"{\"type\":\"data\",\"payload\":{\"title\":\"BigArt\",\"artworkData\":\"%@\"}}", hugeB64];
    DKNowPlayingSnapshot *bigArtSnap = [DKNowPlayingMonitor snapshotFromAdapterJSONLine:artJSON];
    assert(bigArtSnap != nil);
    assert(bigArtSnap.artworkData == nil);

    // 9. Bounded exponential backoff + shutdown cancellation
    dispatch_sync(mon.workerQueue, ^{
        mon.streamRestartAttempts = 0;
        [mon scheduleStreamRestartOnWorker];
        assert(mon.restartTimer != nil);
        assert(mon.streamRestartAttempts == 1);
        [mon scheduleStreamRestartOnWorker];
        assert(mon.streamRestartAttempts == 2);
        uint64_t prevGen = mon.streamGeneration;
        [mon tearDownStreamHelperOnWorker];
        assert(mon.restartTimer == nil);
        assert(mon.streamGeneration > prevGen);
    });

    drainMainAndQueue(mon.workerQueue);
    printf("  Now Playing subprocess, buffer, backoff & favorite-state tests passed\n");
}

#pragma mark - Messages SQLite, WAL, Group Identity & Typedstream Tests

static NSData *makeTypedstreamBlob(NSString *text) {
    NSData *utf8 = [text dataUsingEncoding:NSUTF8StringEncoding];
    NSMutableData *d = [NSMutableData data];
    const uint8_t header[] = { 0x04, 0x0B, 's', 't', 'r', 'e', 'a', 'm', 't', 'y', 'p', 'e', 'd', 0x81, 0xE8, 0x03 };
    [d appendBytes:header length:sizeof(header)];
    const char *cls = "NSString";
    [d appendBytes:cls length:strlen(cls)];
    const uint8_t meta[] = { 0x01, 0x94, 0x84, 0x01, '+' };
    [d appendBytes:meta length:sizeof(meta)];
    NSUInteger len = utf8.length;
    if (len < 0x80) {
        uint8_t b = (uint8_t)len;
        [d appendBytes:&b length:1];
    } else {
        uint8_t tag = 0x81;
        uint8_t lo = (uint8_t)(len & 0xFF);
        uint8_t hi = (uint8_t)((len >> 8) & 0xFF);
        [d appendBytes:&tag length:1];
        [d appendBytes:&lo length:1];
        [d appendBytes:&hi length:1];
    }
    [d appendData:utf8];
    return d;
}

static void execSQL(sqlite3 *db, const char *sql) {
    char *err = NULL;
    int rc = sqlite3_exec(db, sql, NULL, NULL, &err);
    if (rc != SQLITE_OK) {
        fprintf(stderr, "SQL error (%d): %s\nSQL: %s\n", rc, err ? err : "unknown", sql);
        sqlite3_free(err);
        assert(0);
    }
}

static void insertBlobMessage(sqlite3 *db, int rowid, int handleID, const char *text, NSData *blob, int64_t date, int isRead, int dateRetracted, int chatID) {
    sqlite3_stmt *stmt = NULL;
    int rc = sqlite3_prepare_v2(db,
        "INSERT INTO message (ROWID, handle_id, text, attributedBody, date, is_read, is_from_me, item_type, is_finished, is_empty, date_read, date_retracted) "
        "VALUES (?, ?, ?, ?, ?, ?, 0, 0, 1, 0, 0, ?);", -1, &stmt, NULL);
    assert(rc == SQLITE_OK && stmt != NULL);
    sqlite3_bind_int(stmt, 1, rowid);
    sqlite3_bind_int(stmt, 2, handleID);
    if (text) sqlite3_bind_text(stmt, 3, text, -1, SQLITE_STATIC);
    else sqlite3_bind_null(stmt, 3);
    if (blob) sqlite3_bind_blob(stmt, 4, blob.bytes, (int)blob.length, SQLITE_STATIC);
    else sqlite3_bind_null(stmt, 4);
    sqlite3_bind_int64(stmt, 5, date);
    sqlite3_bind_int(stmt, 6, isRead);
    sqlite3_bind_int(stmt, 7, dateRetracted);
    assert(sqlite3_step(stmt) == SQLITE_DONE);
    sqlite3_finalize(stmt);

    char linkSQL[128];
    snprintf(linkSQL, sizeof(linkSQL), "INSERT INTO chat_message_join (chat_id, message_id) VALUES (%d, %d);", chatID, rowid);
    execSQL(db, linkSQL);
}

static void testMessagesDatabaseAndParser(void) {
    NSString *tmpDir = [NSTemporaryDirectory() stringByAppendingPathComponent:
                        [NSString stringWithFormat:@"cove-msg-test-%@", NSUUID.UUID.UUIDString]];
    [NSFileManager.defaultManager createDirectoryAtPath:tmpDir withIntermediateDirectories:YES attributes:nil error:NULL];
    NSString *dbPath = [tmpDir stringByAppendingPathComponent:@"chat.db"];

    sqlite3 *db = NULL;
    assert(sqlite3_open(dbPath.fileSystemRepresentation, &db) == SQLITE_OK);
    execSQL(db, "PRAGMA journal_mode=WAL;");
    execSQL(db, "CREATE TABLE handle (ROWID INTEGER PRIMARY KEY, id TEXT);");
    execSQL(db, "CREATE TABLE chat (ROWID INTEGER PRIMARY KEY, guid TEXT, display_name TEXT, chat_identifier TEXT, style INTEGER);");
    execSQL(db, "CREATE TABLE message (ROWID INTEGER PRIMARY KEY, handle_id INTEGER, text TEXT, attributedBody BLOB, date INTEGER, is_read INTEGER, is_from_me INTEGER, item_type INTEGER, is_finished INTEGER, is_empty INTEGER, date_read INTEGER, date_retracted INTEGER);");
    execSQL(db, "CREATE TABLE chat_message_join (chat_id INTEGER, message_id INTEGER);");

    execSQL(db, "INSERT INTO handle (ROWID, id) VALUES (1, '+84901234567');");
    execSQL(db, "INSERT INTO handle (ROWID, id) VALUES (2, 'alice@icloud.com');");
    execSQL(db, "INSERT INTO handle (ROWID, id) VALUES (3, 'bob@icloud.com');");

    // Chat 1: 1:1 with tied timestamps (ROWID 12 must deterministically win over ROWID 11!) + 1 retracted message
    execSQL(db, "INSERT INTO chat (ROWID, guid, display_name, chat_identifier, style) VALUES (1, 'iMessage;-;+84901234567', '', '+84901234567', 45);");
    insertBlobMessage(db, 10, 1, "Older msg", nil, 1000, 0, 0, 1);
    insertBlobMessage(db, 11, 1, "Tie A", nil, 2000, 0, 0, 1);
    insertBlobMessage(db, 12, 1, "Tie B (winner)", nil, 2000, 0, 0, 1);
    insertBlobMessage(db, 13, 1, "Retracted msg", nil, 9000, 0, 9100, 1); // excluded!

    // Chat 2: Named group chat (style=43, ;+;) - must NOT confuse last sender with group identity!
    execSQL(db, "INSERT INTO chat (ROWID, guid, display_name, chat_identifier, style) VALUES (2, 'iMessage;+;chat999111', 'Cove Team', 'chat999111', 43);");
    NSData *body2 = makeTypedstreamBlob(@"Typedstream hello from Bob");
    insertBlobMessage(db, 20, 2, "Earlier in group", nil, 2500, 0, 0, 2);
    insertBlobMessage(db, 21, 3, nil, body2, 3000, 0, 0, 2);

    // Chat 3: Unnamed group chat (style=43, ;+;) - displayName must be Group Chat, handleID = chat_identifier
    execSQL(db, "INSERT INTO chat (ROWID, guid, display_name, chat_identifier, style) VALUES (3, 'iMessage;+;chat888222', '', 'chat888222', 43);");
    insertBlobMessage(db, 30, 2, "Hi unnamed group", nil, 4000, 0, 0, 3);

    // Chat 4: Empty chat (no messages)
    execSQL(db, "INSERT INTO chat (ROWID, guid, display_name, chat_identifier, style) VALUES (4, 'iMessage;-;empty@icloud.com', '', 'empty@icloud.com', 45);");

    DKTestMessagesMonitor *mon = [[DKTestMessagesMonitor alloc] init];
    mon.customDBPath = dbPath;
    mon.maxThreads = 3;

    dispatch_sync(mon.workerQueue, ^{
        [mon refreshOnWorker];
    });
    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];

    assert(mon.unreadThreads.count == 3);
    // Ordered newest first: Chat 3 (4000), Chat 2 (3000), Chat 1 (2000)
    DKUnreadMessageThread *t0 = mon.unreadThreads[0];
    assert([t0.chatGUID isEqualToString:@"iMessage;+;chat888222"]);
    assert([t0.handleID isEqualToString:@"chat888222"]);
    assert([t0.displayName isEqualToString:@"Group Chat"]);
    assert([t0.previewText isEqualToString:@"Hi unnamed group"]);
    assert(t0.unreadCount == 1);

    DKUnreadMessageThread *t1 = mon.unreadThreads[1];
    assert([t1.chatGUID isEqualToString:@"iMessage;+;chat999111"]);
    assert([t1.handleID isEqualToString:@"chat999111"]);
    assert([t1.displayName isEqualToString:@"Cove Team"]);
    assert([t1.previewText isEqualToString:@"Typedstream hello from Bob"]);
    assert(t1.unreadCount == 2);

    DKUnreadMessageThread *t2 = mon.unreadThreads[2];
    assert([t2.chatGUID isEqualToString:@"iMessage;-;+84901234567"]);
    assert([t2.handleID isEqualToString:@"+84901234567"]);
    assert([t2.previewText isEqualToString:@"Tie B (winner)"]);
    assert(t2.unreadCount == 3); // 10, 11, 12; retracted 13 excluded!

    // WAL live write test: write new message on open writer connection without closing/checkpointing
    insertBlobMessage(db, 31, 3, "WAL live update", nil, 5000, 0, 0, 3);
    dispatch_sync(mon.workerQueue, ^{
        [mon refreshOnWorker];
    });
    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    assert([mon.unreadThreads[0].previewText isEqualToString:@"WAL live update"]);
    assert(mon.unreadThreads[0].unreadCount == 2);

    // Malformed & truncated typedstream payloads must fail safely (never crash / ASan clean)
    const uint8_t trunc1[] = { 'N', 'S', 'S', 't', 'r', 'i', 'n', 'g', 0x01, '+', 0x81, 0x05 };
    const uint8_t trunc2[] = { 'N', 'S', 'S', 't', 'r', 'i', 'n', 'g', 0x01, '+', 0x82, 0xFF, 0xFF };
    const uint8_t overLen[] = { 'N', 'S', 'S', 't', 'r', 'i', 'n', 'g', 0x01, '+', 0x82, 0xFF, 0xFF, 0xFF, 0xFF, 'a', 'b' };
    const uint8_t badUTF8[] = { 'N', 'S', 'S', 't', 'r', 'i', 'n', 'g', 0x01, '+', 0x03, 0xFF, 0xFE, 0xFD, 0x00, 0x00 };
    const uint8_t attachOnly[] = { 'N', 'S', 'S', 't', 'r', 'i', 'n', 'g', 0x01, '+', 0x03, 0xEF, 0xBF, 0xBC, 0x00 };
    NSArray<NSData *> *fuzzBlobs = @[
        [NSData dataWithBytes:trunc1 length:sizeof(trunc1)],
        [NSData dataWithBytes:trunc2 length:sizeof(trunc2)],
        [NSData dataWithBytes:overLen length:sizeof(overLen)],
        [NSData dataWithBytes:badUTF8 length:sizeof(badUTF8)],
        [NSData dataWithBytes:attachOnly length:sizeof(attachOnly)],
    ];
    for (NSUInteger i = 0; i < fuzzBlobs.count; ++i) {
        insertBlobMessage(db, (int)(100 + i), 1, nil, fuzzBlobs[i], (int64_t)(6000 + i), 0, 0, 1);
    }
    dispatch_sync(mon.workerQueue, ^{
        [mon refreshOnWorker];
    });
    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    // Latest message (attachOnly) yields "Attachment" cleanly
    assert([mon.unreadThreads[0].previewText isEqualToString:@"Attachment"]);

    // SQLite error handling: corrupt DB path must preserve existing unreadThreads (NOT wipe to @[])
    NSUInteger prevCount = mon.unreadThreads.count;
    NSString *badDBPath = [tmpDir stringByAppendingPathComponent:@"corrupt.db"];
    [@"not a sqlite database" writeToFile:badDBPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    mon.customDBPath = badDBPath;
    dispatch_sync(mon.workerQueue, ^{
        [mon refreshOnWorker];
    });
    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    assert(mon.unreadThreads.count == prevCount);

    // Minimal schema compatibility (no `style` or `date_retracted` columns)
    NSString *minDBPath = [tmpDir stringByAppendingPathComponent:@"minimal.db"];
    sqlite3 *minDB = NULL;
    assert(sqlite3_open(minDBPath.fileSystemRepresentation, &minDB) == SQLITE_OK);
    execSQL(minDB, "CREATE TABLE handle (ROWID INTEGER PRIMARY KEY, id TEXT);");
    execSQL(minDB, "CREATE TABLE chat (ROWID INTEGER PRIMARY KEY, guid TEXT, display_name TEXT, chat_identifier TEXT);");
    execSQL(minDB, "CREATE TABLE message (ROWID INTEGER PRIMARY KEY, handle_id INTEGER, text TEXT, attributedBody BLOB, date INTEGER, is_read INTEGER, is_from_me INTEGER, item_type INTEGER, is_finished INTEGER, is_empty INTEGER, date_read INTEGER);");
    execSQL(minDB, "CREATE TABLE chat_message_join (chat_id INTEGER, message_id INTEGER);");
    execSQL(minDB, "INSERT INTO handle VALUES (1, 'min@icloud.com');");
    execSQL(minDB, "INSERT INTO chat VALUES (1, 'iMessage;-;min@icloud.com', '', 'min@icloud.com');");
    execSQL(minDB, "INSERT INTO message VALUES (1, 1, 'Minimal schema ok', NULL, 1000, 0, 0, 0, 1, 0, 0);");
    execSQL(minDB, "INSERT INTO chat_message_join VALUES (1, 1);");
    sqlite3_close(minDB);
    mon.customDBPath = minDBPath;
    dispatch_sync(mon.workerQueue, ^{
        [mon refreshOnWorker];
    });
    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    assert(mon.unreadThreads.count == 1);
    assert([mon.unreadThreads[0].previewText isEqualToString:@"Minimal schema ok"]);

    // Shutdown cancellation increments monitoringGeneration safely
    uint64_t genBefore = mon.monitoringGeneration;
    [mon startMonitoring];
    [mon stopMonitoring];
    assert(mon.monitoringGeneration > genBefore);

    sqlite3_close(db);
    [NSFileManager.defaultManager removeItemAtPath:tmpDir error:NULL];
    printf("  Messages SQLite WAL, tie-break, group identity, typedstream & error tests passed\n");
}

#pragma mark - OSDUIHelper Pipe Watchdog, DDC/CI Packet & Drop Shelf 2.0 Offline Action Tests

static void testOSDUIHelperWatchdogAndDDC(void) {
    NSString *tmpDir = [NSTemporaryDirectory() stringByAppendingPathComponent:
                        [NSString stringWithFormat:@"cove-wd-test-%@", NSUUID.UUID.UUIDString]];
    [NSFileManager.defaultManager createDirectoryAtPath:tmpDir withIntermediateDirectories:YES attributes:nil error:NULL];
    NSString *markerClean = [tmpDir stringByAppendingPathComponent:@"clean.marker"];
    NSString *markerCrash = [tmpDir stringByAppendingPathComponent:@"crash.marker"];

    // 1. Clean disarmed teardown: watchdog exits cleanly without running recovery action and leaves zero orphan
    NSString *cmdClean = [NSString stringWithFormat:@"IFS= read -r c || true; [ \"$c\" = \"disarm\" ] && exit 0; /usr/bin/touch '%@'", markerClean];
    int fd1 = -1;
    pid_t pid1 = 0;
    assert([DKSystemHUDMonitor startPipeWatchdogWithCommand:cmdClean outWriteFD:&fd1 outPID:&pid1]);
    assert(fd1 >= 0 && pid1 > 0);
    pid_t savedPid1 = pid1;
    assert([DKSystemHUDMonitor teardownPipeWatchdogWriteFD:&fd1 pid:&pid1 disarm:YES timeoutMs:1500]);
    assert(fd1 < 0 && pid1 <= 0);
    assert(kill(savedPid1, 0) != 0);
    assert(![NSFileManager.defaultManager fileExistsAtPath:markerClean]);

    // 2. Simulated SIGKILL / abrupt crash EOF: closing writeFD without disarm immediately triggers recovery & clean exit
    NSString *cmdCrash = [NSString stringWithFormat:@"IFS= read -r c || true; [ \"$c\" = \"disarm\" ] && exit 0; /usr/bin/touch '%@'", markerCrash];
    int fd2 = -1;
    pid_t pid2 = 0;
    assert([DKSystemHUDMonitor startPipeWatchdogWithCommand:cmdCrash outWriteFD:&fd2 outPID:&pid2]);
    assert(fd2 >= 0 && pid2 > 0);
    close(fd2);
    fd2 = -1;
    int status = 0;
    BOOL reaped = NO;
    for (int i = 0; i < 150; ++i) {
        pid_t r = waitpid(pid2, &status, WNOHANG);
        if (r == pid2) {
            reaped = YES;
            break;
        }
        usleep(10000);
    }
    assert(reaped);
    assert(kill(pid2, 0) != 0);
    assert([NSFileManager.defaultManager fileExistsAtPath:markerCrash]);

    // 3. Verify Apple Silicon IOAVService DDC/CI VCP write packet format & XOR checksum
    uint8_t pkt[6] = {0};
    assert([DKSystemHUDMonitor buildDDCWritePacketForVCP:0x10 value:50 outBuffer:pkt] == 6);
    assert(pkt[0] == 0x84 && pkt[1] == 0x03 && pkt[2] == 0x10 && pkt[3] == 0x00 && pkt[4] == 50);
    uint8_t expectedXor = (uint8_t)((0x37u << 1) ^ 0x51u ^ 0x84u ^ 0x03u ^ 0x10u ^ 0x00u ^ 50u);
    assert(pkt[5] == expectedXor);

    [NSFileManager.defaultManager removeItemAtPath:tmpDir error:NULL];
    printf("  OSDUIHelper pipe watchdog (disarm + EOF crash recovery) & DDC/CI packet tests passed\n");
}

static void testDropShelfOfflineActions(void) {
    NSString *tmpDir = [NSTemporaryDirectory() stringByAppendingPathComponent:
                        [NSString stringWithFormat:@"cove-ds2-test-%@", NSUUID.UUID.UUIDString]];
    [NSFileManager.defaultManager createDirectoryAtPath:tmpDir withIntermediateDirectories:YES attributes:nil error:NULL];

    // Create two valid PNG images
    NSURL *img1 = [NSURL fileURLWithPath:[tmpDir stringByAppendingPathComponent:@"one.png"]];
    NSURL *img2 = [NSURL fileURLWithPath:[tmpDir stringByAppendingPathComponent:@"two.png"]];
    for (NSURL *u in @[img1, img2]) {
        NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                                                                        pixelsWide:32
                                                                        pixelsHigh:32
                                                                     bitsPerSample:8
                                                                   samplesPerPixel:4
                                                                          hasAlpha:YES
                                                                          isPlanar:NO
                                                                    colorSpaceName:NSCalibratedRGBColorSpace
                                                                       bytesPerRow:0
                                                                      bitsPerPixel:0];
        NSGraphicsContext *ctx = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
        [NSGraphicsContext saveGraphicsState];
        [NSGraphicsContext setCurrentContext:ctx];
        [NSColor.systemBlueColor setFill];
        NSRectFill(NSMakeRect(0, 0, 32, 32));
        [NSGraphicsContext restoreGraphicsState];
        NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        assert(png.length > 0 && [png writeToURL:u atomically:YES]);
    }

    DKDropShelfController *shelf = [[DKDropShelfController alloc] init];
    assert([DKDropShelfController isImageURL:img1] == YES);
    assert([DKDropShelfController isPDFOrImageURL:img2] == YES);

    // 1. Archive to ZIP
    __block NSURL *zipOut = nil;
    __block BOOL zipDone = NO;
    [shelf archiveURLsToZIP:@[img1, img2] completion:^(NSURL * _Nullable zipURL) {
        zipOut = zipURL;
        zipDone = YES;
    }];
    NSDate *dl1 = [NSDate dateWithTimeIntervalSinceNow:5.0];
    while (!zipDone && [dl1 timeIntervalSinceNow] > 0) {
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    }
    assert(zipDone && zipOut != nil && [NSFileManager.defaultManager fileExistsAtPath:zipOut.path]);
    assert([[[NSFileManager.defaultManager attributesOfItemAtPath:zipOut.path error:nil] objectForKey:NSFileSize] unsignedLongLongValue] > 0);

    // 2. Merge into PDF
    __block NSURL *pdfOut = nil;
    __block BOOL pdfDone = NO;
    [shelf mergeURLsIntoPDF:@[img1, img2] completion:^(NSURL * _Nullable pdfURL) {
        pdfOut = pdfURL;
        pdfDone = YES;
    }];
    NSDate *dl2 = [NSDate dateWithTimeIntervalSinceNow:5.0];
    while (!pdfDone && [dl2 timeIntervalSinceNow] > 0) {
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    }
    assert(pdfDone && pdfOut != nil && [NSFileManager.defaultManager fileExistsAtPath:pdfOut.path]);
    PDFDocument *pdfDoc = [[PDFDocument alloc] initWithURL:pdfOut];
    assert(pdfDoc != nil && pdfDoc.pageCount == 2);

    [shelf dismissAnimated:NO];
    if (zipOut) [NSFileManager.defaultManager removeItemAtURL:zipOut error:nil];
    if (pdfOut) [NSFileManager.defaultManager removeItemAtURL:pdfOut error:nil];
    [NSFileManager.defaultManager removeItemAtPath:tmpDir error:NULL];
    printf("  Drop Shelf 2.0 offline ZIP archive & PDFKit merge tests passed\n");
}

static void testStockDockExtremeSuppressionAndWatchdog(void) {
    NSString *uuid = NSUUID.UUID.UUIDString;
    NSString *domain = [NSString stringWithFormat:@"com.william.cove.test.stockdock.%@", uuid];
    CFStringRef domainRef = (__bridge CFStringRef)domain;
    NSString *tmpDir = [NSTemporaryDirectory() stringByAppendingPathComponent:
                        [NSString stringWithFormat:@"cove-sd-test-%@", uuid]];
    [NSFileManager.defaultManager createDirectoryAtPath:tmpDir withIntermediateDirectories:YES attributes:nil error:NULL];
    NSString *backupPath = [tmpDir stringByAppendingPathComponent:@"stock_dock_backup.plist"];

    // Seed original user Dock preferences (only autohide=NO and autohide-delay=0.25 set; other 5 absent)
    // plus a stale extreme autohide-time-modifier from older builds to verify automatic cleanup!
    for (NSString *k in [DKStockDockSuppressor managedDockPreferenceKeys]) {
        CFPreferencesSetAppValue((__bridge CFStringRef)k, NULL, domainRef);
    }
    CFPreferencesSetAppValue(CFSTR("autohide"), kCFBooleanFalse, domainRef);
    CFPreferencesSetAppValue(CFSTR("autohide-delay"), (__bridge CFNumberRef)@(0.25f), domainRef);
    CFPreferencesSetAppValue(CFSTR("autohide-time-modifier"), (__bridge CFNumberRef)@(1000000.0f), domainRef);
    CFPreferencesAppSynchronize(domainRef);

    // 1. Start suppression on isolated test domain (applyLiveSystemActions=NO -> never touches real Dock.app)
    DKStockDockSuppressor *sup = [[DKStockDockSuppressor alloc] initWithDockDomain:domain
                                                                    backupFilePath:backupPath
                                                            applyLiveSystemActions:NO];
    assert([sup startSuppressing] == YES);
    assert(sup.isSuppressing == YES);
    assert([NSFileManager.defaultManager fileExistsAtPath:backupPath] == YES);

    CFPreferencesAppSynchronize(domainRef);
    NSMutableDictionary<NSString *, id> *suppressedDict = [NSMutableDictionary dictionary];
    for (NSString *k in [DKStockDockSuppressor managedDockPreferenceKeys]) {
        CFPropertyListRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)k, domainRef);
        assert(v != NULL);
        suppressedDict[k] = CFBridgingRelease(v);
    }
    assert([suppressedDict[@"autohide"] boolValue] == YES);
    assert([suppressedDict[@"autohide-immutable"] boolValue] == YES);
    assert([suppressedDict[@"no-bouncing"] boolValue] == YES);
    assert(fabsf([suppressedDict[@"autohide-delay"] floatValue] - 1000000.0f) < 1.0f);
    assert(fabsf([suppressedDict[@"digduration-duration"] floatValue] - 1000000.0f) < 1.0f);
    assert([suppressedDict[@"digduration-perframe"] floatValue] < 0.0f);
    assert(fabsf([suppressedDict[@"digduration-angle"] floatValue]) < 0.001f);
    // CRITICAL: autohide-time-modifier must NEVER be set to 1000000 (prevents Dock animation thread SIGTERM deadlock),
    // and any stale extreme value must have been cleaned!
    assert(CFPreferencesCopyAppValue(CFSTR("autohide-time-modifier"), domainRef) == NULL);
    assert([DKStockDockSuppressor isPreferenceDictionarySuppressedByCove:suppressedDict] == YES);

    // 2. Guard DKPreferences import against Cove's extreme suppression sentinel values
    DKPreferences *prefs = [[DKPreferences alloc] initWithDomain:[NSString stringWithFormat:@"com.william.cove.test.prefs.%@", uuid]];
    prefs.autohide = NO;
    prefs.autohideDelay = 0.2f;
    prefs.autohideTimeModifier = 1.0f;
    assert([prefs importDockDictionary:suppressedDict replacingLayout:NO] == YES);
    assert(prefs.autohide == NO);
    assert(fabsf(prefs.autohideDelay - 0.2f) < 0.001f);
    assert(fabsf(prefs.autohideTimeModifier - 1.0f) < 0.001f);

    // 3. Drift detection & re-assertion
    assert([sup verifyAndReassertIfNeeded] == NO);
    CFPreferencesSetAppValue(CFSTR("autohide"), kCFBooleanFalse, domainRef);
    CFPreferencesSetAppValue(CFSTR("autohide-delay"), (__bridge CFNumberRef)@(0.1f), domainRef);
    CFPreferencesAppSynchronize(domainRef);
    assert([sup verifyAndReassertIfNeeded] == YES);
    CFPreferencesAppSynchronize(domainRef);
    id reassertedDelay = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("autohide-delay"), domainRef));
    assert([reassertedDelay floatValue] >= 100000.0f);

    // 4. Idempotent backup protection: second suppressor must NEVER overwrite backup with suppressed sentinels
    [sup disarmCrashRestoreWatchdog];
    DKStockDockSuppressor *sup2 = [[DKStockDockSuppressor alloc] initWithDockDomain:domain
                                                                     backupFilePath:backupPath
                                                             applyLiveSystemActions:NO];
    assert([sup2 startSuppressing] == YES);
    NSDictionary *origBackedUp = [DKStockDockSuppressor loadOriginalBackupValuesAtPath:backupPath];
    assert(origBackedUp != nil);
    assert([origBackedUp[@"autohide"] boolValue] == NO);
    assert(fabsf([origBackedUp[@"autohide-delay"] floatValue] - 0.25f) < 0.001f);

    // 5. Clean restore deletes originally-absent keys & restores original values
    pid_t wdPidClean = sup2.activeWatchdogPID;
    assert(wdPidClean > 0);
    assert([sup2 stopSuppressingAndRestore] == YES);
    assert(sup2.isSuppressing == NO);
    assert(kill(wdPidClean, 0) != 0);
    assert(![NSFileManager.defaultManager fileExistsAtPath:backupPath]);

    CFPreferencesAppSynchronize(domainRef);
    id restoredAH = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("autohide"), domainRef));
    id restoredDelay = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("autohide-delay"), domainRef));
    assert(restoredAH != nil && [restoredAH boolValue] == NO);
    assert(restoredDelay != nil && fabsf([restoredDelay floatValue] - 0.25f) < 0.001f);
    assert(CFPreferencesCopyAppValue(CFSTR("autohide-immutable"), domainRef) == NULL);
    assert(CFPreferencesCopyAppValue(CFSTR("autohide-time-modifier"), domainRef) == NULL);
    assert(CFPreferencesCopyAppValue(CFSTR("digduration-perframe"), domainRef) == NULL);
    assert(CFPreferencesCopyAppValue(CFSTR("no-bouncing"), domainRef) == NULL);

    // 6. Simulated SIGKILL / abrupt crash EOF: watchdog restores isolated domain automatically!
    DKStockDockSuppressor *supCrash = [[DKStockDockSuppressor alloc] initWithDockDomain:domain
                                                                         backupFilePath:backupPath
                                                                 applyLiveSystemActions:NO];
    assert([supCrash startSuppressing] == YES);
    pid_t wpid = [supCrash simulateCrashCloseWatchdogFDForTesting];
    assert(wpid > 0);
    int st = 0;
    BOOL reaped = NO;
    for (int i = 0; i < 200; ++i) {
        if (waitpid(wpid, &st, WNOHANG) == wpid) {
            reaped = YES;
            break;
        }
        usleep(10000);
    }
    assert(reaped);
    assert(kill(wpid, 0) != 0);
    assert(![NSFileManager.defaultManager fileExistsAtPath:backupPath]);
    CFPreferencesAppSynchronize(domainRef);
    id crashAH = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("autohide"), domainRef));
    id crashDelay = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("autohide-delay"), domainRef));
    assert(crashAH != nil && [crashAH boolValue] == NO);
    assert(crashDelay != nil && fabsf([crashDelay floatValue] - 0.25f) < 0.001f);
    assert(CFPreferencesCopyAppValue(CFSTR("autohide-immutable"), domainRef) == NULL);
    assert(CFPreferencesCopyAppValue(CFSTR("digduration-perframe"), domainRef) == NULL);
    assert(CFPreferencesCopyAppValue(CFSTR("no-bouncing"), domainRef) == NULL);

    // 7. CoreDockRect visibility heuristic
    assert([DKStockDockSuppressor isCoreDockRectVisibleOnScreen:CGRectMake(1680, 55, 0, 969)] == NO);
    assert([DKStockDockSuppressor isCoreDockRectVisibleOnScreen:CGRectMake(0, 1050, 1680, 0)] == NO);
    assert([DKStockDockSuppressor isCoreDockRectVisibleOnScreen:CGRectMake(200, 980, 1280, 70)] == YES);

    // 8. HID EventTap shortcut interception for Opt+Cmd+D and Ctrl+F3
    DKWindowMinimizeManager *mgr = [[DKWindowMinimizeManager alloc] init];
    __block int toggleHits = 0;
    __block int focusHits = 0;
    mgr.onInterceptToggleDockAutoHide = ^{ toggleHits++; };
    mgr.onInterceptFocusDockWithKeyboard = ^{ focusHits++; };

    CGEventRef optCmdD = CGEventCreateKeyboardEvent(NULL, (CGKeyCode)kVK_ANSI_D, true);
    CGEventSetFlags(optCmdD, kCGEventFlagMaskCommand | kCGEventFlagMaskAlternate);
    CGEventRef plainCmdD = CGEventCreateKeyboardEvent(NULL, (CGKeyCode)kVK_ANSI_D, true);
    CGEventSetFlags(plainCmdD, kCGEventFlagMaskCommand);
    CGEventRef ctrlF3 = CGEventCreateKeyboardEvent(NULL, (CGKeyCode)kVK_F3, true);
    CGEventSetFlags(ctrlF3, kCGEventFlagMaskControl);

    mgr.suppressStockDockShortcuts = NO;
    assert([mgr handleTappedKeyEvent:optCmdD] == NO);
    assert([mgr handleTappedKeyEvent:ctrlF3] == NO);

    mgr.suppressStockDockShortcuts = YES;
    assert([mgr handleTappedKeyEvent:plainCmdD] == NO); // never breaks app Cmd+D!
    assert([mgr handleTappedKeyEvent:optCmdD] == YES);
    assert([mgr handleTappedKeyEvent:ctrlF3] == YES);
    [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    assert(toggleHits == 1);
    assert(focusHits == 1);

    // 9. Full-screen macOS Dock.app layer=20 transparent host window must NEVER occlude Layer-0 traffic-light hit-tests!
    assert([DKWindowMinimizeManager shouldWindowLayer:20 ownerName:@"Dock" occludeMinimizableWindowWithBounds:CGRectMake(0, 0, 1680, 1050)] == NO);
    assert([DKWindowMinimizeManager shouldWindowLayer:20 ownerName:@"Window Server" occludeMinimizableWindowWithBounds:CGRectMake(0, 0, 1680, 1050)] == NO);
    assert([DKWindowMinimizeManager shouldWindowLayer:15 ownerName:@"Dock" occludeMinimizableWindowWithBounds:CGRectMake(0, 0, 1680, 1050)] == NO);
    assert([DKWindowMinimizeManager shouldWindowLayer:15 ownerName:@"Spotlight" occludeMinimizableWindowWithBounds:CGRectMake(400, 200, 680, 420)] == YES);

    CFRelease(optCmdD);
    CFRelease(plainCmdD);
    CFRelease(ctrlF3);

    // Clean up temp domain plist
    for (NSString *k in [DKStockDockSuppressor managedDockPreferenceKeys]) {
        CFPreferencesSetAppValue((__bridge CFStringRef)k, NULL, domainRef);
    }
    CFPreferencesAppSynchronize(domainRef);
    NSString *plistPath = [[NSHomeDirectory() stringByAppendingPathComponent:@"Library/Preferences"]
                           stringByAppendingPathComponent:[domain stringByAppendingString:@".plist"]];
    [NSFileManager.defaultManager removeItemAtPath:plistPath error:NULL];
    [NSFileManager.defaultManager removeItemAtPath:tmpDir error:NULL];
    printf("  Extreme Stock Dock suppression (7-key zero-deadlock matrix, drift guard, crash EOF watchdog & Opt+Cmd+D/Ctrl+F3 tap) tests passed\n");
}

// Replace only the hardware boundary. The monitor, controller, Zig recognizer
// and main-queue delivery run as they do when the lid closes and reopens.
static int deviceScans, failedStarts, deviceStops;
static ZAMTContactCallbackFn contactCallback;
static void *contactToken;

static CFArrayRef testTrackpads(void) {
    deviceScans++;
    return CFBridgingRetain(deviceScans == 2 ? @[] : @[@"Trackpad"]);
}

static OSStatus startTrackpad(ZAMTDeviceRef device, int mode) {
    assert(device && mode == 0);
    if (deviceScans == 3) {
        failedStarts++;
        return -1;
    }
    return noErr;
}

static OSStatus stopTrackpad(ZAMTDeviceRef device) {
    assert(device);
    deviceStops++;
    return noErr;
}

static void registerContacts(ZAMTDeviceRef device, ZAMTContactCallbackFn callback, void *refcon) {
    assert(device && !contactCallback);
    contactCallback = callback;
    contactToken = refcon;
}

static void unregisterContacts(ZAMTDeviceRef device, ZAMTContactCallbackFn callback) {
    assert(device && callback == contactCallback);
    contactCallback = NULL;
}

@interface ZATestTrackpad : ZATrackpadGestureMonitor
@end
@implementation ZATestTrackpad
- (ZAMultitouchAPI)loadMultitouchAPI {
    return (ZAMultitouchAPI){testTrackpads, startTrackpad, stopTrackpad, registerContacts, unregisterContacts, NULL};
}
- (void)setStockLaunchpadGestureSuppressed:(BOOL)suppress { (void)suppress; }
- (void)suppressSystemMultiFingerPinchImmediately {}
- (void)recoverInterruptedMultiFingerPinchIfNeeded {}
@end

@interface DKZAppsController (WakeTest)
@property (nonatomic, strong) ZATrackpadGestureMonitor *gestureMonitor;
@property (nonatomic, assign, readwrite) BOOL isActive;
@property (nonatomic, assign, readwrite) BOOL trackpadPinchEnabled;
@property (nonatomic, assign) BOOL observeSystem;
@end

static void sendPinch(ZAMTContactCallbackFn callback, void *token) {
    ZAMTTouch touches[4] = {0};
    for (int frame = 0; frame < 3; ++frame) {
        float radius = frame < 2 ? 0.25f : 0.10f;
        for (int i = 0; i < 4; ++i) {
            touches[i].state = 4;
            touches[i].size = 1;
            touches[i].normalized.pos = (ZAMTPoint){0.5f + (i & 1 ? radius : -radius),
                                                     0.5f + (i & 2 ? radius : -radius)};
        }
        callback(NULL, touches, 4, 1 + frame * 0.01, frame, token);
    }
    callback(NULL, NULL, 0, 1.03, 3, token);
}

static void testTrackpadWakeRecovery(void) {
    ZACore *core = za_core_create(NULL, false);
    assert(core);
    DKZAppsController *controller = [DKZAppsController new];
    controller.isActive = controller.observeSystem = controller.trackpadPinchEnabled = YES;
    ZATestTrackpad *monitor = [[ZATestTrackpad alloc] initWithCore:core];
    controller.gestureMonitor = monitor;
    __block int commits = 0;
    monitor.onGestureOutput = ^(ZAGestureOutput output) {
        if (output.phase == ZAGesturePhaseCommitted && output.is_opening) commits++;
    };
    [monitor start];
    assert(contactCallback);
    ZAMTContactCallbackFn previous = contactCallback;
    void *oldToken = contactToken;
    sendPinch(previous, oldToken); // Output is still queued when sleep starts.
    [controller handleSystemWillSleep];
    assert(!contactCallback && deviceStops == 1);
    [controller handleSystemDidWake];
    [controller handleSystemDidWake];
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:5];
    while (!contactCallback && deadline.timeIntervalSinceNow > 0) {
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    }
    assert(failedStarts == 1 && contactCallback && commits == 0);
    sendPinch(previous, oldToken); // Late hardware callback from the previous session.
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    assert(commits == 0);
    sendPinch(contactCallback, contactToken);
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    assert(commits == 1);

    [controller handleSystemWillSleep];
    [controller handleSystemDidWake];
    [controller syncWithEnabled:YES trackpadPinchEnabled:NO observeSystem:YES];
    int scans = deviceScans;
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.8]];
    assert(!contactCallback && deviceScans == scans);
    [controller stop];
    za_core_destroy(core);
    printf("  ZApps trackpad wake, reconnect, stale frame and cancellation tests passed\n");
}

static void testGestureResetAfterWake(void) {
    ZACore *core = za_core_create(NULL, false);
    assert(core);
    const ZATouchPoint spread[] = {
        {0.2, 0.2, 4, 1}, {0.2, 0.8, 4, 1}, {0.8, 0.2, 4, 1}, {0.8, 0.8, 4, 1}
    };
    const ZATouchPoint pinch[] = {
        {0.4, 0.4, 4, 1}, {0.4, 0.6, 4, 1}, {0.6, 0.4, 4, 1}, {0.6, 0.6, 4, 1}
    };
    for (int session = 0; session < 2; ++session) {
        // A reconnected device can start on a different clock from the last commit.
        double t = session == 0 ? 120.0 : 1.0;
        za_gesture_reset(core);
        for (int close = 0; close <= 1; ++close) {
            const ZATouchPoint *initial = close ? pinch : spread;
            const ZATouchPoint *final = close ? spread : pinch;
            za_gesture_feed_frame(core, initial, 4, t, 1.48, close);
            za_gesture_feed_frame(core, initial, 4, t + 0.01, 1.48, close);
            ZAGestureOutput began = za_gesture_feed_frame(core, final, 4, t + 0.02, 1.48, close);
            assert(began.phase == ZAGesturePhaseBegan && began.is_opening == !close);
            ZAGestureOutput end = za_gesture_feed_frame(core, NULL, 0, t + 0.03, 1.48, close);
            assert(end.phase == ZAGesturePhaseCommitted && end.is_opening == !close);
            t += 0.5;
        }
    }
    za_core_destroy(core);
}

int main(int argc, const char *argv[]) {
    (void)argc; (void)argv;
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
        testGestureResetAfterWake();
        testTrackpadWakeRecovery();
        testMinimizeInput();
        testWindowRecoverySafety();
        testNowPlayingHardening();
        testMessagesDatabaseAndParser();
        testOSDUIHelperWatchdogAndDDC();
        testDropShelfOfflineActions();
        testStockDockExtremeSuppressionAndWatchdog();
        printf("HardeningRegressionTests: ALL PASSED\n");
    }
    return 0;
}
