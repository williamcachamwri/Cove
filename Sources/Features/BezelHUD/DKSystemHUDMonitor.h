#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, DKSystemHUDKind) {
    DKSystemHUDKindVolume            = 0,
    DKSystemHUDKindBrightness        = 1,
    DKSystemHUDKindKeyboardBacklight = 2,
    DKSystemHUDKindInputSource       = 3, // Transient: VN Telex <-> EN ABC switch
    DKSystemHUDKindCapsLock          = 4, // Transient: Caps Lock ON / OFF
    DKSystemHUDKindBluetooth         = 5, // Transient: Bluetooth audio connect/disconnect + battery %
    DKSystemHUDKindBattery           = 6, // Transient: MagSafe/AC charging, unplugged, low battery
    DKSystemHUDKindMicActivity       = 7, // Layer 2 Live Activity: live mic indicator + quick Mute/Unmute
    DKSystemHUDKindDownloadActivity  = 8, // Layer 2 Live Activity: ~/Downloads & Finder copy progress -> Drop Shelf
    DKSystemHUDKindCustomActivity    = 9, // Layer 2 Live Activity: scriptable cove://notch/activity pill
};

@interface DKSystemHUDEvent : NSObject <NSCopying>
@property (nonatomic, assign) DKSystemHUDKind kind;
@property (nonatomic, assign) float value;                       // Clamped 0.0..1.0
@property (nonatomic, assign) BOOL muted;                        // Volume or Mic mute state
@property (nonatomic, assign) BOOL bluetoothOutput;              // Active CoreAudio output is Bluetooth
@property (nonatomic, assign) NSInteger direction;               // +1 increase, -1 decrease, 0 direct/steady
@property (nonatomic, assign) BOOL limitBump;                    // Pressed Up at 100% or Down at 0%
@property (nonatomic, copy, nullable) NSString *titleText;       // Custom title (device name, layout, filename, battery state)
@property (nonatomic, copy, nullable) NSString *subtitleBadge;   // Short right-side pill ("VI", "EN", "ON", "OFF", "Mute", "Drop Shelf")
@property (nonatomic, assign) BOOL activeFlag;                   // CapsLock ON, Charging ON, Mic Live, BT Connected, Download Completed
@property (nonatomic, assign) BOOL hasNumericValue;              // YES when progress bar + rolling odometer digits should display
@property (nonatomic, assign) BOOL persistent;                   // YES for Layer 2 persistent Live Activities (Mic / active Download)
@property (nonatomic, assign) NSTimeInterval displayDuration;    // Transient auto-dismiss delay (0 = default)
@property (nonatomic, strong, nullable) NSURL *actionFileURL;    // Completed download URL for Drop Shelf handoff
@end

@class DKSystemHUDMonitor;

@protocol DKSystemHUDMonitorDelegate <NSObject>
- (void)systemHUDMonitor:(DKSystemHUDMonitor *)monitor didReceiveEvent:(DKSystemHUDEvent *)event;
@end

// Captures macOS hardware Volume, Display Brightness, Keyboard Backlight, Input Source,
// Caps Lock, Bluetooth Audio + Battery, MagSafe/Battery state, Live Mic privacy/mute,
// and ~/Downloads + Finder copy Live Activities with crash-safe OSDUIHelper suppression.
@interface DKSystemHUDMonitor : NSObject

@property (nonatomic, weak, nullable) id<DKSystemHUDMonitorDelegate> delegate;
@property (nonatomic, assign, readonly) BOOL active;
@property (nonatomic, assign, readonly) BOOL interceptionAvailable;
@property (nonatomic, assign, readonly) BOOL bluetoothOutput;
@property (nonatomic, assign, readonly) BOOL micActive;
@property (nonatomic, assign, readonly) BOOL micMuted;
@property (nonatomic, strong, readonly, nullable) DKSystemHUDEvent *lastEvent;

// Feature toggles (all default YES when master showBezelHUD is enabled)
@property (nonatomic, assign) BOOL monitorInputAndCapsLock;
@property (nonatomic, assign) BOOL monitorBluetoothAndBattery;
@property (nonatomic, assign) BOOL monitorLiveMic;
@property (nonatomic, assign) BOOL monitorDownloadsActivity;
@property (nonatomic, assign) BOOL externalDisplayDDCEnabled;

- (instancetype)initWithObserveSystem:(BOOL)observeSystem;
- (void)start;
- (void)stop;
- (void)pauseForSleepOrLock;
- (void)resumeAfterWakeOrUnlock;

// Interactive scrubbers & controls directly from the Dock Notch
- (void)setVolumeLevel:(float)level;
- (void)setBrightnessLevel:(float)level;
- (void)setKeyboardBacklightLevel:(float)level;
- (void)toggleMute;
- (void)toggleInputMicMute;

// Feed live Finder AXProgressValue copy/transfer progress into the Layer 2 Download/Copy Live Activity
- (void)updateFinderCopyProgress:(double)progress active:(BOOL)active;

// Pure testable parsing helpers (Input Source code + Downloads partial-file classification)
+ (NSString *)shortLanguageCodeForInputSourceID:(nullable NSString *)sourceID
                                  localizedName:(nullable NSString *)localizedName
                                      languages:(nullable NSArray<NSString *> *)languages;
+ (BOOL)isPartialDownloadFilename:(NSString *)filename;
+ (NSString *)displayFilenameForPartialDownload:(NSString *)filename;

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
- (void)injectTestSystemEvent:(DKSystemHUDEvent *)event;

// Synchronously restores OSDUIHelper during applicationWillTerminate: so stock macOS
// HUD is never left frozen after Cove quits.
+ (void)restoreSystemOSDOnTermination;

// Testable pipe-watchdog & DDC/CI packet helpers
+ (BOOL)startPipeWatchdogWithCommand:(NSString *)shellCommand
                          outWriteFD:(int *)outWriteFD
                              outPID:(pid_t *)outPID;
+ (BOOL)teardownPipeWatchdogWriteFD:(int *)ioWriteFD
                                pid:(pid_t *)ioPID
                             disarm:(BOOL)disarm
                          timeoutMs:(int)timeoutMs;
+ (size_t)buildDDCWritePacketForVCP:(uint8_t)vcpCode
                              value:(uint16_t)value
                          outBuffer:(uint8_t[_Nonnull 6])outBuffer;

@end

NS_ASSUME_NONNULL_END
