#import <AppKit/AppKit.h>
#import "DKTypes.h"

NS_ASSUME_NONNULL_BEGIN

@interface DKWeatherHourEntry : NSObject <NSCopying>
@property (nonatomic, strong) NSDate *date;
@property (nonatomic, copy) NSString *hourLabel;
@property (nonatomic, assign) double temperatureC;
@property (nonatomic, assign) NSInteger weatherCode;
@property (nonatomic, copy) NSString *symbolName;
@property (nonatomic, assign) NSInteger precipitationProbability; // 0..100
@property (nonatomic, assign) BOOL isDaylight;
@end

@interface DKWeatherDayEntry : NSObject <NSCopying>
@property (nonatomic, strong) NSDate *date;
@property (nonatomic, copy) NSString *dayLabel;
@property (nonatomic, assign) NSInteger weatherCode;
@property (nonatomic, copy) NSString *symbolName;
@property (nonatomic, assign) double lowTempC;
@property (nonatomic, assign) double highTempC;
@property (nonatomic, assign) NSInteger precipitationProbability; // 0..100
@property (nonatomic, assign) double uvIndexMax;
@property (nonatomic, assign) BOOL isToday;
@end

@interface DKWeatherCityResult : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy, nullable) NSString *admin1;
@property (nonatomic, copy, nullable) NSString *country;
@property (nonatomic, copy) NSString *displayLabel;
@property (nonatomic, assign) double latitude;
@property (nonatomic, assign) double longitude;
@end

@interface DKWeatherSnapshot : NSObject <NSCopying>
@property (nonatomic, copy) NSString *cityName;
@property (nonatomic, copy, nullable) NSString *regionName;
@property (nonatomic, assign) double latitude;
@property (nonatomic, assign) double longitude;
@property (nonatomic, assign) double currentTempC;
@property (nonatomic, assign) double apparentTempC;
@property (nonatomic, assign) double highTempC;
@property (nonatomic, assign) double lowTempC;
@property (nonatomic, assign) NSInteger weatherCode;
@property (nonatomic, copy) NSString *conditionName;
@property (nonatomic, copy) NSString *symbolName;
@property (nonatomic, assign) BOOL isDaylight;
@property (nonatomic, assign) NSInteger precipitationProbability; // 0..100 (current/next-hour max)
@property (nonatomic, assign) double uvIndex;
@property (nonatomic, assign) NSInteger humidityPercent;          // 0..100
@property (nonatomic, assign) double windSpeedKmh;
@property (nonatomic, strong) NSDate *fetchedAt;
@property (nonatomic, copy) NSArray<DKWeatherHourEntry *> *hourlyEntries;
@property (nonatomic, copy) NSArray<DKWeatherDayEntry *> *dailyEntries;
@property (nonatomic, assign) BOOL usingCustomCity;
@property (nonatomic, assign) BOOL sampleData;
@property (nonatomic, copy, nullable) NSString *sourceName;
@end

@class DKWeatherMonitor;

@protocol DKWeatherMonitorDelegate <NSObject>
- (void)weatherMonitor:(DKWeatherMonitor *)monitor didUpdateSnapshot:(nullable DKWeatherSnapshot *)snapshot;
@end

// Privacy-first Weather engine mirroring Apple Weather.app / WeatherKit semantics,
// WMO->SF Symbol mapping, and WeatherUI continuous thermal spectrum ramp.
// - Location: Apple CoreLocation (coarse kCLLocationAccuracyKilometer) + Apple CLGeocoder ONLY
//   (zero third-party IP geolocation or third-party reverse geocoding APIs!).
// - City Search: Apple MapKit (MKLocalSearch) ONLY.
// - Forecast: Native Apple WeatherKit (WeatherService.shared) whenever signed with the
//   com.apple.developer.weatherkit entitlement, with coarse 0.01-deg (~1.1 km) Open-Meteo fallback.
@interface DKWeatherMonitor : NSObject

@property (nonatomic, weak, nullable) id<DKWeatherMonitorDelegate> delegate;
@property (nonatomic, strong, readonly, nullable) DKWeatherSnapshot *currentSnapshot;
@property (nonatomic, assign) DKWeatherTempUnit tempUnit;
@property (nonatomic, copy) NSString *customCity;
@property (nonatomic, assign) double customLatitude;
@property (nonatomic, assign) double customLongitude;
@property (nonatomic, assign, getter=isPaused) BOOL paused;
@property (nonatomic, readonly) BOOL hasInjectedTestSnapshot;
@property (nonatomic, readonly, getter=isFetching) BOOL fetching;
@property (nonatomic, readonly) BOOL locationAuthorizationRequired;

- (void)start;
- (void)stop;
- (void)refreshNow;
- (void)recoverAfterSystemWake;
- (void)applyCustomCity:(NSString *)city latitude:(double)latitude longitude:(double)longitude;
- (void)injectTestSnapshot:(nullable DKWeatherSnapshot *)snapshot;

// WeatherKit / WeatherUI parity helpers (unit-testable)
+ (NSString *)symbolNameForWMOCode:(NSInteger)wmoCode isDaylight:(BOOL)isDaylight;
+ (NSString *)conditionNameForWMOCode:(NSInteger)wmoCode;
+ (NSColor *)thermalColorForCelsius:(double)celsius;
+ (BOOL)usesFahrenheitForUnit:(DKWeatherTempUnit)unit locale:(nullable NSLocale *)locale;
+ (double)displayTemperatureFromCelsius:(double)celsius unit:(DKWeatherTempUnit)unit;
+ (NSString *)formattedTemperatureFromCelsius:(double)celsius unit:(DKWeatherTempUnit)unit;
+ (NSString *)unitSymbolForUnit:(DKWeatherTempUnit)unit;

+ (nullable DKWeatherSnapshot *)parseOpenMeteoJSON:(NSData *)jsonData
                                          cityName:(NSString *)cityName
                                        regionName:(nullable NSString *)regionName
                                          latitude:(double)latitude
                                         longitude:(double)longitude
                                   usingCustomCity:(BOOL)usingCustomCity
                                     referenceDate:(nullable NSDate *)referenceDate;

+ (DKWeatherSnapshot *)samplePreviewSnapshot;

// Location permission & privacy helpers (zero IP geolocation ever)
+ (BOOL)hasLocationAccess;
+ (BOOL)isLocationAccessDenied;
+ (void)requestLocationAccessWithCompletion:(nullable void (^)(BOOL granted))completion;
+ (BOOL)isAppleWeatherKitEntitled;
+ (double)quantizeCoordinateForPrivacy:(double)coordinate;

// Native Apple MapKit city search (MKLocalSearch — matching Weather.app)
+ (void)searchCitiesMatchingQuery:(NSString *)query
                       completion:(void (^)(NSArray<DKWeatherCityResult *> *results))completion;

// Deep-link into native /System/Applications/Weather.app (weather://)
+ (void)openWeatherApplication;

@end

NS_ASSUME_NONNULL_END
