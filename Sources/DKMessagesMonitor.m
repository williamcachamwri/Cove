#import "DKMessagesMonitor.h"
#import <Contacts/Contacts.h>
#import <fcntl.h>
#import <sqlite3.h>
#import <stdatomic.h>
#import <sys/stat.h>
#import <unistd.h>

static NSString * _Nullable DKMessagesDBStatSignature(NSString *dbPath, NSUInteger maxThreads) {
    if (dbPath.length == 0) return nil;
    struct stat stMain = {0}, stWal = {0}, stShm = {0};
    if (stat(dbPath.fileSystemRepresentation, &stMain) != 0) {
        return nil;
    }
    NSString *walPath = [dbPath stringByAppendingString:@"-wal"];
    NSString *shmPath = [dbPath stringByAppendingString:@"-shm"];
    BOOL hasWal = (stat(walPath.fileSystemRepresentation, &stWal) == 0);
    BOOL hasShm = (stat(shmPath.fileSystemRepresentation, &stShm) == 0);
    return [NSString stringWithFormat:@"%lu|%lld.%ld:%lld|%d:%lld.%ld:%lld|%d:%lld.%ld:%lld",
            (unsigned long)maxThreads,
            (long long)stMain.st_mtimespec.tv_sec, stMain.st_mtimespec.tv_nsec, (long long)stMain.st_size,
            hasWal ? 1 : 0, (long long)stWal.st_mtimespec.tv_sec, stWal.st_mtimespec.tv_nsec, (long long)stWal.st_size,
            hasShm ? 1 : 0, (long long)stShm.st_mtimespec.tv_sec, stShm.st_mtimespec.tv_nsec, (long long)stShm.st_size];
}

static NSUInteger DKHashString(NSString *s) {
    NSUInteger h = 5381;
    for (NSUInteger i = 0; i < s.length; ++i) {
        h = ((h << 5) + h) ^ (NSUInteger)[s characterAtIndex:i];
    }
    return h;
}

static NSString *DKNormalizePhoneDigits(NSString *raw) {
    if (raw.length == 0) return @"";
    NSMutableString *out = [NSMutableString stringWithCapacity:raw.length];
    for (NSUInteger i = 0; i < raw.length; ++i) {
        unichar c = [raw characterAtIndex:i];
        if (c >= '0' && c <= '9') {
            [out appendFormat:@"%c", (char)c];
        }
    }
    return out;
}

static const int kDKMaxAttributedBodyBytes = 1024 * 1024;
static const NSUInteger kDKMaxExtractedStringBytes = 4096;

static BOOL DKTableHasColumn(sqlite3 *db, const char *tableName, const char *colName) {
    if (!db || !tableName || !colName) return NO;
    char pragma[64];
    int len = snprintf(pragma, sizeof(pragma), "PRAGMA table_info(%s);", tableName);
    if (len <= 0 || len >= (int)sizeof(pragma)) return NO;
    sqlite3_stmt *stmt = NULL;
    if (sqlite3_prepare_v2(db, pragma, -1, &stmt, NULL) != SQLITE_OK || !stmt) {
        return NO;
    }
    BOOL found = NO;
    while (sqlite3_step(stmt) == SQLITE_ROW) {
        const unsigned char *name = sqlite3_column_text(stmt, 1);
        if (name && strcmp((const char *)name, colName) == 0) {
            found = YES;
            break;
        }
    }
    sqlite3_finalize(stmt);
    return found;
}

static NSString *DKColumnUTF8String(sqlite3_stmt *stmt, int col) {
    const unsigned char *txt = sqlite3_column_text(stmt, col);
    int len = sqlite3_column_bytes(stmt, col);
    if (!txt || len <= 0) return @"";
    NSString *s = [[NSString alloc] initWithBytes:txt length:(NSUInteger)len encoding:NSUTF8StringEncoding];
    return s ?: @"";
}

static BOOL DKIsGroupConversation(NSString *chatGUID, int chatStyle) {
    if (chatStyle == 43) return YES;
    return [chatGUID containsString:@";+;"];
}

// Extracts readable UTF-8 text from Apple Messages' NSArchiver attributedBody blob (macOS 13-27).
// Zero-copy bounds-checked scan using subtraction guards to prevent overflow on malformed input.
static NSString * _Nullable DKExtractTextFromAttributedBody(const void *bytes, int length) {
    if (!bytes || length <= 8 || length > kDKMaxAttributedBodyBytes) return nil;
    const uint8_t *buf = (const uint8_t *)bytes;
    const NSUInteger n = (NSUInteger)length;
    const char *needle = "NSString";
    const NSUInteger needleLen = 8;
    if (n <= needleLen + 3) return nil;
    for (NSUInteger i = 0; n - i > needleLen + 2; ++i) {
        if (memcmp(buf + i, needle, needleLen) != 0) continue;
        // Look ahead up to 16 bytes for '+' (0x2B) length prefix
        NSUInteger maxJ = MIN(n - 2, i + needleLen + 16);
        for (NSUInteger j = i + needleLen; j < maxJ; ++j) {
            if (buf[j] != '+') continue;
            NSUInteger pos = j + 1;
            if (pos >= n) break;
            NSUInteger strLen = 0;
            uint8_t b0 = buf[pos++];
            if (b0 < 0x80) {
                strLen = b0;
            } else if (b0 == 0x81) {
                if (n - pos < 2) continue;
                strLen = (NSUInteger)buf[pos] | ((NSUInteger)buf[pos + 1] << 8);
                pos += 2;
            } else if (b0 == 0x82) {
                if (n - pos < 4) continue;
                strLen = (NSUInteger)buf[pos] | ((NSUInteger)buf[pos + 1] << 8) |
                         ((NSUInteger)buf[pos + 2] << 16) | ((NSUInteger)buf[pos + 3] << 24);
                pos += 4;
            } else {
                continue;
            }
            if (strLen > 0 && strLen <= kDKMaxExtractedStringBytes && strLen <= n - pos) {
                NSString *s = [[NSString alloc] initWithBytes:buf + pos length:strLen encoding:NSUTF8StringEncoding];
                if (!s) continue;
                NSString *clean = [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                if (clean.length > 0) {
                    // Replace object replacement character (attachment) with friendly label
                    clean = [clean stringByReplacingOccurrencesOfString:@"\uFFFC" withString:@""];
                    clean = [clean stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                    return clean.length > 0 ? clean : @"Attachment";
                }
            }
        }
    }
    return nil;
}

@implementation DKUnreadMessageThread

- (instancetype)init {
    self = [super init];
    if (self) {
        _chatGUID = @"";
        _handleID = @"";
        _displayName = @"";
        _previewText = @"";
        _unreadCount = 1;
    }
    return self;
}

- (id)copyWithZone:(nullable NSZone *)zone {
    DKUnreadMessageThread *c = [[DKUnreadMessageThread allocWithZone:zone] init];
    c.chatGUID = self.chatGUID;
    c.handleID = self.handleID;
    c.displayName = self.displayName;
    c.previewText = self.previewText;
    c.unreadCount = self.unreadCount;
    c.avatarImage = self.avatarImage;
    c.lastMessageDate = self.lastMessageDate;
    c.avatarSeed = self.avatarSeed;
    return c;
}

@end

@interface DKMessagesMonitor () {
    _Atomic(BOOL) _monitoringActive;
    _Atomic(uint64_t) _monitoringGeneration;
}
@property (nonatomic, copy, readwrite) NSArray<DKUnreadMessageThread *> *unreadThreads;
@property (nonatomic, assign, readwrite) BOOL isMonitoring;
@property (nonatomic, strong) dispatch_queue_t workerQueue;
@property (nonatomic, strong, nullable) dispatch_source_t pollTimer;
@property (nonatomic, strong, nullable) dispatch_source_t walWatcher;
@property (nonatomic, assign) int watchedFD;
@property (nonatomic, assign) BOOL testOverrideActive;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSDictionary *> *contactCache;
@property (nonatomic, copy, nullable) NSString *lastDBStatSignature;
@end

@implementation DKMessagesMonitor

- (instancetype)init {
    self = [super init];
    if (self) {
        _unreadThreads = @[];
        _maxThreads = 2;
        _watchedFD = -1;
        _workerQueue = dispatch_queue_create("com.william.cove.messages", DISPATCH_QUEUE_SERIAL);
        _contactCache = [NSMutableDictionary dictionary];
        atomic_init(&_monitoringActive, NO);
        atomic_init(&_monitoringGeneration, 0);
    }
    return self;
}

- (void)dealloc {
    [self stopMonitoring];
}

- (void)setMaxThreads:(NSUInteger)maxThreads {
    _maxThreads = MIN((NSUInteger)3, MAX((NSUInteger)1, maxThreads));
    if (self.isMonitoring && !self.testOverrideActive) {
        [self refreshNow];
    }
}

- (NSString *)chatDatabasePath {
    return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Messages/chat.db"];
}

- (BOOL)probeFullDiskAccess {
    NSArray<NSString *> *probes = @[
        self.chatDatabasePath,
        [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Safari/Bookmarks.plist"],
        [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Safari/CloudTabs.db"],
        @"/Library/Application Support/com.apple.TCC/TCC.db",
    ];
    BOOL sawProtectedFile = NO;
    for (NSString *path in probes) {
        int fd = open(path.fileSystemRepresentation, O_RDONLY);
        if (fd >= 0) {
            close(fd);
            return YES;
        }
        if (errno == EPERM || errno == EACCES) {
            sawProtectedFile = YES;
        }
    }
    if (!sawProtectedFile) {
        // Fallback directory probe on ~/Library/Messages if none of the specific files exist yet
        NSString *msgDir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Messages"];
        NSError *err = nil;
        NSArray *entries = [NSFileManager.defaultManager contentsOfDirectoryAtPath:msgDir error:&err];
        if (entries != nil && err == nil) {
            return YES;
        }
    }
    return NO;
}

- (BOOL)hasFullDiskAccess {
    return [self probeFullDiskAccess];
}

- (BOOL)hasContactsAccess {
    return [CNContactStore authorizationStatusForEntityType:CNEntityTypeContacts] == CNAuthorizationStatusAuthorized;
}

- (uint64_t)monitoringGeneration {
    return atomic_load(&_monitoringGeneration);
}

- (void)startMonitoring {
    if (self.isMonitoring) return;
    self.isMonitoring = YES;
    atomic_store(&_monitoringActive, YES);

    uint64_t gen = atomic_load(&_monitoringGeneration);
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.workerQueue, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !atomic_load(&s->_monitoringActive) || atomic_load(&s->_monitoringGeneration) != gen) return;
        [s installWALWatcherOnWorker];
        [s refreshOnWorker];
    });

    // Real-time kqueue walWatcher handles instant updates; keep a gentle 8s safety poll (1.5s leeway).
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, self.workerQueue);
    dispatch_source_set_timer(timer,
                              dispatch_time(DISPATCH_TIME_NOW, (int64_t)(8000 * NSEC_PER_MSEC)),
                              (uint64_t)(8000 * NSEC_PER_MSEC),
                              (uint64_t)(1500 * NSEC_PER_MSEC));
    dispatch_source_set_event_handler(timer, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !atomic_load(&s->_monitoringActive) || s.testOverrideActive) return;
        if (!s.walWatcher && s.hasFullDiskAccess) {
            [s installWALWatcherOnWorker];
        }
        [s refreshOnWorker];
    });
    self.pollTimer = timer;
    dispatch_resume(timer);
}

- (void)stopMonitoring {
    if (!self.isMonitoring) return;
    self.isMonitoring = NO;
    atomic_store(&_monitoringActive, NO);
    if (self.pollTimer) {
        dispatch_source_cancel(self.pollTimer);
        self.pollTimer = nil;
    }
    dispatch_sync(self.workerQueue, ^{
        atomic_fetch_add(&_monitoringGeneration, 1);
        self.lastDBStatSignature = nil;
        [self tearDownWALWatcherOnWorker];
    });
}

- (void)refreshNow {
    if (self.testOverrideActive) return;
    uint64_t gen = atomic_load(&_monitoringGeneration);
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.workerQueue, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || atomic_load(&s->_monitoringGeneration) != gen) return;
        s.lastDBStatSignature = nil;
        [s refreshOnWorker];
    });
}

- (void)recoverAfterSystemWake {
    if (!self.isMonitoring || self.testOverrideActive) return;
    uint64_t gen = atomic_load(&_monitoringGeneration);
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.workerQueue, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !atomic_load(&s->_monitoringActive) || atomic_load(&s->_monitoringGeneration) != gen) return;
        s.lastDBStatSignature = nil;
        [s installWALWatcherOnWorker];
        [s refreshOnWorker];
    });
}

- (void)tearDownWALWatcherOnWorker {
    if (self.walWatcher) {
        dispatch_source_cancel(self.walWatcher);
        self.walWatcher = nil;
        // File descriptor is closed asynchronously by the source cancel handler
        self.watchedFD = -1;
    } else if (self.watchedFD >= 0) {
        close(self.watchedFD);
        self.watchedFD = -1;
    }
}

- (void)installWALWatcherOnWorker {
    [self tearDownWALWatcherOnWorker];
    NSString *walPath = [self.chatDatabasePath stringByAppendingString:@"-wal"];
    int fd = open(walPath.fileSystemRepresentation, O_EVTONLY);
    if (fd < 0) {
        fd = open(self.chatDatabasePath.fileSystemRepresentation, O_EVTONLY);
    }
    if (fd < 0) return;

    dispatch_source_t src = dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE,
                                                   (uintptr_t)fd,
                                                   DISPATCH_VNODE_WRITE | DISPATCH_VNODE_EXTEND | DISPATCH_VNODE_RENAME,
                                                   self.workerQueue);
    if (!src) {
        close(fd);
        return;
    }
    self.watchedFD = fd;
    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(src, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !atomic_load(&s->_monitoringActive) || s.testOverrideActive) return;
        [s refreshOnWorker];
    });
    dispatch_source_set_cancel_handler(src, ^{
        close(fd);
    });
    self.walWatcher = src;
    dispatch_resume(src);
}

- (void)resolveContactInfoForHandle:(NSString *)handleID
                        displayName:(NSString * _Nonnull * _Nonnull)ioName
                        avatarImage:(NSImage * _Nullable * _Nonnull)outImage {
    if (outImage) *outImage = nil;
    if (handleID.length == 0) return;

    NSDictionary *cached = self.contactCache[handleID];
    if (cached) {
        NSString *cn = cached[@"name"];
        if (cn.length > 0 && ioName) *ioName = cn;
        if ([cached[@"img"] isKindOfClass:[NSImage class]] && outImage) {
            *outImage = cached[@"img"];
        }
        return;
    }

    if (!self.hasContactsAccess) return;

    CNContactStore *store = [[CNContactStore alloc] init];
    NSArray<id<CNKeyDescriptor>> *keys = @[
        CNContactGivenNameKey,
        CNContactFamilyNameKey,
        CNContactNicknameKey,
        CNContactThumbnailImageDataKey,
        CNContactPhoneNumbersKey,
        CNContactEmailAddressesKey,
    ];

    CNContact *matched = nil;
    if ([handleID containsString:@"@"]) {
        NSPredicate *pred = [CNContact predicateForContactsMatchingEmailAddress:handleID];
        NSArray<CNContact *> *found = [store unifiedContactsMatchingPredicate:pred keysToFetch:keys error:nil];
        matched = found.firstObject;
    } else {
        CNPhoneNumber *pn = [CNPhoneNumber phoneNumberWithStringValue:handleID];
        NSPredicate *pred = [CNContact predicateForContactsMatchingPhoneNumber:pn];
        NSArray<CNContact *> *found = [store unifiedContactsMatchingPredicate:pred keysToFetch:keys error:nil];
        matched = found.firstObject;
        if (!matched) {
            NSString *digits = DKNormalizePhoneDigits(handleID);
            if (digits.length >= 7) {
                NSString *suffix = [digits substringFromIndex:digits.length - 7];
                CNContactFetchRequest *req = [[CNContactFetchRequest alloc] initWithKeysToFetch:keys];
                __block CNContact *byDigits = nil;
                [store enumerateContactsWithFetchRequest:req error:nil usingBlock:^(CNContact * _Nonnull contact, BOOL * _Nonnull stop) {
                    for (CNLabeledValue<CNPhoneNumber *> *lv in contact.phoneNumbers) {
                        NSString *cd = DKNormalizePhoneDigits(lv.value.stringValue);
                        if (cd.length >= 7 && [cd hasSuffix:suffix]) {
                            byDigits = contact;
                            *stop = YES;
                            break;
                        }
                    }
                }];
                matched = byDigits;
            }
        }
    }

    NSMutableDictionary *entry = [NSMutableDictionary dictionary];
    if (matched) {
        NSString *fullName = @"";
        if (matched.nickname.length > 0) {
            fullName = matched.nickname;
        } else {
            NSMutableArray<NSString *> *parts = [NSMutableArray array];
            if (matched.givenName.length > 0) [parts addObject:matched.givenName];
            if (matched.familyName.length > 0) [parts addObject:matched.familyName];
            fullName = [parts componentsJoinedByString:@" "];
        }
        if (fullName.length > 0) {
            entry[@"name"] = fullName;
            if (ioName) *ioName = fullName;
        }
        if (matched.thumbnailImageData.length > 0) {
            NSImage *img = [[NSImage alloc] initWithData:matched.thumbnailImageData];
            if (img) {
                entry[@"img"] = img;
                if (outImage) *outImage = img;
            }
        }
    }
    if (self.contactCache.count > 128) {
        [self.contactCache removeAllObjects];
    }
    self.contactCache[handleID] = entry;
}

- (void)refreshOnWorker {
    if (self.testOverrideActive) return;
    uint64_t gen = self.monitoringGeneration;

    NSString *dbPath = self.chatDatabasePath;
    NSString *statSig = DKMessagesDBStatSignature(dbPath, self.maxThreads);
    if (statSig && self.lastDBStatSignature && [statSig isEqualToString:self.lastDBStatSignature]) {
        return;
    }

    NSMutableArray<DKUnreadMessageThread *> *results = [NSMutableArray array];
    BOOL querySucceeded = NO;
    sqlite3 *db = NULL;
    int rc = sqlite3_open_v2(dbPath.fileSystemRepresentation,
                             &db,
                             SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX,
                             NULL);
    if (rc != SQLITE_OK || !db) {
        if (self.hasFullDiskAccess) {
            NSLog(@"[DKMessagesMonitor] Failed to open chat.db (rc=%d: %s)", rc, db ? sqlite3_errmsg(db) : "unavailable");
        }
        if (db) sqlite3_close(db);
        return;
    }

    sqlite3_busy_timeout(db, 200);
    BOOL hasStyle = DKTableHasColumn(db, "chat", "style");
    BOOL hasDateRetracted = DKTableHasColumn(db, "message", "date_retracted");
    const char *styleExpr = hasStyle ? "COALESCE(c.style, 0)" : "0";
    const char *retractedClause = hasDateRetracted ? "  AND COALESCE(m.date_retracted, 0) = 0 " : "";

    NSString *sqlStr = [NSString stringWithFormat:
        @"WITH unread AS ("
         "  SELECT c.ROWID AS chat_rowid, "
         "         c.guid AS chat_guid, "
         "         c.display_name AS display_name, "
         "         c.chat_identifier AS chat_identifier, "
         "         %s AS chat_style, "
         "         h.id AS handle_id, "
         "         m.text AS msg_text, "
         "         m.attributedBody AS msg_body, "
         "         m.date AS msg_date, "
         "         m.ROWID AS msg_rowid, "
         "         COUNT(*) OVER (PARTITION BY c.ROWID) AS unread_cnt, "
         "         ROW_NUMBER() OVER (PARTITION BY c.ROWID ORDER BY m.date DESC, m.ROWID DESC) AS rn "
         "  FROM chat c "
         "  JOIN chat_message_join cmj ON cmj.chat_id = c.ROWID "
         "  JOIN message m ON m.ROWID = cmj.message_id "
         "  LEFT JOIN handle h ON h.ROWID = m.handle_id "
         "  WHERE m.is_read = 0 AND m.is_from_me = 0 AND m.item_type = 0 "
         "    AND m.is_finished = 1 AND m.is_empty = 0 AND m.date_read = 0 "
         "    %s"
         ") "
         "SELECT chat_guid, display_name, chat_identifier, chat_style, "
         "       handle_id, msg_text, msg_body, unread_cnt, msg_date "
         "FROM unread "
         "WHERE rn = 1 "
         "ORDER BY msg_date DESC, msg_rowid DESC "
         "LIMIT ?;",
        styleExpr, retractedClause];

    sqlite3_stmt *stmt = NULL;
    int prepRC = sqlite3_prepare_v2(db, sqlStr.UTF8String, -1, &stmt, NULL);
    if (prepRC != SQLITE_OK || !stmt) {
        NSLog(@"[DKMessagesMonitor] Failed to prepare unread query (rc=%d: %s)", prepRC, sqlite3_errmsg(db));
        sqlite3_close(db);
        return;
    }

    sqlite3_bind_int(stmt, 1, (int)self.maxThreads);
    int stepRC = SQLITE_OK;
    while ((stepRC = sqlite3_step(stmt)) == SQLITE_ROW) {
        NSString *guid = DKColumnUTF8String(stmt, 0);
        NSString *chatDisplayName = DKColumnUTF8String(stmt, 1);
        NSString *chatIdentifier = DKColumnUTF8String(stmt, 2);
        int chatStyle = sqlite3_column_int(stmt, 3);
        NSString *senderHandle = DKColumnUTF8String(stmt, 4);
        NSString *preview = DKColumnUTF8String(stmt, 5);
        const void *bodyBlob = sqlite3_column_blob(stmt, 6);
        int bodyLen = sqlite3_column_bytes(stmt, 6);
        int unreadCnt = sqlite3_column_int(stmt, 7);
        int64_t rawDate = sqlite3_column_int64(stmt, 8);

        preview = [preview stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (preview.length == 0 && bodyBlob && bodyLen > 0) {
            preview = DKExtractTextFromAttributedBody(bodyBlob, bodyLen) ?: @"";
        }
        if (preview.length == 0) {
            preview = NSLocalizedString(@"New message", nil);
        }

        BOOL isGroup = DKIsGroupConversation(guid, chatStyle);
        NSString *handleID = @"";
        NSString *displayName = @"";
        NSImage *photo = nil;

        if (isGroup) {
            // Preserve group conversation identity (never substitute last sender as the conversation handle/name)
            handleID = (chatIdentifier.length > 0) ? chatIdentifier : guid;
            if (chatDisplayName.length > 0) {
                displayName = chatDisplayName;
            } else {
                displayName = @"Group Chat";
            }
        } else {
            handleID = (senderHandle.length > 0) ? senderHandle : chatIdentifier;
            displayName = (chatDisplayName.length > 0) ? chatDisplayName : handleID;
            [self resolveContactInfoForHandle:handleID displayName:&displayName avatarImage:&photo];
            if (displayName.length == 0) {
                displayName = (handleID.length > 0) ? handleID : NSLocalizedString(@"Messages", nil);
            }
        }

        DKUnreadMessageThread *t = [[DKUnreadMessageThread alloc] init];
        t.chatGUID = guid;
        t.handleID = handleID;
        t.displayName = displayName;
        t.previewText = preview;
        t.unreadCount = MAX(1, unreadCnt);
        NSString *seedKey = isGroup ? (guid.length > 0 ? guid : handleID) : (handleID.length > 0 ? handleID : displayName);
        t.avatarSeed = DKHashString(seedKey);
        t.avatarImage = photo ?: [DKMessagesMonitor monogramAvatarForName:displayName seed:t.avatarSeed];
        // Apple Messages timestamps are nanoseconds since 2001-01-01 on macOS 10.13+
        t.lastMessageDate = (rawDate > 1000000000000LL) ? ((double)rawDate / 1e9) : (double)rawDate;
        [results addObject:t];
    }

    if (stepRC == SQLITE_DONE) {
        querySucceeded = YES;
    } else {
        NSLog(@"[DKMessagesMonitor] SQLite query failed mid-step (rc=%d: %s)", stepRC, sqlite3_errmsg(db));
    }
    sqlite3_finalize(stmt);
    sqlite3_close(db);

    if (querySucceeded && self.monitoringGeneration == gen && !self.testOverrideActive) {
        self.lastDBStatSignature = statSig;
        [self publishThreadsFromWorker:results];
    }
}

- (void)publishThreadsFromWorker:(NSArray<DKUnreadMessageThread *> *)threads {
    uint64_t gen = self.monitoringGeneration;
    NSArray<DKUnreadMessageThread *> *copy = [[NSArray alloc] initWithArray:threads copyItems:YES];
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || s.testOverrideActive || s.monitoringGeneration != gen) return;
        BOOL same = (s.unreadThreads.count == copy.count);
        if (same) {
            for (NSUInteger i = 0; i < copy.count; ++i) {
                DKUnreadMessageThread *a = s.unreadThreads[i];
                DKUnreadMessageThread *b = copy[i];
                if (![a.chatGUID isEqualToString:b.chatGUID] ||
                    ![a.handleID isEqualToString:b.handleID] ||
                    ![a.displayName isEqualToString:b.displayName] ||
                    ![a.previewText isEqualToString:b.previewText] ||
                    a.unreadCount != b.unreadCount) {
                    same = NO;
                    break;
                }
            }
        }
        if (same) return;
        s.unreadThreads = copy;
        if ([s.delegate respondsToSelector:@selector(messagesMonitor:didUpdateUnreadThreads:)]) {
            [s.delegate messagesMonitor:s didUpdateUnreadThreads:copy];
        }
    });
}

static NSURL * _Nullable DKBuildConversationURL(NSString *scheme, NSString *queryName, NSString *value) {
    if (scheme.length == 0 || queryName.length == 0 || value.length == 0) return nil;
    NSURLComponents *comps = [[NSURLComponents alloc] init];
    comps.scheme = scheme;
    comps.host = @"open";
    comps.queryItems = @[[NSURLQueryItem queryItemWithName:queryName value:value]];
    // RFC 3986 leaves '+' unencoded in query items; encode it explicitly so phone numbers like +1415... never decode as spaces.
    if (comps.percentEncodedQuery.length > 0) {
        comps.percentEncodedQuery = [comps.percentEncodedQuery stringByReplacingOccurrencesOfString:@"+" withString:@"%2B"];
    }
    return comps.URL;
}

- (BOOL)openConversationForThread:(DKUnreadMessageThread *)thread {
    if (!thread) return NO;
    NSString *handle = thread.handleID;
    BOOL isGroup = DKIsGroupConversation(thread.chatGUID ?: @"", 0);
    if (isGroup && handle.length > 0) {
        NSURL *groupURL = DKBuildConversationURL(@"sms", @"groupid", handle);
        if (groupURL && [NSWorkspace.sharedWorkspace openURL:groupURL]) {
            return YES;
        }
    } else if (handle.length > 0) {
        NSURL *url = DKBuildConversationURL(@"imessage", @"addresses", handle);
        if (url && [NSWorkspace.sharedWorkspace openURL:url]) {
            return YES;
        }
        NSURL *smsURL = DKBuildConversationURL(@"sms", @"addresses", handle);
        if (smsURL && [NSWorkspace.sharedWorkspace openURL:smsURL]) {
            return YES;
        }
    }
    NSURL *appURL = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:@"com.apple.MobileSMS"];
    if (appURL) {
        NSWorkspaceOpenConfiguration *cfg = [NSWorkspaceOpenConfiguration configuration];
        cfg.activates = YES;
        [NSWorkspace.sharedWorkspace openApplicationAtURL:appURL configuration:cfg completionHandler:nil];
        return YES;
    }
    return NO;
}

+ (NSImage *)monogramAvatarForName:(NSString *)name seed:(NSUInteger)seed {
    (void)name;
    (void)seed;
    // Exact Apple Messages default contact silhouette (matching macOS 27 Messages dark slate-plum disk + white head & lens shoulders)
    NSSize sz = NSMakeSize(128.0, 128.0);
    NSImage *img = [[NSImage alloc] initWithSize:sz];
    [img lockFocus];
    NSGraphicsContext.currentContext.imageInterpolation = NSImageInterpolationHigh;

    NSRect full = NSMakeRect(0, 0, sz.width, sz.height);
    NSBezierPath *disk = [NSBezierPath bezierPathWithOvalInRect:full];
    [disk addClip];

    NSGradient *bg = [[NSGradient alloc]
        initWithStartingColor:[NSColor colorWithSRGBRed:0.365 green:0.345 blue:0.431 alpha:1.0]
                  endingColor:[NSColor colorWithSRGBRed:0.278 green:0.263 blue:0.341 alpha:1.0]];
    [bg drawInRect:full angle:270.0];

    [NSColor.whiteColor setFill];

    // Minimalist circular head centered slightly above midline
    CGFloat headDia = 45.0;
    NSRect headR = NSMakeRect((sz.width - headDia) * 0.5, 63.0, headDia, headDia);
    [[NSBezierPath bezierPathWithOvalInRect:headR] fill];

    // Crisp almond / lens-shaped shoulders matching Apple Messages' exact silhouette
    NSBezierPath *shoulders = [NSBezierPath bezierPath];
    [shoulders moveToPoint:NSMakePoint(24.0, 35.0)];
    [shoulders curveToPoint:NSMakePoint(104.0, 35.0)
              controlPoint1:NSMakePoint(44.0, 56.5)
              controlPoint2:NSMakePoint(84.0, 56.5)];
    [shoulders curveToPoint:NSMakePoint(24.0, 35.0)
              controlPoint1:NSMakePoint(84.0, 13.5)
              controlPoint2:NSMakePoint(44.0, 13.5)];
    [shoulders closePath];
    [shoulders fill];

    [img unlockFocus];
    return img;
}

+ (NSArray<DKUnreadMessageThread *> *)samplePreviewThreads {
    DKUnreadMessageThread *t1 = [[DKUnreadMessageThread alloc] init];
    t1.chatGUID = @"preview-1";
    t1.handleID = @"alex@icloud.com";
    t1.displayName = @"Alex Rivera";
    t1.previewText = @"Are we still on for coffee at 4?";
    t1.unreadCount = 2;
    t1.avatarSeed = 1;
    t1.avatarImage = [self monogramAvatarForName:t1.displayName seed:t1.avatarSeed];

    DKUnreadMessageThread *t2 = [[DKUnreadMessageThread alloc] init];
    t2.chatGUID = @"preview-2";
    t2.handleID = @"linh@icloud.com";
    t2.displayName = @"Linh Nguyen";
    t2.previewText = @"Just sent over the final build!";
    t2.unreadCount = 1;
    t2.avatarSeed = 3;
    t2.avatarImage = [self monogramAvatarForName:t2.displayName seed:t2.avatarSeed];

    return @[t1, t2];
}

- (void)injectTestThreads:(nullable NSArray<DKUnreadMessageThread *> *)threads {
    if (threads == nil) {
        self.testOverrideActive = NO;
        [self refreshNow];
        return;
    }
    self.testOverrideActive = YES;
    NSUInteger limit = MIN(threads.count, self.maxThreads);
    NSArray<DKUnreadMessageThread *> *sliced = [threads subarrayWithRange:NSMakeRange(0, limit)];
    self.unreadThreads = [[NSArray alloc] initWithArray:sliced copyItems:YES];
    if ([self.delegate respondsToSelector:@selector(messagesMonitor:didUpdateUnreadThreads:)]) {
        [self.delegate messagesMonitor:self didUpdateUnreadThreads:self.unreadThreads];
    }
}

@end
