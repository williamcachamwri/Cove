#import "DKMessagesMonitor.h"
#import <Contacts/Contacts.h>
#import <fcntl.h>
#import <sqlite3.h>
#import <unistd.h>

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

static NSString *DKInitialsForName(NSString *name) {
    NSString *trimmed = [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (trimmed.length == 0) return @"?";
    NSArray<NSString *> *parts = [trimmed componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    NSMutableArray<NSString *> *nonEmpty = [NSMutableArray array];
    for (NSString *p in parts) {
        if (p.length > 0) [nonEmpty addObject:p];
    }
    if (nonEmpty.count == 0) return @"?";
    NSString *first = nonEmpty.firstObject;
    NSRange r1 = [first rangeOfComposedCharacterSequenceAtIndex:0];
    NSString *c1 = [[first substringWithRange:r1] uppercaseString];
    if (nonEmpty.count >= 2) {
        NSString *last = nonEmpty.lastObject;
        NSRange r2 = [last rangeOfComposedCharacterSequenceAtIndex:0];
        NSString *c2 = [[last substringWithRange:r2] uppercaseString];
        return [c1 stringByAppendingString:c2];
    }
    return c1;
}

// Extracts readable UTF-8 text from Apple Messages' NSArchiver attributedBody blob (macOS 13-27)
static NSString * _Nullable DKExtractTextFromAttributedBody(const void *bytes, int length) {
    if (!bytes || length <= 8) return nil;
    NSData *data = [NSData dataWithBytes:bytes length:(NSUInteger)length];
    // Fast scan for Apple's typedstream "NSString" marker: ... "NSString" + 0x01 0x94 0x84 0x01 '+' <len> <utf8>
    const uint8_t *buf = (const uint8_t *)data.bytes;
    NSUInteger n = data.length;
    const char *needle = "NSString";
    size_t needleLen = 8;
    for (NSUInteger i = 0; i + needleLen + 8 < n; ++i) {
        if (memcmp(buf + i, needle, needleLen) != 0) continue;
        // Look ahead up to 16 bytes for '+' (0x2B) length prefix
        for (NSUInteger j = i + needleLen; j < MIN(n - 2, i + needleLen + 16); ++j) {
            if (buf[j] != '+') continue;
            NSUInteger pos = j + 1;
            NSUInteger strLen = 0;
            uint8_t b0 = buf[pos++];
            if (b0 < 0x80) {
                strLen = b0;
            } else if (b0 == 0x81 && pos + 2 <= n) {
                strLen = (NSUInteger)buf[pos] | ((NSUInteger)buf[pos + 1] << 8);
                pos += 2;
            } else if (b0 == 0x82 && pos + 4 <= n) {
                strLen = (NSUInteger)buf[pos] | ((NSUInteger)buf[pos + 1] << 8) |
                         ((NSUInteger)buf[pos + 2] << 16) | ((NSUInteger)buf[pos + 3] << 24);
                pos += 4;
            } else {
                continue;
            }
            if (strLen > 0 && strLen <= 4096 && pos + strLen <= n) {
                NSString *s = [[NSString alloc] initWithBytes:buf + pos length:strLen encoding:NSUTF8StringEncoding];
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

@interface DKMessagesMonitor ()
@property (nonatomic, copy, readwrite) NSArray<DKUnreadMessageThread *> *unreadThreads;
@property (nonatomic, assign, readwrite) BOOL isMonitoring;
@property (nonatomic, strong) dispatch_queue_t workerQueue;
@property (nonatomic, strong, nullable) dispatch_source_t pollTimer;
@property (nonatomic, strong, nullable) dispatch_source_t walWatcher;
@property (nonatomic, assign) int watchedFD;
@property (nonatomic, assign) BOOL testOverrideActive;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSDictionary *> *contactCache;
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

- (BOOL)hasFullDiskAccess {
    int fd = open(self.chatDatabasePath.fileSystemRepresentation, O_RDONLY);
    if (fd >= 0) {
        close(fd);
        return YES;
    }
    return NO;
}

- (BOOL)hasContactsAccess {
    return [CNContactStore authorizationStatusForEntityType:CNEntityTypeContacts] == CNAuthorizationStatusAuthorized;
}

- (void)startMonitoring {
    if (self.isMonitoring) return;
    self.isMonitoring = YES;

    __weak typeof(self) weakSelf = self;
    dispatch_async(self.workerQueue, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.isMonitoring) return;
        [s installWALWatcherOnWorker];
        [s refreshOnWorker];
    });

    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, self.workerQueue);
    dispatch_source_set_timer(timer,
                              dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2500 * NSEC_PER_MSEC)),
                              (uint64_t)(2500 * NSEC_PER_MSEC),
                              (uint64_t)(400 * NSEC_PER_MSEC));
    dispatch_source_set_event_handler(timer, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.isMonitoring || s.testOverrideActive) return;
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
    if (self.pollTimer) {
        dispatch_source_cancel(self.pollTimer);
        self.pollTimer = nil;
    }
    dispatch_sync(self.workerQueue, ^{
        [self tearDownWALWatcherOnWorker];
    });
}

- (void)refreshNow {
    if (self.testOverrideActive) return;
    __weak typeof(self) weakSelf = self;
    dispatch_async(self.workerQueue, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        [s refreshOnWorker];
    });
}

- (void)tearDownWALWatcherOnWorker {
    if (self.walWatcher) {
        dispatch_source_cancel(self.walWatcher);
        self.walWatcher = nil;
    }
    if (self.watchedFD >= 0) {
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

    self.watchedFD = fd;
    dispatch_source_t src = dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE,
                                                   (uintptr_t)fd,
                                                   DISPATCH_VNODE_WRITE | DISPATCH_VNODE_EXTEND | DISPATCH_VNODE_RENAME,
                                                   self.workerQueue);
    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(src, ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.isMonitoring || s.testOverrideActive) return;
        [s refreshOnWorker];
    });
    dispatch_source_set_cancel_handler(src, ^{
        // fd closed in tearDownWALWatcherOnWorker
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

    NSMutableArray<DKUnreadMessageThread *> *results = [NSMutableArray array];
    sqlite3 *db = NULL;
    int rc = sqlite3_open_v2(self.chatDatabasePath.fileSystemRepresentation,
                             &db,
                             SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX,
                             NULL);
    if (rc == SQLITE_OK && db) {
        sqlite3_busy_timeout(db, 200);
        const char *sql =
            "SELECT c.guid, "
            "       COALESCE(NULLIF(c.display_name, ''), h.id, c.chat_identifier, ''), "
            "       COALESCE(h.id, c.chat_identifier, ''), "
            "       m.text, "
            "       m.attributedBody, "
            "       COUNT(m.ROWID) AS unread_cnt, "
            "       MAX(m.date) AS latest_date "
            "FROM chat c "
            "JOIN chat_message_join cmj ON cmj.chat_id = c.ROWID "
            "JOIN message m ON m.ROWID = cmj.message_id "
            "LEFT JOIN handle h ON h.ROWID = m.handle_id "
            "WHERE m.is_read = 0 AND m.is_from_me = 0 AND m.item_type = 0 "
            "  AND m.is_finished = 1 AND m.is_empty = 0 AND m.date_read = 0 "
            "GROUP BY c.ROWID "
            "ORDER BY latest_date DESC "
            "LIMIT ?;";

        sqlite3_stmt *stmt = NULL;
        if (sqlite3_prepare_v2(db, sql, -1, &stmt, NULL) == SQLITE_OK && stmt) {
            sqlite3_bind_int(stmt, 1, (int)self.maxThreads);
            while (sqlite3_step(stmt) == SQLITE_ROW) {
                const unsigned char *guidCStr = sqlite3_column_text(stmt, 0);
                const unsigned char *nameCStr = sqlite3_column_text(stmt, 1);
                const unsigned char *handleCStr = sqlite3_column_text(stmt, 2);
                const unsigned char *textCStr = sqlite3_column_text(stmt, 3);
                const void *bodyBlob = sqlite3_column_blob(stmt, 4);
                int bodyLen = sqlite3_column_bytes(stmt, 4);
                int unreadCnt = sqlite3_column_int(stmt, 5);
                int64_t rawDate = sqlite3_column_int64(stmt, 6);

                NSString *guid = guidCStr ? [NSString stringWithUTF8String:(const char *)guidCStr] : @"";
                NSString *displayName = nameCStr ? [NSString stringWithUTF8String:(const char *)nameCStr] : @"";
                NSString *handleID = handleCStr ? [NSString stringWithUTF8String:(const char *)handleCStr] : @"";
                NSString *preview = textCStr ? [NSString stringWithUTF8String:(const char *)textCStr] : @"";
                preview = [preview stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                if (preview.length == 0 && bodyBlob && bodyLen > 0) {
                    preview = DKExtractTextFromAttributedBody(bodyBlob, bodyLen) ?: @"";
                }
                if (preview.length == 0) {
                    preview = NSLocalizedString(@"New message", nil);
                }

                NSImage *photo = nil;
                [self resolveContactInfoForHandle:handleID displayName:&displayName avatarImage:&photo];
                if (displayName.length == 0) {
                    displayName = (handleID.length > 0) ? handleID : NSLocalizedString(@"Messages", nil);
                }

                DKUnreadMessageThread *t = [[DKUnreadMessageThread alloc] init];
                t.chatGUID = guid;
                t.handleID = handleID;
                t.displayName = displayName;
                t.previewText = preview;
                t.unreadCount = MAX(1, unreadCnt);
                t.avatarSeed = DKHashString(handleID.length > 0 ? handleID : displayName);
                t.avatarImage = photo ?: [DKMessagesMonitor monogramAvatarForName:displayName seed:t.avatarSeed];
                // Apple Messages timestamps are nanoseconds since 2001-01-01 on macOS 10.13+
                t.lastMessageDate = (rawDate > 1000000000000LL) ? ((double)rawDate / 1e9) : (double)rawDate;
                [results addObject:t];
            }
            sqlite3_finalize(stmt);
        }
    }
    if (db) {
        sqlite3_close(db);
    }

    [self publishThreadsFromWorker:results];
}

- (void)publishThreadsFromWorker:(NSArray<DKUnreadMessageThread *> *)threads {
    NSArray<DKUnreadMessageThread *> *copy = [[NSArray alloc] initWithArray:threads copyItems:YES];
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || s.testOverrideActive) return;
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

- (BOOL)openConversationForThread:(DKUnreadMessageThread *)thread {
    if (!thread) return NO;
    NSString *handle = thread.handleID;
    if (handle.length > 0) {
        NSString *encoded = [handle stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLQueryAllowedCharacterSet];
        NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"imessage://open?addresses=%@", encoded]];
        if (url && [NSWorkspace.sharedWorkspace openURL:url]) {
            return YES;
        }
        NSURL *smsURL = [NSURL URLWithString:[NSString stringWithFormat:@"sms://%@", encoded]];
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
    static const CGFloat kPalettes[][6] = {
        // Refined Apple Messages contact tones (top RGB -> bottom RGB)
        { 0.56, 0.62, 0.70,  0.39, 0.45, 0.53 }, // Cool Slate
        { 0.36, 0.65, 0.85,  0.19, 0.46, 0.72 }, // Coastal Blue
        { 0.43, 0.72, 0.54,  0.24, 0.54, 0.38 }, // Sage Green
        { 0.88, 0.56, 0.42,  0.73, 0.36, 0.25 }, // Warm Terracotta
        { 0.57, 0.54, 0.84,  0.38, 0.35, 0.68 }, // Soft Indigo
        { 0.83, 0.65, 0.34,  0.66, 0.46, 0.18 }, // Warm Ochre
    };
    size_t idx = seed % (sizeof(kPalettes) / sizeof(kPalettes[0]));
    const CGFloat *c = kPalettes[idx];

    NSSize sz = NSMakeSize(128.0, 128.0);
    NSImage *img = [[NSImage alloc] initWithSize:sz];
    [img lockFocus];
    NSRect rect = NSMakeRect(0, 0, sz.width, sz.height);
    NSBezierPath *circle = [NSBezierPath bezierPathWithOvalInRect:rect];
    [circle addClip];

    NSGradient *grad = [[NSGradient alloc] initWithStartingColor:[NSColor colorWithSRGBRed:c[0] green:c[1] blue:c[2] alpha:1.0]
                                                     endingColor:[NSColor colorWithSRGBRed:c[3] green:c[4] blue:c[5] alpha:1.0]];
    [grad drawInRect:rect angle:270.0];

    NSString *initials = DKInitialsForName(name);
    NSFont *font = [NSFont systemFontOfSize:(initials.length > 1 ? 46.0 : 54.0) weight:NSFontWeightMedium];
    NSFontDescriptor *rounded = [font.fontDescriptor fontDescriptorWithDesign:NSFontDescriptorSystemDesignRounded];
    if (rounded) {
        NSFont *rf = [NSFont fontWithDescriptor:rounded size:font.pointSize];
        if (rf) font = rf;
    }
    NSDictionary *attrs = @{
        NSFontAttributeName: font,
        NSForegroundColorAttributeName: [NSColor colorWithWhite:1.0 alpha:0.96],
    };
    NSSize ts = [initials sizeWithAttributes:attrs];
    [initials drawAtPoint:NSMakePoint(floor((sz.width - ts.width) * 0.5),
                                      floor((sz.height - ts.height) * 0.5) + 1.0)
           withAttributes:attrs];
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
