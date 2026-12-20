#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, DKMediaCommand) {
    DKMediaCommandPlay = 0,
    DKMediaCommandPause = 1,
    DKMediaCommandTogglePlayPause = 2,
    DKMediaCommandNextTrack = 4,
    DKMediaCommandPreviousTrack = 5,
};

/// Immutable snapshot of the system-wide macOS Now Playing session
/// (captured from any media source: Apple Music, Spotify, Safari/Chrome/Arc YouTube, Podcasts, VLC, IINA, etc.).
@interface DKNowPlayingSnapshot : NSObject <NSCopying>
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *artist;
@property (nonatomic, copy) NSString *album;
@property (nonatomic, copy, nullable) NSString *bundleIdentifier;
@property (nonatomic, copy, nullable) NSString *parentBundleIdentifier;
@property (nonatomic, copy, nullable) NSString *contentItemIdentifier;
@property (nonatomic, assign) pid_t processIdentifier;
@property (nonatomic, assign) BOOL playing;
@property (nonatomic, assign) BOOL favorite;
@property (nonatomic, assign) double duration;
@property (nonatomic, assign) double elapsedTime;
@property (nonatomic, assign) double playbackRate;
@property (nonatomic, assign) CFAbsoluteTime refreshedAt;
@property (nonatomic, strong, nullable) NSData *artworkData;
@property (nonatomic, strong, nullable) NSImage *artworkImage;
@property (nonatomic, strong, nullable) NSColor *dominantColor;
@property (nonatomic, strong, nullable) NSColor *secondaryColor;

/// Live interpolated elapsed time at current wall clock (smooth 120fps without polling).
- (double)interpolatedElapsedTime;

/// Stable track identity string for detecting track switches vs play/pause toggles.
@property (nonatomic, readonly) NSString *trackIdentityKey;
/// Best display title (falls back to artist or album if title is blank).
@property (nonatomic, readonly) NSString *displayTitle;
/// Best target bundle identifier for opening/activating the playing app.
@property (nonatomic, readonly, nullable) NSString *preferredBundleIdentifier;
@property (nonatomic, readonly) BOOL hasVisibleMetadata;

- (BOOL)isEquivalentToSnapshot:(nullable DKNowPlayingSnapshot *)other;
@end

@class DKNowPlayingMonitor;

@protocol DKNowPlayingMonitorDelegate <NSObject>
@optional
- (void)nowPlayingMonitor:(DKNowPlayingMonitor *)monitor
        didUpdateSnapshot:(nullable DKNowPlayingSnapshot *)snapshot
             trackChanged:(BOOL)trackChanged
                direction:(NSInteger)direction;
@end

/// Pure Objective-C port of DynamicNotch's universal macOS MediaRemoteAdapter backend.
/// Streams live Now Playing metadata from every macOS media player via MediaRemoteAdapter
/// and dispatches zero-lag playback controls (MediaRemote direct -> adapter -> media key fallback).
@interface DKNowPlayingMonitor : NSObject

@property (nonatomic, weak, nullable) id<DKNowPlayingMonitorDelegate> delegate;
@property (nonatomic, strong, readonly, nullable) DKNowPlayingSnapshot *currentSnapshot;
@property (nonatomic, assign, readonly) BOOL isMonitoring;

- (instancetype)init;
- (instancetype)initWithAdapterDirectory:(nullable NSString *)adapterDirectory NS_DESIGNATED_INITIALIZER;

- (void)startMonitoring;
- (void)stopMonitoring;
- (void)recoverAfterSystemWake;

- (void)sendCommand:(DKMediaCommand)command;
- (void)seekToSeconds:(double)seconds;
- (void)toggleFavorite;
- (void)activateSourceApplication;

/// Deterministic injection hook for unit/visual tests (does not require live audio).
- (void)injectTestSnapshot:(nullable DKNowPlayingSnapshot *)snapshot direction:(NSInteger)direction;

/// Parses a single newline-delimited JSON line emitted by mediaremote-adapter.pl.
+ (nullable DKNowPlayingSnapshot *)snapshotFromAdapterJSONLine:(NSString *)jsonLine;

@end

NS_ASSUME_NONNULL_END
