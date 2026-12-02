#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface CLIServer : NSObject

+ (instancetype)sharedServer;
+ (NSString *)socketPath;

- (void)start;
- (void)stop;

@end

NS_ASSUME_NONNULL_END
