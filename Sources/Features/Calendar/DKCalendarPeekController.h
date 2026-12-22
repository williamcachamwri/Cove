#import <AppKit/AppKit.h>
#import "DKTypes.h"
#import "DKTile.h"
#import "DKGlassFloorView.h"

NS_ASSUME_NONNULL_BEGIN

@interface DKCalendarEventSummary : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, strong) NSDate *startDate;
@property (nonatomic, strong) NSDate *endDate;
@property (nonatomic, assign, getter=isAllDay) BOOL allDay;
@property (nonatomic, strong, nullable) NSColor *calendarColor;
@property (nonatomic, strong, nullable) NSURL *meetingURL;
@property (nonatomic, copy, nullable) NSString *eventIdentifier;
@end

@interface DKCalendarMonthCell : NSObject
@property (nonatomic, strong) NSDate *date;
@property (nonatomic, assign) NSInteger day;
@property (nonatomic, assign) NSInteger month;
@property (nonatomic, assign) NSInteger year;
@property (nonatomic, assign) BOOL inDisplayedMonth;
@property (nonatomic, assign) BOOL isToday;
@property (nonatomic, assign) BOOL isSelected;
@end

// Floating Liquid Glass Calendar Quick-Peek popover anchored above Cove's Calendar icon.
// Uses the exact same NSGlassEffectView (DKGlassStyleLiquidSquircle) refraction material as
// Cove's App Group Glass Grid, with a quiet editorial 2-zone layout (Mini Month + Day Agenda).
@interface DKCalendarPeekController : NSObject

@property (nonatomic, readonly, getter=isVisible) BOOL visible;
@property (nonatomic, weak, readonly, nullable) DKTile *activeTile;
@property (nonatomic, readonly) BOOL pointerInsidePanel;
@property (nonatomic, readonly) NSRect panelFrame;
@property (nonatomic, readonly) BOOL usesNativeGlassEffectView;
@property (nonatomic, readonly) DKGlassStyle glassStyle;
@property (nonatomic, readonly) NSInteger displayedYear;
@property (nonatomic, readonly) NSInteger displayedMonth;
@property (nonatomic, strong, readonly, nullable) NSDate *selectedDate;
@property (nonatomic, assign) BOOL showCountdown;
@property (nonatomic, assign) BOOL showLunarDate;
@property (nonatomic, assign) BOOL privacyShieldActive;
@property (nonatomic, copy, readonly) NSArray<DKCalendarEventSummary *> *todayEvents;
@property (nonatomic, readonly) BOOL hasInjectedTestEvents;

@property (nonatomic, copy, nullable) void (^onVisibilityChanged)(BOOL visible);
@property (nonatomic, copy, nullable) void (^onPointerEntered)(void);
@property (nonatomic, copy, nullable) void (^onPointerExited)(void);
@property (nonatomic, copy, nullable) void (^onTodayEventsUpdated)(NSArray<DKCalendarEventSummary *> *events);

// Present live Calendar Quick-Peek (reads EventKit passively if already authorized; never prompts unprompted).
- (void)showForTile:(nullable DKTile *)tile
   anchorScreenRect:(NSRect)tileScreenRect
        orientation:(DKOrientation)orientation
             screen:(NSScreen *)screen;

// Deterministic presenter for tests & inspection (when mockEvents != nil, skips EventKit completely).
- (void)showForTile:(nullable DKTile *)tile
   anchorScreenRect:(NSRect)tileScreenRect
        orientation:(DKOrientation)orientation
             screen:(NSScreen *)screen
      referenceDate:(NSDate *)referenceDate
         mockEvents:(nullable NSArray<DKCalendarEventSummary *> *)mockEvents;

- (void)stepMonthBy:(NSInteger)delta;
- (void)selectDate:(NSDate *)date;
- (void)jumpToToday;
- (BOOL)containsOrBridgesScreenPoint:(NSPoint)screenPt;
- (void)dismissAnimated:(BOOL)animated;
- (void)dismiss;
- (void)openEventItem:(DKCalendarEventSummary *)item;
- (void)openCalendarApplication;

// Shared live EventKit permission & today's events feed (used by Settings, Onboarding, and Inline Dock Pill)
+ (BOOL)hasCalendarAccess;
+ (BOOL)isCalendarAccessDenied;
+ (void)requestCalendarAccessWithCompletion:(nullable void (^)(BOOL granted))completion;
+ (NSArray<DKCalendarEventSummary *> *)samplePreviewEventsForDate:(NSDate *)referenceDate;

- (void)startInlineMonitoring;
- (void)stopInlineMonitoring;
- (void)refreshTodayEventsNow;
- (void)injectTestTodayEvents:(nullable NSArray<DKCalendarEventSummary *> *)events;

// Pure unit-testable calendar helpers.
+ (NSArray<DKCalendarMonthCell *> *)monthGridForYear:(NSInteger)year
                                               month:(NSInteger)month
                                        firstWeekday:(NSUInteger)firstWeekday
                                               today:(NSDate *)today
                                        selectedDate:(NSDate *)selectedDate;

+ (nullable NSString *)lunarDateStringForDate:(NSDate *)date locale:(NSLocale *)locale;
+ (nullable NSString *)lunarDateStringForDate:(NSDate *)date
                                       locale:(NSLocale *)locale
                                 forceDisplay:(BOOL)forceDisplay;

+ (nullable NSString *)countdownStringFromDate:(NSDate *)now
                                  toEventStart:(NSDate *)start
                                      eventEnd:(NSDate *)end;

+ (nullable NSURL *)extractMeetingURLFromEventURL:(nullable NSURL *)url
                                         location:(nullable NSString *)location
                                            notes:(nullable NSString *)notes;

@end

NS_ASSUME_NONNULL_END
