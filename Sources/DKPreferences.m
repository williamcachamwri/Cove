#import "DKPreferences.h"

NSString * const DKPreferencesDomain = @"com.dockclone.Dock";
NSString * const DKPreferencesDidChangeNotification = @"DKPreferencesDidChangeNotification";

static NSString *DKPathFromDockFileData(NSDictionary *fileData) {
    if (![fileData isKindOfClass:[NSDictionary class]]) {
        return nil;
    }
    NSString *raw = fileData[@"_CFURLString"];
    if (![raw isKindOfClass:[NSString class]] || raw.length == 0) {
        return nil;
    }
    if ([raw hasPrefix:@"file://"]) {
        NSURL *u = [NSURL URLWithString:raw];
        return u.path;
    }
    return raw;
}

@implementation DKTileRecord

- (instancetype)init {
    self = [super init];
    if (self) {
        _identifier = NSUUID.UUID.UUIDString;
        _showAs = DKStackShowAsAutomatic;
        _displayAs = DKStackDisplayAsStack;
        _sortBy = DKStackSortByDateAdded;
        _pinned = YES;
    }
    return self;
}

- (id)copyWithZone:(nullable NSZone *)zone {
    DKTileRecord *c = [[DKTileRecord allocWithZone:zone] init];
    c.identifier = self.identifier;
    c.kind = self.kind;
    c.path = self.path;
    c.bundleIdentifier = self.bundleIdentifier;
    c.label = self.label;
    c.urlString = self.urlString;
    c.showAs = self.showAs;
    c.displayAs = self.displayAs;
    c.sortBy = self.sortBy;
    c.smallSpacer = self.smallSpacer;
    c.pinned = self.pinned;
    return c;
}

- (NSDictionary<NSString *, id> *)toDictionary {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    d[@"id"] = self.identifier ?: NSUUID.UUID.UUIDString;
    d[@"kind"] = @(self.kind);
    if (self.path) d[@"path"] = self.path;
    if (self.bundleIdentifier) d[@"bundleID"] = self.bundleIdentifier;
    if (self.label) d[@"label"] = self.label;
    if (self.urlString) d[@"url"] = self.urlString;
    d[@"showAs"] = @(self.showAs);
    d[@"displayAs"] = @(self.displayAs);
    d[@"sortBy"] = @(self.sortBy);
    if (self.smallSpacer) d[@"smallSpacer"] = @YES;
    d[@"pinned"] = @(self.pinned);
    return d;
}

+ (nullable instancetype)fromDictionary:(NSDictionary<NSString *, id> *)dict {
    if (![dict isKindOfClass:[NSDictionary class]]) {
        return nil;
    }
    DKTileRecord *r = [[DKTileRecord alloc] init];
    if ([dict[@"id"] isKindOfClass:[NSString class]]) r.identifier = dict[@"id"];
    if ([dict[@"kind"] isKindOfClass:[NSNumber class]]) r.kind = (DKTileKind)[dict[@"kind"] integerValue];
    if ([dict[@"path"] isKindOfClass:[NSString class]]) r.path = dict[@"path"];
    if ([dict[@"bundleID"] isKindOfClass:[NSString class]]) r.bundleIdentifier = dict[@"bundleID"];
    if ([dict[@"label"] isKindOfClass:[NSString class]]) r.label = dict[@"label"];
    if ([dict[@"url"] isKindOfClass:[NSString class]]) r.urlString = dict[@"url"];
    if ([dict[@"showAs"] isKindOfClass:[NSNumber class]]) r.showAs = (DKStackShowAs)[dict[@"showAs"] integerValue];
    if ([dict[@"displayAs"] isKindOfClass:[NSNumber class]]) r.displayAs = (DKStackDisplayAs)[dict[@"displayAs"] integerValue];
    if ([dict[@"sortBy"] isKindOfClass:[NSNumber class]]) r.sortBy = (DKStackSortBy)[dict[@"sortBy"] integerValue];
    if ([dict[@"smallSpacer"] isKindOfClass:[NSNumber class]]) r.smallSpacer = [dict[@"smallSpacer"] boolValue];
    if ([dict[@"pinned"] isKindOfClass:[NSNumber class]]) r.pinned = [dict[@"pinned"] boolValue];
    return r;
}

@end

@interface DKPreferences ()
@property (nonatomic, copy) NSString *domain;
@property (nonatomic, strong) NSUserDefaults *defaults;
@end
