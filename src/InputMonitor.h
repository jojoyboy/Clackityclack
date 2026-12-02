#import <Foundation/Foundation.h>
#import <Cocoa/Cocoa.h>
#import "SoundSynthesizer.h"

@protocol InputMonitorDelegate <NSObject>
@optional
- (void)inputMonitorDidDetectKeyWithCategory:(ClackityKeyCategory)category keyCode:(int64_t)keyCode isKeyUp:(BOOL)isKeyUp;
- (void)inputMonitorDidDetectKeyWithCategory:(ClackityKeyCategory)category isKeyUp:(BOOL)isKeyUp;
- (void)inputMonitorDidDetectMouseClickAtPoint:(CGPoint)screenPoint isRightClick:(BOOL)isRightClick isUp:(BOOL)isUp;
- (void)inputMonitorDidDetectScroll;
- (void)inputMonitorDidDetectForceClickAtPoint:(CGPoint)screenPoint;
- (void)inputMonitorDidTriggerGlobalMuteShortcut;
- (void)inputMonitorDidTriggerCleaningModeShortcut;
@end

@interface InputMonitor : NSObject

@property (nonatomic, weak) id<InputMonitorDelegate> delegate;
@property (nonatomic, readonly) BOOL isRunning;
@property (nonatomic, assign) BOOL secureInputProtectionEnabled;
@property (nonatomic, assign) BOOL forceClickSoundEnabled;
@property (nonatomic, assign) BOOL ignoreKeyRepeatsEnabled;
@property (nonatomic, assign) BOOL cleaningModeEnabled;
@property (nonatomic, assign) BOOL ignoreShortcutsTemporarily;

// Configurable Global Hotkeys (keyCode < 0 disables)
@property (nonatomic, assign) NSInteger muteShortcutKeyCode;
@property (nonatomic, assign) NSUInteger muteShortcutModifiers;
@property (nonatomic, assign) NSInteger cleaningShortcutKeyCode;
@property (nonatomic, assign) NSUInteger cleaningShortcutModifiers;

+ (instancetype)sharedMonitor;
+ (BOOL)isAccessibilityGranted;
+ (BOOL)isSecureEventInputActive;
+ (void)promptSystemAccessibilitySheet;
+ (void)openAccessibilitySettings;
+ (NSString *)displayStringForKeyCode:(NSInteger)keyCode modifiers:(NSUInteger)modifiers;
+ (NSUInteger)normalizedModifierMask:(NSUInteger)flags;

- (BOOL)start;
- (void)stop;
- (BOOL)restart;

@end
