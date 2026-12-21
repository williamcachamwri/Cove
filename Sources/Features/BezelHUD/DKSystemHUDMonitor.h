#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, DKSystemHUDKind) {
    DKSystemHUDKindVolume = 0,
    DKSystemHUDKindBrightness = 1,
    DKSystemHUDKindKeyboardBacklight = 2,
};

@interface DKSystemHUDEvent : NSObject <NSCopying>
@property (nonatomic, assign) DKSystemHUDKind kind;
@property (nonatomic, assign) float value;            // Clamped 0.0..1.0
@property (nonatomic, assign) BOOL muted;             // Volume mute state
@property (nonatomic, assign) BOOL bluetoothOutput;   // Active CoreAudio output is Bluetooth
@property (nonatomic, assign) NSInteger direction;    // +1 increase, -1 decrease, 0 direct/steady
@property (nonatomic, assign) BOOL limitBump;         // Pressed Up at 100% or Down at 0%
@end

@class DKSystemHUDMonitor;

@protocol DKSystemHUDMonitorDelegate <NSObject>
- (void)systemHUDMonitor:(DKSystemHUDMonitor *)monitor didReceiveEvent:(DKSystemHUDEvent *)event;
@end

// Captures macOS hardware Volume, Display Brightness, and Keyboard Backlight keys via
// CGEventTap (NX_SYSDEFINED) + CoreAudio output listeners + 3-tier Brightness
// (CoreBrightness -> DisplayServices -> IOKit) + crash-safe OSDUIHelper suppression.
@interface DKSystemHUDMonitor : NSObject

@property (nonatomic, weak, nullable) id<DKSystemHUDMonitorDelegate> delegate;
@property (nonatomic, assign, readonly) BOOL active;
@property (nonatomic, assign, readonly) BOOL interceptionAvailable;
@property (nonatomic, assign, readonly) BOOL bluetoothOutput;
@property (nonatomic, strong, readonly, nullable) DKSystemHUDEvent *lastEvent;

- (instancetype)initWithObserveSystem:(BOOL)observeSystem;
- (void)start;
- (void)stop;
- (void)pauseForSleepOrLock;
- (void)resumeAfterWakeOrUnlock;

// Interactive scrubbers for direct dragging on the Bezel HUD progress pill
- (void)setVolumeLevel:(float)level;
- (void)setBrightnessLevel:(float)level;
- (void)setKeyboardBacklightLevel:(float)level;
- (void)toggleMute;

// Safe deterministic test / Settings live-preview hooks (never touches CGEventTap or OSDUIHelper)
- (void)injectTestEventOfKind:(DKSystemHUDKind)kind
                        value:(float)value
                        muted:(BOOL)muted
                    direction:(NSInteger)direction;
- (void)injectTestEventOfKind:(DKSystemHUDKind)kind
                        value:(float)value
                        muted:(BOOL)muted
                    direction:(NSInteger)direction
              bluetoothOutput:(BOOL)bluetoothOutput
                    limitBump:(BOOL)limitBump;

// Synchronously restores OSDUIHelper during applicationWillTerminate: so stock macOS
// HUD is never left frozen after Cove quits.
+ (void)restoreSystemOSDOnTermination;

@end

NS_ASSUME_NONNULL_END
