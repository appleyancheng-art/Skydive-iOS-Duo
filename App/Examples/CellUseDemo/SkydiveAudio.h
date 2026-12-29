#import <WebRTC/RTCAudioDevice.h>

// The session owner explicitly starts and stops the physical microphone.
// WebRTC negotiation alone must never turn it on.
@interface SkydiveAudio : NSObject <RTCAudioDevice>
- (BOOL)startCapture;
- (void)stopCapture;
/// Add 48 kHz mono 16-bit PCM to what is sent. NO if capture is off or a phrase is still going.
- (BOOL)addPhrase:(NSData *)pcm;
@property(nonatomic,readonly) uint64_t waveformSnapshot;
@property(nonatomic,readonly) NSUInteger inputFrames;
@property(nonatomic,readonly) NSUInteger deliveredFrames;
@property(nonatomic,readonly) NSUInteger silentFrames;
@property(nonatomic,readonly) BOOL hasSignal;
@property(nonatomic,readonly) int32_t lastStatus;
@end
