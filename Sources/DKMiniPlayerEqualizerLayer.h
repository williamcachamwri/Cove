#import <QuartzCore/QuartzCore.h>

NS_ASSUME_NONNULL_BEGIN

// Prototype 4-bar waveform visualizer placed in the Mini Player before
// replacing it with the interactive Like heart button.
@interface DKMiniPlayerEqualizerLayer : CALayer
@property (nonatomic, assign) BOOL playing;
- (BOOL)tickWithDeltaSeconds:(double)dt;
@end

NS_ASSUME_NONNULL_END
