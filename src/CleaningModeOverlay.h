#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface CleaningModeOverlay : NSObject

@property (nonatomic, copy, nullable) void (^onUnlockRequested)(void);

+ (instancetype)sharedOverlay;

- (void)showWithShortcutDescription:(nullable NSString *)shortcutDesc;
- (void)hide;

@end

NS_ASSUME_NONNULL_END
