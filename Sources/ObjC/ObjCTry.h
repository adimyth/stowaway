#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Runs a block and turns an Objective-C exception (AVAudioEngine raises them for a bad tap format, for example)
/// into an NSError, which Swift can catch. Without this such an exception ends the app, and the recording with it.
BOOL ESTry(NS_NOESCAPE void (^block)(void), NSError *_Nullable *_Nullable error);

NS_ASSUME_NONNULL_END
