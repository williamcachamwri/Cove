#import "DKWeatherMonitor.h"
#import <CoreLocation/CoreLocation.h>
#import <math.h>

static NSString * const kDKWeatherCacheDefaultsKey = @"dk.weather.cachedSnapshot.v1";
static const NSTimeInterval kDKWeatherRefreshIntervalSec = 15.0 * 60.0;
static const NSTimeInterval kDKWeatherWakeStaleSec = 10.0 * 60.0;

@implementation DKWeatherHourEntry
- (id)copyWithZone:(nullable NSZone *)zone {
    DKWeatherHourEntry *c = [[DKWeatherHourEntry allocWithZone:zone] init];
    c.date = self.date;
    c.hourLabel = self.hourLabel;
    c.temperatureC = self.temperatureC;
    c.weatherCode = self.weatherCode;
    c.symbolName = self.symbolName;
    c.precipitationProbability = self.precipitationProbability;
    c.isDaylight = self.isDaylight;
    return c;
}
@end

@implementation DKWeatherDayEntry
- (id)copyWithZone:(nullable NSZone *)zone {
    DKWeatherDayEntry *c = [[DKWeatherDayEntry allocWithZone:zone] init];
    c.date = self.date;
    c.dayLabel = self.dayLabel;
    c.weatherCode = self.weatherCode;
    c.symbolName = self.symbolName;
    c.lowTempC = self.lowTempC;
    c.highTempC = self.highTempC;
    c.precipitationProbability = self.precipitationProbability;
    c.uvIndexMax = self.uvIndexMax;
    c.isToday = self.isToday;
    return c;
}
@end

@implementation DKWeatherCityResult
@end

@implementation DKWeatherSnapshot
- (id)copyWithZone:(nullable NSZone *)zone {
    DKWeatherSnapshot *c = [[DKWeatherSnapshot allocWithZone:zone] init];
    c.cityName = self.cityName;
    c.regionName = self.regionName;
    c.latitude = self.latitude;
    c.longitude = self.longitude;
    c.currentTempC = self.currentTempC;
    c.apparentTempC = self.apparentTempC;
    c.highTempC = self.highTempC;
    c.lowTempC = self.lowTempC;
    c.weatherCode = self.weatherCode;
    c.conditionName = self.conditionName;
    c.symbolName = self.symbolName;
    c.isDaylight = self.isDaylight;
    c.precipitationProbability = self.precipitationProbability;
    c.uvIndex = self.uvIndex;
    c.humidityPercent = self.humidityPercent;
    c.windSpeedKmh = self.windSpeedKmh;
    c.fetchedAt = self.fetchedAt;
    NSMutableArray<DKWeatherHourEntry *> *hrs = [NSMutableArray arrayWithCapacity:self.hourlyEntries.count];
    for (DKWeatherHourEntry *h in self.hourlyEntries) [hrs addObject:[h copyWithZone:zone]];
    c.hourlyEntries = hrs;
    NSMutableArray<DKWeatherDayEntry *> *days = [NSMutableArray arrayWithCapacity:self.dailyEntries.count];
    for (DKWeatherDayEntry *d in self.dailyEntries) [days addObject:[d copyWithZone:zone]];
    c.dailyEntries = days;
    c.usingCustomCity = self.usingCustomCity;
    c.sampleData = self.sampleData;
    return c;
}
@end

#pragma mark - Shared Location Permission Helper

@interface DKWeatherLocationRequester : NSObject <CLLocationManagerDelegate>
@property (nonatomic, strong) CLLocationManager *manager;
@property (nonatomic, copy, nullable) void (^pendingCompletion)(BOOL granted);
@property (nonatomic, copy, nullable) void (^pendingLocationCallback)(CLLocation * _Nullable location);
@property (nonatomic, assign) BOOL requestingOneShotLocation;
+ (instancetype)sharedRequester;
@end

@implementation DKWeatherLocationRequester

+ (instancetype)sharedRequester {
    static DKWeatherLocationRequester *inst = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        inst = [[DKWeatherLocationRequester alloc] init];
    });
    return inst;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _manager = [[CLLocationManager alloc] init];
        _manager.delegate = self;
        _manager.desiredAccuracy = kCLLocationAccuracyKilometer;
    }
    return self;
}

- (void)locationManagerDidChangeAuthorization:(CLLocationManager *)manager {
    CLAuthorizationStatus st = manager.authorizationStatus;
    if (st == kCLAuthorizationStatusNotDetermined) return;
    BOOL granted = (st == kCLAuthorizationStatusAuthorizedAlways);
    void (^cb)(BOOL) = self.pendingCompletion;
    self.pendingCompletion = nil;
    if (cb) {
        dispatch_async(dispatch_get_main_queue(), ^{
            cb(granted);
        });
    }
}

- (void)locationManager:(CLLocationManager *)manager didUpdateLocations:(NSArray<CLLocation *> *)locations {
    if (!self.requestingOneShotLocation) return;
    self.requestingOneShotLocation = NO;
    [manager stopUpdatingLocation];
    CLLocation *loc = locations.lastObject;
    void (^cb)(CLLocation * _Nullable) = self.pendingLocationCallback;
    self.pendingLocationCallback = nil;
    if (cb) {
        dispatch_async(dispatch_get_main_queue(), ^{
            cb(loc);
        });
    }
}

- (void)locationManager:(CLLocationManager *)manager didFailWithError:(NSError *)error {
    (void)error;
    if (!self.requestingOneShotLocation) return;
    self.requestingOneShotLocation = NO;
    [manager stopUpdatingLocation];
    void (^cb)(CLLocation * _Nullable) = self.pendingLocationCallback;
    self.pendingLocationCallback = nil;
    if (cb) {
        dispatch_async(dispatch_get_main_queue(), ^{
            cb(nil);
        });
    }
}

- (void)requestOneShotLocationWithCompletion:(void (^)(CLLocation * _Nullable location))completion {
    if (![DKWeatherMonitor hasLocationAccess]) {
        completion(nil);
        return;
    }
    CLLocation *cached = self.manager.location;
    if (cached && fabs(cached.timestamp.timeIntervalSinceNow) < 1800.0) {
        completion(cached);
        return;
    }
    self.pendingLocationCallback = completion;
    self.requestingOneShotLocation = YES;
    [self.manager startUpdatingLocation];

    // Bounded 4s timeout so IP geolocation fallback kicks in cleanly if CoreLocation stalls
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s || !s.requestingOneShotLocation) return;
        s.requestingOneShotLocation = NO;
        [s.manager stopUpdatingLocation];
        void (^cb)(CLLocation * _Nullable) = s.pendingLocationCallback;
        s.pendingLocationCallback = nil;
        if (cb) cb(s.manager.location);
    });
}

@end

#pragma mark - Snapshot Persistence Helpers

static NSDictionary *DKWeatherSerializeSnapshot(DKWeatherSnapshot *snap) {
    if (!snap || snap.sampleData) return @{};
    NSMutableArray *hrs = [NSMutableArray arrayWithCapacity:snap.hourlyEntries.count];
    for (DKWeatherHourEntry *h in snap.hourlyEntries) {
        [hrs addObject:@{
            @"t": @(h.date ? h.date.timeIntervalSince1970 : 0.0),
            @"l": h.hourLabel ?: @"",
            @"c": @(h.temperatureC),
            @"w": @(h.weatherCode),
            @"s": h.symbolName ?: @"cloud.sun.fill",
            @"p": @(h.precipitationProbability),
            @"d": @(h.isDaylight),
        }];
    }
    NSMutableArray *days = [NSMutableArray arrayWithCapacity:snap.dailyEntries.count];
    for (DKWeatherDayEntry *d in snap.dailyEntries) {
        [days addObject:@{
            @"t": @(d.date ? d.date.timeIntervalSince1970 : 0.0),
            @"l": d.dayLabel ?: @"",
            @"w": @(d.weatherCode),
            @"s": d.symbolName ?: @"cloud.sun.fill",
            @"lo": @(d.lowTempC),
            @"hi": @(d.highTempC),
            @"p": @(d.precipitationProbability),
            @"uv": @(d.uvIndexMax),
            @"td": @(d.isToday),
        }];
    }
    return @{
        @"city": snap.cityName ?: @"",
        @"region": snap.regionName ?: @"",
        @"lat": @(snap.latitude),
        @"lon": @(snap.longitude),
        @"temp": @(snap.currentTempC),
        @"app": @(snap.apparentTempC),
        @"hi": @(snap.highTempC),
        @"lo": @(snap.lowTempC),
        @"wmo": @(snap.weatherCode),
        @"cond": snap.conditionName ?: @"",
        @"sym": snap.symbolName ?: @"cloud.sun.fill",
        @"day": @(snap.isDaylight),
        @"pop": @(snap.precipitationProbability),
        @"uv": @(snap.uvIndex),
        @"hum": @(snap.humidityPercent),
        @"wind": @(snap.windSpeedKmh),
        @"at": @(snap.fetchedAt ? snap.fetchedAt.timeIntervalSince1970 : NSDate.date.timeIntervalSince1970),
        @"custom": @(snap.usingCustomCity),
        @"hourly": hrs,
        @"daily": days,
    };
}

static DKWeatherSnapshot * _Nullable DKWeatherDeserializeSnapshot(NSDictionary *dict) {
    if (![dict isKindOfClass:[NSDictionary class]]) return nil;
    NSString *city = dict[@"city"];
    if (![city isKindOfClass:[NSString class]] || city.length == 0) return nil;
    NSNumber *atNum = dict[@"at"];
    NSTimeInterval atTs = [atNum isKindOfClass:[NSNumber class]] ? atNum.doubleValue : 0.0;
    // Discard cached snapshots older than 6 hours so stale weather never lingers across days
    if (atTs <= 0.0 || fabs([[NSDate dateWithTimeIntervalSince1970:atTs] timeIntervalSinceNow]) > 6.0 * 3600.0) {
        return nil;
    }

    DKWeatherSnapshot *s = [[DKWeatherSnapshot alloc] init];
    s.cityName = city;
    NSString *reg = dict[@"region"];
    s.regionName = ([reg isKindOfClass:[NSString class]] && reg.length > 0) ? reg : nil;
    s.latitude = [dict[@"lat"] doubleValue];
    s.longitude = [dict[@"lon"] doubleValue];
    s.currentTempC = [dict[@"temp"] doubleValue];
    s.apparentTempC = [dict[@"app"] doubleValue];
    s.highTempC = [dict[@"hi"] doubleValue];
    s.lowTempC = [dict[@"lo"] doubleValue];
    s.weatherCode = [dict[@"wmo"] integerValue];
    s.conditionName = [dict[@"cond"] isKindOfClass:[NSString class]] ? dict[@"cond"] : [DKWeatherMonitor conditionNameForWMOCode:s.weatherCode];
    s.isDaylight = [dict[@"day"] boolValue];
    s.symbolName = [dict[@"sym"] isKindOfClass:[NSString class]] ? dict[@"sym"] : [DKWeatherMonitor symbolNameForWMOCode:s.weatherCode isDaylight:s.isDaylight];
    s.precipitationProbability = [dict[@"pop"] integerValue];
    s.uvIndex = [dict[@"uv"] doubleValue];
    s.humidityPercent = [dict[@"hum"] integerValue];
    s.windSpeedKmh = [dict[@"wind"] doubleValue];
    s.fetchedAt = [NSDate dateWithTimeIntervalSince1970:atTs];
    s.usingCustomCity = [dict[@"custom"] boolValue];

    NSMutableArray<DKWeatherHourEntry *> *hrs = [NSMutableArray array];
    NSArray *rawH = dict[@"hourly"];
    if ([rawH isKindOfClass:[NSArray class]]) {
        for (id obj in rawH) {
            if (![obj isKindOfClass:[NSDictionary class]]) continue;
            DKWeatherHourEntry *h = [[DKWeatherHourEntry alloc] init];
            h.date = [NSDate dateWithTimeIntervalSince1970:[obj[@"t"] doubleValue]];
            h.hourLabel = [obj[@"l"] isKindOfClass:[NSString class]] ? obj[@"l"] : @"";
            h.temperatureC = [obj[@"c"] doubleValue];
            h.weatherCode = [obj[@"w"] integerValue];
            h.isDaylight = [obj[@"d"] boolValue];
            h.symbolName = [obj[@"s"] isKindOfClass:[NSString class]] ? obj[@"s"] : [DKWeatherMonitor symbolNameForWMOCode:h.weatherCode isDaylight:h.isDaylight];
            h.precipitationProbability = [obj[@"p"] integerValue];
            [hrs addObject:h];
        }
    }
    s.hourlyEntries = hrs;

    NSMutableArray<DKWeatherDayEntry *> *days = [NSMutableArray array];
    NSArray *rawD = dict[@"daily"];
    if ([rawD isKindOfClass:[NSArray class]]) {
        for (id obj in rawD) {
            if (![obj isKindOfClass:[NSDictionary class]]) continue;
            DKWeatherDayEntry *d = [[DKWeatherDayEntry alloc] init];
            d.date = [NSDate dateWithTimeIntervalSince1970:[obj[@"t"] doubleValue]];
            d.dayLabel = [obj[@"l"] isKindOfClass:[NSString class]] ? obj[@"l"] : @"";
            d.weatherCode = [obj[@"w"] integerValue];
            d.symbolName = [obj[@"s"] isKindOfClass:[NSString class]] ? obj[@"s"] : [DKWeatherMonitor symbolNameForWMOCode:d.weatherCode isDaylight:YES];
            d.lowTempC = [obj[@"lo"] doubleValue];
            d.highTempC = [obj[@"hi"] doubleValue];
            d.precipitationProbability = [obj[@"p"] integerValue];
            d.uvIndexMax = [obj[@"uv"] doubleValue];
            d.isToday = [obj[@"td"] boolValue];
            [days addObject:d];
        }
    }
    s.dailyEntries = days;
    return s;
}

#pragma mark - DKWeatherMonitor

@interface DKWeatherMonitor ()
@property (nonatomic, strong, readwrite, nullable) DKWeatherSnapshot *currentSnapshot;
@property (nonatomic, strong, nullable) DKWeatherSnapshot *liveSnapshot;
@property (nonatomic, strong, nullable) DKWeatherSnapshot *injectedSnapshot;
@property (nonatomic, assign, readwrite, getter=isFetching) BOOL fetching;
@property (nonatomic, assign) BOOL started;
@property (nonatomic, strong, nullable) NSURLSessionDataTask *activeFetch;
@property (nonatomic, assign) uint64_t fetchGeneration;
@property (nonatomic, strong) NSURLSession *urlSession;
@property (nonatomic, strong, nullable) dispatch_source_t refreshTimer;
@property (nonatomic, strong) dispatch_queue_t timerQueue;
@property (nonatomic, copy, nullable) NSString *resolvedAutoCity;
@property (nonatomic, copy, nullable) NSString *resolvedAutoRegion;
@property (nonatomic, assign) double resolvedAutoLat;
@property (nonatomic, assign) double resolvedAutoLon;
@property (nonatomic, assign) BOOL hasResolvedAutoCoords;
@end

@implementation DKWeatherMonitor

- (instancetype)init {
    self = [super init];
    if (self) {
        _tempUnit = DKWeatherTempUnitAuto;
        _customCity = @"";
        _timerQueue = dispatch_queue_create("com.william.cove.weather-timer", DISPATCH_QUEUE_SERIAL);
        NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        cfg.timeoutIntervalForRequest = 10.0;
        cfg.timeoutIntervalForResource = 15.0;
        cfg.requestCachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
        cfg.HTTPAdditionalHeaders = @{ @"User-Agent": @"Cove/1.0 (macOS)" };
        _urlSession = [NSURLSession sessionWithConfiguration:cfg];
    }
    return self;
}

- (void)dealloc {
    [self stop];
    [_urlSession invalidateAndCancel];
}

- (BOOL)hasInjectedTestSnapshot {
    return self.injectedSnapshot != nil;
}

#pragma mark - Apple WeatherKit & WeatherUI Parity Helpers

+ (NSString *)symbolNameForWMOCode:(NSInteger)wmoCode isDaylight:(BOOL)isDaylight {
    switch (wmoCode) {
        case 0:  return isDaylight ? @"sun.max.fill" : @"moon.stars.fill";
        case 1:  return isDaylight ? @"sun.max.fill" : @"moon.stars.fill";
        case 2:  return isDaylight ? @"cloud.sun.fill" : @"cloud.moon.fill";
        case 3:  return @"cloud.fill";
        case 45:
        case 48: return @"cloud.fog.fill";
        case 51:
        case 53:
        case 55: return @"cloud.drizzle.fill";
        case 56:
        case 57:
        case 66:
        case 67: return @"cloud.sleet.fill";
        case 61:
        case 63: return @"cloud.rain.fill";
        case 65: return @"cloud.heavyrain.fill";
        case 71:
        case 73:
        case 75:
        case 77:
        case 85:
        case 86: return @"cloud.snow.fill";
        case 80: return isDaylight ? @"cloud.sun.rain.fill" : @"cloud.moon.rain.fill";
        case 81: return @"cloud.rain.fill";
        case 82: return @"cloud.heavyrain.fill";
        case 95:
        case 96:
        case 99: return @"cloud.bolt.rain.fill";
        default: return isDaylight ? @"cloud.sun.fill" : @"cloud.moon.fill";
    }
}

+ (NSString *)conditionNameForWMOCode:(NSInteger)wmoCode {
    switch (wmoCode) {
        case 0:  return NSLocalizedString(@"Clear", nil);
        case 1:  return NSLocalizedString(@"Mostly Clear", nil);
        case 2:  return NSLocalizedString(@"Partly Cloudy", nil);
        case 3:  return NSLocalizedString(@"Cloudy", nil);
        case 45:
        case 48: return NSLocalizedString(@"Foggy", nil);
        case 51:
        case 53:
        case 55: return NSLocalizedString(@"Drizzle", nil);
        case 56:
        case 57: return NSLocalizedString(@"Freezing Drizzle", nil);
        case 61: return NSLocalizedString(@"Light Rain", nil);
        case 63: return NSLocalizedString(@"Rain", nil);
        case 65: return NSLocalizedString(@"Heavy Rain", nil);
        case 66:
        case 67: return NSLocalizedString(@"Freezing Rain", nil);
        case 71:
        case 73:
        case 75:
        case 77: return NSLocalizedString(@"Snow", nil);
        case 80:
        case 81: return NSLocalizedString(@"Showers", nil);
        case 82: return NSLocalizedString(@"Heavy Showers", nil);
        case 85:
        case 86: return NSLocalizedString(@"Snow Showers", nil);
        case 95: return NSLocalizedString(@"Thunderstorm", nil);
        case 96:
        case 99: return NSLocalizedString(@"Hail Storm", nil);
        default: return NSLocalizedString(@"Partly Cloudy", nil);
    }
}

+ (NSColor *)thermalColorForCelsius:(double)celsius {
    // Matches Apple WeatherUI continuous thermal spectrum ramp (0°C blue -> 10°C cyan -> 18°C mint -> 25°C gold -> 31°C orange -> 36°C crimson)
    typedef struct { double temp; double r; double g; double b; } Stop;
    static const Stop stops[] = {
        { -5.0, 0.25, 0.54, 0.98 },
        {  5.0, 0.29, 0.76, 0.97 },
        { 14.0, 0.36, 0.85, 0.72 },
        { 22.0, 0.95, 0.82, 0.30 },
        { 29.0, 0.97, 0.62, 0.22 },
        { 36.0, 0.94, 0.34, 0.26 },
    };
    static const size_t n = sizeof(stops) / sizeof(stops[0]);
    if (celsius <= stops[0].temp) {
        return [NSColor colorWithSRGBRed:stops[0].r green:stops[0].g blue:stops[0].b alpha:1.0];
    }
    if (celsius >= stops[n - 1].temp) {
        return [NSColor colorWithSRGBRed:stops[n - 1].r green:stops[n - 1].g blue:stops[n - 1].b alpha:1.0];
    }
    for (size_t i = 0; i + 1 < n; ++i) {
        if (celsius >= stops[i].temp && celsius <= stops[i + 1].temp) {
            double t = (celsius - stops[i].temp) / (stops[i + 1].temp - stops[i].temp);
            double r = stops[i].r + (stops[i + 1].r - stops[i].r) * t;
            double g = stops[i].g + (stops[i + 1].g - stops[i].g) * t;
            double b = stops[i].b + (stops[i + 1].b - stops[i].b) * t;
            return [NSColor colorWithSRGBRed:r green:g blue:b alpha:1.0];
        }
    }
    return [NSColor colorWithSRGBRed:0.95 green:0.82 blue:0.30 alpha:1.0];
}

+ (BOOL)usesFahrenheitForUnit:(DKWeatherTempUnit)unit locale:(nullable NSLocale *)locale {
    if (unit == DKWeatherTempUnitFahrenheit) return YES;
    if (unit == DKWeatherTempUnitCelsius) return NO;
    NSLocale *loc = locale ?: NSLocale.currentLocale;
    // Check macOS system temperature unit preference first (AppleTemperatureUnit), then locale metric system
    NSString *appleUnit = [NSUserDefaults.standardUserDefaults stringForKey:@"AppleTemperatureUnit"];
    if ([appleUnit isKindOfClass:[NSString class]]) {
        if ([appleUnit caseInsensitiveCompare:@"Fahrenheit"] == NSOrderedSame) return YES;
        if ([appleUnit caseInsensitiveCompare:@"Celsius"] == NSOrderedSame) return NO;
    }
    NSNumber *usesMetric = [loc objectForKey:NSLocaleUsesMetricSystem];
    if ([usesMetric isKindOfClass:[NSNumber class]]) {
        return !usesMetric.boolValue;
    }
    return NO;
}

+ (double)displayTemperatureFromCelsius:(double)celsius unit:(DKWeatherTempUnit)unit {
    if ([self usesFahrenheitForUnit:unit locale:nil]) {
        return celsius * 9.0 / 5.0 + 32.0;
    }
    return celsius;
}

+ (NSString *)formattedTemperatureFromCelsius:(double)celsius unit:(DKWeatherTempUnit)unit {
    double val = [self displayTemperatureFromCelsius:celsius unit:unit];
    long rounded = lround(val);
    if (rounded == 0) rounded = 0; // avoid "-0°"
    return [NSString stringWithFormat:@"%ld°", rounded];
}

+ (NSString *)unitSymbolForUnit:(DKWeatherTempUnit)unit {
    return [self usesFahrenheitForUnit:unit locale:nil] ? @"°F" : @"°C";
}

#pragma mark - Open-Meteo Forecast Parser

static NSDate * _Nullable DKParseOpenMeteoLocalDateTime(NSString *str, NSTimeZone *tz) {
    if (![str isKindOfClass:[NSString class]] || str.length < 10) return nil;
    NSDateFormatter *df = [[NSDateFormatter alloc] init];
    df.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    df.timeZone = tz ?: NSTimeZone.localTimeZone;
    df.dateFormat = (str.length >= 16) ? @"yyyy-MM-dd'T'HH:mm" : @"yyyy-MM-dd";
    return [df dateFromString:str];
}

+ (nullable DKWeatherSnapshot *)parseOpenMeteoJSON:(NSData *)jsonData
                                          cityName:(NSString *)cityName
                                        regionName:(nullable NSString *)regionName
                                          latitude:(double)latitude
                                         longitude:(double)longitude
                                   usingCustomCity:(BOOL)usingCustomCity
                                     referenceDate:(nullable NSDate *)referenceDate {
    if (jsonData.length == 0) return nil;
    NSError *err = nil;
    id rootObj = [NSJSONSerialization JSONObjectWithData:jsonData options:0 error:&err];
    if (err || ![rootObj isKindOfClass:[NSDictionary class]]) return nil;
    NSDictionary *root = (NSDictionary *)rootObj;

    NSDictionary *current = root[@"current"];
    if (![current isKindOfClass:[NSDictionary class]]) return nil;
    NSNumber *curTempNum = current[@"temperature_2m"];
    if (![curTempNum isKindOfClass:[NSNumber class]]) return nil;

    NSString *tzName = root[@"timezone"];
    NSTimeZone *tz = ([tzName isKindOfClass:[NSString class]] && tzName.length > 0)
        ? [NSTimeZone timeZoneWithName:tzName]
        : NSTimeZone.localTimeZone;
    if (!tz) tz = NSTimeZone.localTimeZone;

    NSDate *nowRef = referenceDate;
    if (!nowRef && [current[@"time"] isKindOfClass:[NSString class]]) {
        nowRef = DKParseOpenMeteoLocalDateTime(current[@"time"], tz);
    }
    if (!nowRef) nowRef = NSDate.date;

    DKWeatherSnapshot *snap = [[DKWeatherSnapshot alloc] init];
    snap.cityName = (cityName.length > 0) ? cityName : NSLocalizedString(@"Local Weather", nil);
    snap.regionName = (regionName.length > 0) ? regionName : nil;
    snap.latitude = latitude;
    snap.longitude = longitude;
    snap.usingCustomCity = usingCustomCity;
    snap.fetchedAt = NSDate.date;

    snap.currentTempC = curTempNum.doubleValue;
    snap.apparentTempC = [current[@"apparent_temperature"] isKindOfClass:[NSNumber class]]
        ? [current[@"apparent_temperature"] doubleValue] : snap.currentTempC;
    snap.humidityPercent = [current[@"relative_humidity_2m"] isKindOfClass:[NSNumber class]]
        ? MIN(100, MAX(0, [current[@"relative_humidity_2m"] integerValue])) : 0;
    snap.windSpeedKmh = [current[@"wind_speed_10m"] isKindOfClass:[NSNumber class]]
        ? MAX(0.0, [current[@"wind_speed_10m"] doubleValue]) : 0.0;
    snap.isDaylight = [current[@"is_day"] isKindOfClass:[NSNumber class]]
        ? ([current[@"is_day"] integerValue] != 0) : YES;
    snap.weatherCode = [current[@"weather_code"] isKindOfClass:[NSNumber class]]
        ? [current[@"weather_code"] integerValue] : 0;
    snap.conditionName = [self conditionNameForWMOCode:snap.weatherCode];
    snap.symbolName = [self symbolNameForWMOCode:snap.weatherCode isDaylight:snap.isDaylight];

    // Parse Hourly Entries (select current hour + next 11 hours)
    NSMutableArray<DKWeatherHourEntry *> *hourlyList = [NSMutableArray array];
    NSDictionary *hourly = root[@"hourly"];
    if ([hourly isKindOfClass:[NSDictionary class]]) {
        NSArray *times = hourly[@"time"];
        NSArray *temps = hourly[@"temperature_2m"];
        NSArray *codes = hourly[@"weather_code"];
        NSArray *pops  = hourly[@"precipitation_probability"];
        NSArray *days  = hourly[@"is_day"];
        if ([times isKindOfClass:[NSArray class]] && [temps isKindOfClass:[NSArray class]]) {
            NSDateFormatter *hf = [[NSDateFormatter alloc] init];
            hf.locale = NSLocale.currentLocale;
            hf.timeZone = tz;
            hf.dateFormat = @"HH'h'";

            // Find index closest to nowRef (not older than 55m)
            NSUInteger startIdx = 0;
            BOOL foundStart = NO;
            for (NSUInteger i = 0; i < times.count; ++i) {
                NSDate *dt = DKParseOpenMeteoLocalDateTime(times[i], tz);
                if (!dt) continue;
                if ([dt timeIntervalSinceDate:nowRef] >= -3300.0) {
                    startIdx = i;
                    foundStart = YES;
                    break;
                }
            }
            if (!foundStart) startIdx = 0;

            NSUInteger limit = MIN(times.count, startIdx + 12);
            for (NSUInteger i = startIdx; i < limit; ++i) {
                if (i >= temps.count || ![temps[i] isKindOfClass:[NSNumber class]]) continue;
                NSDate *dt = DKParseOpenMeteoLocalDateTime(times[i], tz) ?: nowRef;
                DKWeatherHourEntry *he = [[DKWeatherHourEntry alloc] init];
                he.date = dt;
                BOOL isNowSlot = (hourlyList.count == 0);
                he.hourLabel = isNowSlot ? NSLocalizedString(@"Now", nil) : ([hf stringFromDate:dt] ?: @"");
                he.temperatureC = isNowSlot ? snap.currentTempC : [temps[i] doubleValue];
                he.weatherCode = (i < codes.count && [codes[i] isKindOfClass:[NSNumber class]])
                    ? (isNowSlot ? snap.weatherCode : [codes[i] integerValue]) : snap.weatherCode;
                he.isDaylight = (i < days.count && [days[i] isKindOfClass:[NSNumber class]])
                    ? (isNowSlot ? snap.isDaylight : ([days[i] integerValue] != 0)) : snap.isDaylight;
                he.symbolName = [self symbolNameForWMOCode:he.weatherCode isDaylight:he.isDaylight];
                he.precipitationProbability = (i < pops.count && [pops[i] isKindOfClass:[NSNumber class]])
                    ? MIN(100, MAX(0, [pops[i] integerValue])) : 0;
                [hourlyList addObject:he];
            }
        }
    }
    snap.hourlyEntries = hourlyList;

    // Derive current/near-term precipitation chance from next 2 hours
    NSInteger nearPop = 0;
    for (NSUInteger i = 0; i < MIN((NSUInteger)2, hourlyList.count); ++i) {
        if (hourlyList[i].precipitationProbability > nearPop) {
            nearPop = hourlyList[i].precipitationProbability;
        }
    }
    snap.precipitationProbability = nearPop;

    // Parse Daily Entries (5 days starting today)
    NSMutableArray<DKWeatherDayEntry *> *dailyList = [NSMutableArray array];
    NSDictionary *daily = root[@"daily"];
    if ([daily isKindOfClass:[NSDictionary class]]) {
        NSArray *times = daily[@"time"];
        NSArray *codes = daily[@"weather_code"];
        NSArray *hiArr = daily[@"temperature_2m_max"];
        NSArray *loArr = daily[@"temperature_2m_min"];
        NSArray *uvArr = daily[@"uv_index_max"];
        NSArray *popArr = daily[@"precipitation_probability_max"];

        if ([times isKindOfClass:[NSArray class]] &&
            [hiArr isKindOfClass:[NSArray class]] &&
            [loArr isKindOfClass:[NSArray class]]) {
            NSDateFormatter *df = [[NSDateFormatter alloc] init];
            df.locale = NSLocale.currentLocale;
            df.timeZone = tz;
            df.dateFormat = @"EEE";

            NSUInteger count = MIN((NSUInteger)5, MIN(times.count, MIN(hiArr.count, loArr.count)));
            for (NSUInteger i = 0; i < count; ++i) {
                if (![hiArr[i] isKindOfClass:[NSNumber class]] || ![loArr[i] isKindOfClass:[NSNumber class]]) continue;
                NSDate *dt = DKParseOpenMeteoLocalDateTime(times[i], tz) ?: nowRef;
                DKWeatherDayEntry *de = [[DKWeatherDayEntry alloc] init];
                de.date = dt;
                de.isToday = (i == 0);
                if (i == 0) {
                    de.dayLabel = NSLocalizedString(@"Today", nil);
                } else {
                    NSString *w = [df stringFromDate:dt] ?: @"";
                    if (w.length > 0) {
                        w = [[[w substringToIndex:1] capitalizedStringWithLocale:NSLocale.currentLocale]
                             stringByAppendingString:[w substringFromIndex:1]];
                    }
                    de.dayLabel = w;
                }
                de.weatherCode = (i < codes.count && [codes[i] isKindOfClass:[NSNumber class]])
                    ? [codes[i] integerValue] : snap.weatherCode;
                de.symbolName = [self symbolNameForWMOCode:de.weatherCode isDaylight:YES];
                de.highTempC = [hiArr[i] doubleValue];
                de.lowTempC = [loArr[i] doubleValue];
                de.precipitationProbability = (i < popArr.count && [popArr[i] isKindOfClass:[NSNumber class]])
                    ? MIN(100, MAX(0, [popArr[i] integerValue])) : 0;
                de.uvIndexMax = (i < uvArr.count && [uvArr[i] isKindOfClass:[NSNumber class]])
                    ? MAX(0.0, [uvArr[i] doubleValue]) : 0.0;
                [dailyList addObject:de];
            }
        }
    }
    snap.dailyEntries = dailyList;

    if (dailyList.count > 0) {
        snap.highTempC = dailyList.firstObject.highTempC;
        snap.lowTempC = dailyList.firstObject.lowTempC;
        snap.uvIndex = dailyList.firstObject.uvIndexMax;
    } else {
        snap.highTempC = snap.currentTempC + 2.0;
        snap.lowTempC = snap.currentTempC - 4.0;
        snap.uvIndex = snap.isDaylight ? 5.0 : 0.0;
    }

    return snap;
}

#pragma mark - Sample Preview Snapshot (Settings & Visual Tests)

+ (DKWeatherSnapshot *)samplePreviewSnapshot {
    NSDate *now = NSDate.date;
    DKWeatherSnapshot *s = [[DKWeatherSnapshot alloc] init];
    s.cityName = @"Ho Chi Minh City";
    s.regionName = @"Vietnam";
    s.latitude = 10.8231;
    s.longitude = 106.6297;
    s.currentTempC = 30.0;
    s.apparentTempC = 33.0;
    s.highTempC = 33.0;
    s.lowTempC = 25.0;
    s.weatherCode = 2;
    s.conditionName = [self conditionNameForWMOCode:2];
    s.symbolName = [self symbolNameForWMOCode:2 isDaylight:YES];
    s.isDaylight = YES;
    s.precipitationProbability = 20;
    s.uvIndex = 7.0;
    s.humidityPercent = 66;
    s.windSpeedKmh = 13.0;
    s.fetchedAt = now;
    s.sampleData = YES;

    NSArray<NSDictionary *> *hourSpecs = @[
        @{ @"l": @"Now", @"t": @30.0, @"w": @2,  @"p": @15, @"d": @YES },
        @{ @"l": @"15h", @"t": @32.0, @"w": @1,  @"p": @10, @"d": @YES },
        @{ @"l": @"16h", @"t": @31.0, @"w": @80, @"p": @45, @"d": @YES },
        @{ @"l": @"17h", @"t": @29.0, @"w": @61, @"p": @60, @"d": @YES },
        @{ @"l": @"18h", @"t": @27.0, @"w": @2,  @"p": @20, @"d": @NO  },
    ];
    NSMutableArray<DKWeatherHourEntry *> *hrs = [NSMutableArray arrayWithCapacity:hourSpecs.count];
    for (NSUInteger i = 0; i < hourSpecs.count; ++i) {
        NSDictionary *sp = hourSpecs[i];
        DKWeatherHourEntry *h = [[DKWeatherHourEntry alloc] init];
        h.date = [now dateByAddingTimeInterval:(NSTimeInterval)i * 3600.0];
        h.hourLabel = sp[@"l"];
        h.temperatureC = [sp[@"t"] doubleValue];
        h.weatherCode = [sp[@"w"] integerValue];
        h.isDaylight = [sp[@"d"] boolValue];
        h.symbolName = [self symbolNameForWMOCode:h.weatherCode isDaylight:h.isDaylight];
        h.precipitationProbability = [sp[@"p"] integerValue];
        [hrs addObject:h];
    }
    s.hourlyEntries = hrs;

    NSArray<NSDictionary *> *daySpecs = @[
        @{ @"l": @"Today", @"lo": @25.0, @"hi": @33.0, @"w": @2,  @"p": @20, @"uv": @7.0, @"td": @YES },
        @{ @"l": @"Tue",   @"lo": @24.0, @"hi": @32.0, @"w": @80, @"p": @55, @"uv": @6.0, @"td": @NO  },
        @{ @"l": @"Wed",   @"lo": @23.0, @"hi": @30.0, @"w": @63, @"p": @75, @"uv": @5.0, @"td": @NO  },
        @{ @"l": @"Thu",   @"lo": @24.0, @"hi": @33.0, @"w": @1,  @"p": @10, @"uv": @8.0, @"td": @NO  },
        @{ @"l": @"Fri",   @"lo": @25.0, @"hi": @34.0, @"w": @0,  @"p": @5,  @"uv": @9.0, @"td": @NO  },
    ];
    NSMutableArray<DKWeatherDayEntry *> *days = [NSMutableArray arrayWithCapacity:daySpecs.count];
    for (NSUInteger i = 0; i < daySpecs.count; ++i) {
        NSDictionary *sp = daySpecs[i];
        DKWeatherDayEntry *d = [[DKWeatherDayEntry alloc] init];
        d.date = [now dateByAddingTimeInterval:(NSTimeInterval)i * 86400.0];
        d.dayLabel = sp[@"l"];
        d.lowTempC = [sp[@"lo"] doubleValue];
        d.highTempC = [sp[@"hi"] doubleValue];
        d.weatherCode = [sp[@"w"] integerValue];
        d.symbolName = [self symbolNameForWMOCode:d.weatherCode isDaylight:YES];
        d.precipitationProbability = [sp[@"p"] integerValue];
        d.uvIndexMax = [sp[@"uv"] doubleValue];
        d.isToday = [sp[@"td"] boolValue];
        [days addObject:d];
    }
    s.dailyEntries = days;
    return s;
}

#pragma mark - Location Permission & Native App Deep-Link

+ (BOOL)hasLocationAccess {
    CLAuthorizationStatus st = [DKWeatherLocationRequester sharedRequester].manager.authorizationStatus;
    return (st == kCLAuthorizationStatusAuthorizedAlways);
}

+ (BOOL)isLocationAccessDenied {
    CLAuthorizationStatus st = [DKWeatherLocationRequester sharedRequester].manager.authorizationStatus;
    return (st == kCLAuthorizationStatusDenied || st == kCLAuthorizationStatusRestricted);
}

+ (void)requestLocationAccessWithCompletion:(nullable void (^)(BOOL granted))completion {
    if ([self hasLocationAccess]) {
        if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(YES); });
        return;
    }
    if ([self isLocationAccessDenied]) {
        NSURL *u = [NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices"];
        if (u) [NSWorkspace.sharedWorkspace openURL:u];
        if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(NO); });
        return;
    }
    DKWeatherLocationRequester *req = [DKWeatherLocationRequester sharedRequester];
    req.pendingCompletion = completion;
    [req.manager requestWhenInUseAuthorization];
}

+ (void)openWeatherApplication {
    NSURL *appURL = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:@"com.apple.weather"];
    if (!appURL) {
        appURL = [NSURL fileURLWithPath:@"/System/Applications/Weather.app"];
    }
    if (appURL && [NSFileManager.defaultManager fileExistsAtPath:appURL.path]) {
        NSWorkspaceOpenConfiguration *cfg = [NSWorkspaceOpenConfiguration configuration];
        cfg.activates = YES;
        [NSWorkspace.sharedWorkspace openApplicationAtURL:appURL configuration:cfg completionHandler:nil];
        return;
    }
    NSURL *deep = [NSURL URLWithString:@"weather://"];
    if (deep) {
        [NSWorkspace.sharedWorkspace openURL:deep];
    }
}

#pragma mark - Open-Meteo City Search

+ (void)searchCitiesMatchingQuery:(NSString *)query
                       completion:(void (^)(NSArray<DKWeatherCityResult *> *results))completion {
    if (!completion) return;
    NSString *trimmed = [query stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (trimmed.length < 2) {
        dispatch_async(dispatch_get_main_queue(), ^{ completion(@[]); });
        return;
    }
    NSURLComponents *comps = [NSURLComponents componentsWithString:@"https://geocoding-api.open-meteo.com/v1/search"];
    comps.queryItems = @[
        [NSURLQueryItem queryItemWithName:@"name" value:trimmed],
        [NSURLQueryItem queryItemWithName:@"count" value:@"6"],
        [NSURLQueryItem queryItemWithName:@"language" value:@"en"],
        [NSURLQueryItem queryItemWithName:@"format" value:@"json"],
    ];
    NSURL *url = comps.URL;
    if (!url) {
        dispatch_async(dispatch_get_main_queue(), ^{ completion(@[]); });
        return;
    }

    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    cfg.timeoutIntervalForRequest = 8.0;
    NSURLSession *sess = [NSURLSession sessionWithConfiguration:cfg];
    NSURLSessionDataTask *task = [sess dataTaskWithURL:url completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable resp, NSError * _Nullable err) {
        (void)resp;
        [sess finishTasksAndInvalidate];
        NSMutableArray<DKWeatherCityResult *> *out = [NSMutableArray array];
        if (!err && data.length > 0) {
            id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            NSArray *arr = [obj isKindOfClass:[NSDictionary class]] ? obj[@"results"] : nil;
            if ([arr isKindOfClass:[NSArray class]]) {
                for (id item in arr) {
                    if (![item isKindOfClass:[NSDictionary class]]) continue;
                    NSString *name = item[@"name"];
                    NSNumber *lat = item[@"latitude"];
                    NSNumber *lon = item[@"longitude"];
                    if (![name isKindOfClass:[NSString class]] || ![lat isKindOfClass:[NSNumber class]] || ![lon isKindOfClass:[NSNumber class]]) continue;
                    DKWeatherCityResult *r = [[DKWeatherCityResult alloc] init];
                    r.name = name;
                    r.admin1 = [item[@"admin1"] isKindOfClass:[NSString class]] ? item[@"admin1"] : nil;
                    r.country = [item[@"country"] isKindOfClass:[NSString class]] ? item[@"country"] : nil;
                    r.latitude = lat.doubleValue;
                    r.longitude = lon.doubleValue;
                    NSMutableArray<NSString *> *parts = [NSMutableArray arrayWithObject:name];
                    if (r.admin1.length > 0 && ![r.admin1 isEqualToString:name]) [parts addObject:r.admin1];
                    if (r.country.length > 0) [parts addObject:r.country];
                    r.displayLabel = [parts componentsJoinedByString:@", "];
                    [out addObject:r];
                }
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(out);
        });
    }];
    [task resume];
}

#pragma mark - Lifecycle & Polling

- (void)start {
    if (self.started) return;
    self.started = YES;

    // Instant 0ms restore from cached snapshot on launch (if matching current city mode)
    if (!self.injectedSnapshot && !self.liveSnapshot) {
        NSDictionary *cached = [NSUserDefaults.standardUserDefaults dictionaryForKey:kDKWeatherCacheDefaultsKey];
        DKWeatherSnapshot *restored = DKWeatherDeserializeSnapshot(cached);
        if (restored) {
            BOOL wantCustom = (self.customCity.length > 0);
            BOOL matchesMode = (wantCustom == restored.usingCustomCity) &&
                               (!wantCustom || [restored.cityName isEqualToString:self.customCity]);
            if (matchesMode) {
                self.liveSnapshot = restored;
                self.currentSnapshot = restored;
                [self notifyDelegate];
            }
        }
    }

    [self startRefreshTimer];
    [self refreshNow];
}

- (void)stop {
    self.started = NO;
    self.fetchGeneration++;
    [self.activeFetch cancel];
    self.activeFetch = nil;
    self.fetching = NO;
    [self stopRefreshTimer];
}

- (void)setPaused:(BOOL)paused {
    if (_paused == paused) return;
    _paused = paused;
    if (paused) {
        [self stopRefreshTimer];
    } else if (self.started) {
        [self startRefreshTimer];
    }
}

- (void)startRefreshTimer {
    [self stopRefreshTimer];
    if (self.paused) return;
    dispatch_source_t t = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, self.timerQueue);
    uint64_t intervalNs = (uint64_t)(kDKWeatherRefreshIntervalSec * (double)NSEC_PER_SEC);
    uint64_t leewayNs = (uint64_t)(180.0 * (double)NSEC_PER_SEC);
    dispatch_source_set_timer(t, dispatch_time(DISPATCH_TIME_NOW, (int64_t)intervalNs), intervalNs, leewayNs);
    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(t, ^{
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (!s || !s.started || s.paused) return;
            [s refreshNow];
        });
    });
    self.refreshTimer = t;
    dispatch_resume(t);
}

- (void)stopRefreshTimer {
    if (self.refreshTimer) {
        dispatch_source_cancel(self.refreshTimer);
        self.refreshTimer = nil;
    }
}

- (void)recoverAfterSystemWake {
    if (!self.started) return;
    self.paused = NO;
    if (!self.liveSnapshot || !self.liveSnapshot.fetchedAt ||
        fabs(self.liveSnapshot.fetchedAt.timeIntervalSinceNow) >= kDKWeatherWakeStaleSec) {
        [self refreshNow];
    }
}

- (void)applyCustomCity:(NSString *)city latitude:(double)latitude longitude:(double)longitude {
    NSString *clean = [city stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
    BOOL changed = ![self.customCity isEqualToString:clean] ||
                   fabs(self.customLatitude - latitude) > 1e-4 ||
                   fabs(self.customLongitude - longitude) > 1e-4;
    self.customCity = clean;
    self.customLatitude = latitude;
    self.customLongitude = longitude;
    if (changed) {
        self.hasResolvedAutoCoords = NO;
        if (self.started) {
            [self refreshNow];
        }
    }
}

- (void)injectTestSnapshot:(nullable DKWeatherSnapshot *)snapshot {
    self.injectedSnapshot = [snapshot copy];
    self.currentSnapshot = self.injectedSnapshot ?: self.liveSnapshot;
    [self notifyDelegate];
}

- (void)notifyDelegate {
    id<DKWeatherMonitorDelegate> del = self.delegate;
    DKWeatherSnapshot *snap = self.currentSnapshot;
    if (!del) return;
    if (NSThread.isMainThread) {
        [del weatherMonitor:self didUpdateSnapshot:snap];
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            [del weatherMonitor:self didUpdateSnapshot:snap];
        });
    }
}

#pragma mark - Fetch Pipeline (Custom City -> CoreLocation -> IP Geolocation -> Open-Meteo)

- (void)refreshNow {
    if (self.injectedSnapshot) {
        self.currentSnapshot = self.injectedSnapshot;
        [self notifyDelegate];
        return;
    }
    if (!self.started || self.paused) return;

    uint64_t gen = ++self.fetchGeneration;
    [self.activeFetch cancel];
    self.activeFetch = nil;
    self.fetching = YES;

    if (self.customCity.length > 0 && (fabs(self.customLatitude) > 1e-5 || fabs(self.customLongitude) > 1e-5)) {
        [self fetchOpenMeteoForLatitude:self.customLatitude
                              longitude:self.customLongitude
                               cityName:self.customCity
                             regionName:nil
                        usingCustomCity:YES
                             generation:gen];
        return;
    }

    // Automatic location: prefer already-authorized CoreLocation (never prompting), else IP geolocation
    if ([DKWeatherMonitor hasLocationAccess]) {
        __weak typeof(self) weakSelf = self;
        [[DKWeatherLocationRequester sharedRequester] requestOneShotLocationWithCompletion:^(CLLocation * _Nullable loc) {
            __strong typeof(weakSelf) s = weakSelf;
            if (!s || s.fetchGeneration != gen) return;
            if (loc) {
                [s reverseGeocodeAndFetchForLatitude:loc.coordinate.latitude
                                           longitude:loc.coordinate.longitude
                                          generation:gen];
            } else {
                [s resolveIPGeolocationAndFetchWithGeneration:gen];
            }
        }];
    } else {
        [self resolveIPGeolocationAndFetchWithGeneration:gen];
    }
}

- (void)reverseGeocodeAndFetchForLatitude:(double)lat longitude:(double)lon generation:(uint64_t)gen {
    NSURLComponents *comps = [NSURLComponents componentsWithString:@"https://api.bigdatacloud.net/data/reverse-geocode-client"];
    comps.queryItems = @[
        [NSURLQueryItem queryItemWithName:@"latitude" value:[NSString stringWithFormat:@"%.4f", lat]],
        [NSURLQueryItem queryItemWithName:@"longitude" value:[NSString stringWithFormat:@"%.4f", lon]],
        [NSURLQueryItem queryItemWithName:@"localityLanguage" value:@"en"],
    ];
    NSURL *url = comps.URL;
    if (!url) {
        [self fetchOpenMeteoForLatitude:lat longitude:lon cityName:NSLocalizedString(@"Local Weather", nil) regionName:nil usingCustomCity:NO generation:gen];
        return;
    }
    __weak typeof(self) weakSelf = self;
    NSURLSessionDataTask *task = [self.urlSession dataTaskWithURL:url completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable resp, NSError * _Nullable err) {
        (void)resp;
        NSString *city = nil;
        NSString *region = nil;
        if (!err && data.length > 0) {
            id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if ([obj isKindOfClass:[NSDictionary class]]) {
                NSString *c = obj[@"city"];
                NSString *loc = obj[@"locality"];
                NSString *sub = obj[@"principalSubdivision"];
                city = ([c isKindOfClass:[NSString class]] && c.length > 0) ? c :
                       (([loc isKindOfClass:[NSString class]] && loc.length > 0) ? loc : sub);
                region = ([sub isKindOfClass:[NSString class]] && sub.length > 0 && ![sub isEqualToString:city]) ? sub : obj[@"countryName"];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (!s || s.fetchGeneration != gen) return;
            NSString *finalCity = (city.length > 0) ? city : (s.resolvedAutoCity.length > 0 ? s.resolvedAutoCity : NSLocalizedString(@"Current Location", nil));
            s.resolvedAutoCity = finalCity;
            s.resolvedAutoRegion = region;
            s.resolvedAutoLat = lat;
            s.resolvedAutoLon = lon;
            s.hasResolvedAutoCoords = YES;
            [s fetchOpenMeteoForLatitude:lat longitude:lon cityName:finalCity regionName:region usingCustomCity:NO generation:gen];
        });
    }];
    self.activeFetch = task;
    [task resume];
}

- (void)resolveIPGeolocationAndFetchWithGeneration:(uint64_t)gen {
    NSURL *url = [NSURL URLWithString:@"https://get.geojs.io/v1/ip/geo.json"];
    __weak typeof(self) weakSelf = self;
    NSURLSessionDataTask *task = [self.urlSession dataTaskWithURL:url completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable resp, NSError * _Nullable err) {
        (void)resp;
        BOOL ok = NO;
        double lat = 0.0, lon = 0.0;
        NSString *city = nil;
        NSString *region = nil;
        if (!err && data.length > 0) {
            id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if ([obj isKindOfClass:[NSDictionary class]]) {
                id latV = obj[@"latitude"];
                id lonV = obj[@"longitude"];
                if (([latV isKindOfClass:[NSString class]] || [latV isKindOfClass:[NSNumber class]]) &&
                    ([lonV isKindOfClass:[NSString class]] || [lonV isKindOfClass:[NSNumber class]])) {
                    lat = [latV doubleValue];
                    lon = [lonV doubleValue];
                    if (isfinite(lat) && isfinite(lon) && (fabs(lat) > 1e-4 || fabs(lon) > 1e-4)) {
                        ok = YES;
                        city = [obj[@"city"] isKindOfClass:[NSString class]] ? obj[@"city"] : nil;
                        region = [obj[@"region"] isKindOfClass:[NSString class]] ? obj[@"region"] :
                                 ([obj[@"country"] isKindOfClass:[NSString class]] ? obj[@"country"] : nil);
                    }
                }
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (!s || s.fetchGeneration != gen) return;
            if (ok) {
                s.resolvedAutoCity = city.length > 0 ? city : NSLocalizedString(@"Local Weather", nil);
                s.resolvedAutoRegion = region;
                s.resolvedAutoLat = lat;
                s.resolvedAutoLon = lon;
                s.hasResolvedAutoCoords = YES;
                [s fetchOpenMeteoForLatitude:lat longitude:lon cityName:s.resolvedAutoCity regionName:region usingCustomCity:NO generation:gen];
            } else {
                [s resolveFallbackIPWhoIsWithGeneration:gen];
            }
        });
    }];
    self.activeFetch = task;
    [task resume];
}

- (void)resolveFallbackIPWhoIsWithGeneration:(uint64_t)gen {
    NSURL *url = [NSURL URLWithString:@"https://ipwho.is/"];
    __weak typeof(self) weakSelf = self;
    NSURLSessionDataTask *task = [self.urlSession dataTaskWithURL:url completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable resp, NSError * _Nullable err) {
        (void)resp;
        BOOL ok = NO;
        double lat = 0.0, lon = 0.0;
        NSString *city = nil;
        NSString *region = nil;
        if (!err && data.length > 0) {
            id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if ([obj isKindOfClass:[NSDictionary class]] && [obj[@"success"] boolValue]) {
                NSNumber *latV = obj[@"latitude"];
                NSNumber *lonV = obj[@"longitude"];
                if ([latV isKindOfClass:[NSNumber class]] && [lonV isKindOfClass:[NSNumber class]]) {
                    lat = latV.doubleValue;
                    lon = lonV.doubleValue;
                    ok = YES;
                    city = [obj[@"city"] isKindOfClass:[NSString class]] ? obj[@"city"] : nil;
                    region = [obj[@"country"] isKindOfClass:[NSString class]] ? obj[@"country"] : nil;
                }
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (!s || s.fetchGeneration != gen) return;
            if (ok) {
                s.resolvedAutoCity = city.length > 0 ? city : NSLocalizedString(@"Local Weather", nil);
                s.resolvedAutoRegion = region;
                s.resolvedAutoLat = lat;
                s.resolvedAutoLon = lon;
                s.hasResolvedAutoCoords = YES;
                [s fetchOpenMeteoForLatitude:lat longitude:lon cityName:s.resolvedAutoCity regionName:region usingCustomCity:NO generation:gen];
            } else if (s.hasResolvedAutoCoords) {
                [s fetchOpenMeteoForLatitude:s.resolvedAutoLat longitude:s.resolvedAutoLon cityName:(s.resolvedAutoCity ?: @"Local Weather") regionName:s.resolvedAutoRegion usingCustomCity:NO generation:gen];
            } else {
                s.fetching = NO;
            }
        });
    }];
    self.activeFetch = task;
    [task resume];
}

- (void)fetchOpenMeteoForLatitude:(double)lat
                        longitude:(double)lon
                         cityName:(NSString *)cityName
                       regionName:(nullable NSString *)regionName
                  usingCustomCity:(BOOL)usingCustomCity
                       generation:(uint64_t)gen {
    NSURLComponents *comps = [NSURLComponents componentsWithString:@"https://api.open-meteo.com/v1/forecast"];
    comps.queryItems = @[
        [NSURLQueryItem queryItemWithName:@"latitude" value:[NSString stringWithFormat:@"%.4f", lat]],
        [NSURLQueryItem queryItemWithName:@"longitude" value:[NSString stringWithFormat:@"%.4f", lon]],
        [NSURLQueryItem queryItemWithName:@"current" value:@"temperature_2m,apparent_temperature,relative_humidity_2m,is_day,weather_code,wind_speed_10m"],
        [NSURLQueryItem queryItemWithName:@"hourly" value:@"temperature_2m,weather_code,precipitation_probability,is_day"],
        [NSURLQueryItem queryItemWithName:@"daily" value:@"weather_code,temperature_2m_max,temperature_2m_min,uv_index_max,precipitation_probability_max"],
        [NSURLQueryItem queryItemWithName:@"forecast_days" value:@"6"],
        [NSURLQueryItem queryItemWithName:@"timezone" value:@"auto"],
    ];
    NSURL *url = comps.URL;
    if (!url) {
        self.fetching = NO;
        return;
    }

    __weak typeof(self) weakSelf = self;
    NSURLSessionDataTask *task = [self.urlSession dataTaskWithURL:url completionHandler:^(NSData * _Nullable data, NSURLResponse * _Nullable resp, NSError * _Nullable err) {
        (void)resp;
        DKWeatherSnapshot *parsed = nil;
        if (!err && data.length > 0) {
            parsed = [DKWeatherMonitor parseOpenMeteoJSON:data
                                                 cityName:cityName
                                               regionName:regionName
                                                 latitude:lat
                                                longitude:lon
                                          usingCustomCity:usingCustomCity
                                            referenceDate:nil];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) s = weakSelf;
            if (!s || s.fetchGeneration != gen) return;
            s.fetching = NO;
            if (!parsed) return;
            s.liveSnapshot = parsed;
            if (!s.injectedSnapshot) {
                s.currentSnapshot = parsed;
                NSDictionary *serialized = DKWeatherSerializeSnapshot(parsed);
                if (serialized.count > 0) {
                    [NSUserDefaults.standardUserDefaults setObject:serialized forKey:kDKWeatherCacheDefaultsKey];
                }
                [s notifyDelegate];
            }
        });
    }];
    self.activeFetch = task;
    [task resume];
}

@end
