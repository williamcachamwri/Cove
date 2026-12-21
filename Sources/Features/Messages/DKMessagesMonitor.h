#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface DKUnreadMessageThread : NSObject <NSCopying>
@property (nonatomic, copy) NSString *chatGUID;
@property (nonatomic, copy) NSString *handleID;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, copy) NSString *previewText;
@property (nonatomic, assign) NSInteger unreadCount;
@property (nonatomic, strong, nullable) NSImage *avatarImage;
@property (nonatomic, assign) CFAbsoluteTime lastMessageDate;
@property (nonatomic, assign) NSUInteger avatarSeed;
@end

@class DKMessagesMonitor;

@protocol DKMessagesMonitorDelegate <NSObject>
@optional
- (void)messagesMonitor:(DKMessagesMonitor *)monitor
    didUpdateUnreadThreads:(NSArray<DKUnreadMessageThread *> *)threads;
@end

@interface DKMessagesMonitor : NSObject

@property (nonatomic, weak, nullable) id<DKMessagesMonitorDelegate> delegate;
@property (nonatomic, copy, readonly) NSArray<DKUnreadMessageThread *> *unreadThreads;
@property (nonatomic, assign, readonly) BOOL isMonitoring;
@property (nonatomic, assign, readonly) BOOL hasFullDiskAccess;
@property (nonatomic, assign, readonly) BOOL hasContactsAccess;
@property (nonatomic, assign) NSUInteger maxThreads; // clamped 1..3, default 2

- (void)startMonitoring;
- (void)stopMonitoring;
- (void)refreshNow;
- (void)recoverAfterSystemWake;
- (BOOL)probeFullDiskAccess;

// Opens the selected conversation directly in Apple Messages.app
- (BOOL)openConversationForThread:(DKUnreadMessageThread *)thread;

// Renders a crisp Apple-style circular monogram avatar when no contact photo is available
+ (NSImage *)monogramAvatarForName:(NSString *)name seed:(NSUInteger)seed;

// Sample threads for Settings live preview & unit tests
+ (NSArray<DKUnreadMessageThread *> *)samplePreviewThreads;
- (void)injectTestThreads:(nullable NSArray<DKUnreadMessageThread *> *)threads;

@end

NS_ASSUME_NONNULL_END
