#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

extern NSString * const ClackityMediaPlaybackDidChangeNotification;

@interface MediaPlaybackMonitor : NSObject

@property (nonatomic, assign) BOOL musicAwareEnabled;
@property (nonatomic, readonly) BOOL isMediaPlaying;
@property (nonatomic, readonly, copy, nullable) NSString *activeMediaAppName;

+ (instancetype)sharedMonitor;
- (void)start;
- (void)stop;
- (void)refreshNow;

@end

NS_ASSUME_NONNULL_END
