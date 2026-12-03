#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface CLIServer : NSObject

+ (instancetype)sharedServer;
+ (NSString *)socketPath;

- (void)start;
- (void)stop;
- (NSString *)executeCommand:(NSString *)cmd arg1:(nullable NSString *)arg1 arg2:(nullable NSString *)arg2;

@end

NS_ASSUME_NONNULL_END
