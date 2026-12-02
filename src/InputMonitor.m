#import "InputMonitor.h"
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#import <mach/mach_time.h>

static NSString * const kPrefMuteKeyCode = @"muteShortcutKeyCode";
static NSString * const kPrefMuteModifiers = @"muteShortcutModifiers";
static NSString * const kPrefCleanKeyCode = @"cleaningShortcutKeyCode";
static NSString * const kPrefCleanModifiers = @"cleaningShortcutModifiers";

@interface InputMonitor () {
@public
    CFMachPortRef _eventTap;
    CFRunLoopSourceRef _runLoopSource;
    CGEventFlags _previousFlags;
    uint64_t _escapeTapTimestamps[3];
    int _escapeTapCount;
    mach_timebase_info_data_t _tbInfo;
}
- (BOOL)handleEvent:(CGEventRef)event type:(CGEventType)type;
@end

static CGEventRef eventTapCallback(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *refcon) {
    InputMonitor *self = (__bridge InputMonitor *)refcon;

    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
        if (self->_eventTap) {
            CGEventTapEnable(self->_eventTap, true);
        }
        return event;
    }

    BOOL shouldConsume = [self handleEvent:event type:type];
    return shouldConsume ? NULL : event;
}

@implementation InputMonitor

+ (instancetype)sharedMonitor {
    static InputMonitor *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[InputMonitor alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        mach_timebase_info(&_tbInfo);
        _secureInputProtectionEnabled = YES;
        _forceClickSoundEnabled = YES;

        NSUserDefaults *defs = [NSUserDefaults standardUserDefaults];
        NSUInteger defaultMuteMods = NSEventModifierFlagCommand | NSEventModifierFlagShift;
        NSUInteger defaultCleanMods = NSEventModifierFlagCommand | NSEventModifierFlagShift | NSEventModifierFlagOption;
        [defs registerDefaults:@{
            kPrefMuteKeyCode: @(42), // '\'
            kPrefMuteModifiers: @(defaultMuteMods),
            kPrefCleanKeyCode: @(40), // 'K'
            kPrefCleanModifiers: @(defaultCleanMods),
            @"ignoreKeyRepeats": @YES
        }];

        _ignoreKeyRepeatsEnabled = [defs boolForKey:@"ignoreKeyRepeats"];
        _muteShortcutKeyCode = [defs integerForKey:kPrefMuteKeyCode];
        _muteShortcutModifiers = (NSUInteger)[defs integerForKey:kPrefMuteModifiers];
        _cleaningShortcutKeyCode = [defs integerForKey:kPrefCleanKeyCode];
        _cleaningShortcutModifiers = (NSUInteger)[defs integerForKey:kPrefCleanModifiers];
    }
    return self;
}

+ (NSUInteger)normalizedModifierMask:(NSUInteger)flags {
    NSUInteger mask = NSEventModifierFlagCommand | NSEventModifierFlagShift | NSEventModifierFlagOption | NSEventModifierFlagControl;
    return flags & mask;
}

+ (NSString *)keyNameForKeyCode:(NSInteger)keyCode {
    switch (keyCode) {
        case 0: return @"A"; case 1: return @"S"; case 2: return @"D"; case 3: return @"F";
        case 4: return @"H"; case 5: return @"G"; case 6: return @"Z"; case 7: return @"X";
        case 8: return @"C"; case 9: return @"V"; case 11: return @"B"; case 12: return @"Q";
        case 13: return @"W"; case 14: return @"E"; case 15: return @"R"; case 16: return @"Y";
        case 17: return @"T"; case 18: return @"1"; case 19: return @"2"; case 20: return @"3";
        case 21: return @"4"; case 22: return @"6"; case 23: return @"5"; case 24: return @"=";
        case 25: return @"9"; case 26: return @"7"; case 27: return @"-"; case 28: return @"8";
        case 29: return @"0"; case 30: return @"]"; case 31: return @"O"; case 32: return @"U";
        case 33: return @"["; case 34: return @"I"; case 35: return @"P"; case 36: return @"↩";
        case 37: return @"L"; case 38: return @"J"; case 39: return @"'"; case 40: return @"K";
        case 41: return @";"; case 42: return @"\\"; case 43: return @","; case 44: return @"/";
        case 45: return @"N"; case 46: return @"M"; case 47: return @"."; case 48: return @"⇥";
        case 49: return @"Space"; case 50: return @"`"; case 51: return @"⌫"; case 53: return @"⎋";
        case 96: return @"F5"; case 97: return @"F6"; case 98: return @"F7"; case 99: return @"F3";
        case 100: return @"F8"; case 101: return @"F9"; case 103: return @"F11"; case 109: return @"F10";
        case 111: return @"F12"; case 118: return @"F4"; case 120: return @"F2"; case 122: return @"F1";
        case 123: return @"←"; case 124: return @"→"; case 125: return @"↓"; case 126: return @"↑";
        default: return [NSString stringWithFormat:@"#%ld", (long)keyCode];
    }
}

+ (NSString *)displayStringForKeyCode:(NSInteger)keyCode modifiers:(NSUInteger)modifiers {
    if (keyCode < 0) return @"Not Set";
    NSMutableString *str = [NSMutableString string];
    if (modifiers & NSEventModifierFlagControl) [str appendString:@"⌃"];
    if (modifiers & NSEventModifierFlagOption) [str appendString:@"⌥"];
    if (modifiers & NSEventModifierFlagShift) [str appendString:@"⇧"];
    if (modifiers & NSEventModifierFlagCommand) [str appendString:@"⌘"];
    [str appendString:[self keyNameForKeyCode:keyCode]];
    return str;
}

- (void)setMuteShortcutKeyCode:(NSInteger)muteShortcutKeyCode {
    _muteShortcutKeyCode = muteShortcutKeyCode;
    [[NSUserDefaults standardUserDefaults] setInteger:muteShortcutKeyCode forKey:kPrefMuteKeyCode];
}

- (void)setMuteShortcutModifiers:(NSUInteger)muteShortcutModifiers {
    _muteShortcutModifiers = [InputMonitor normalizedModifierMask:muteShortcutModifiers];
    [[NSUserDefaults standardUserDefaults] setInteger:(NSInteger)_muteShortcutModifiers forKey:kPrefMuteModifiers];
}

- (void)setCleaningShortcutKeyCode:(NSInteger)cleaningShortcutKeyCode {
    _cleaningShortcutKeyCode = cleaningShortcutKeyCode;
    [[NSUserDefaults standardUserDefaults] setInteger:cleaningShortcutKeyCode forKey:kPrefCleanKeyCode];
}

- (void)setCleaningShortcutModifiers:(NSUInteger)cleaningShortcutModifiers {
    _cleaningShortcutModifiers = [InputMonitor normalizedModifierMask:cleaningShortcutModifiers];
    [[NSUserDefaults standardUserDefaults] setInteger:(NSInteger)_cleaningShortcutModifiers forKey:kPrefCleanModifiers];
}

- (void)setIgnoreKeyRepeatsEnabled:(BOOL)ignoreKeyRepeatsEnabled {
    _ignoreKeyRepeatsEnabled = ignoreKeyRepeatsEnabled;
    [[NSUserDefaults standardUserDefaults] setBool:ignoreKeyRepeatsEnabled forKey:@"ignoreKeyRepeats"];
}

- (void)setCleaningModeEnabled:(BOOL)cleaningModeEnabled {
    if (_cleaningModeEnabled == cleaningModeEnabled) return;
    _cleaningModeEnabled = cleaningModeEnabled;
    _escapeTapCount = 0;
    if (_isRunning) {
        [self restart];
    }
}

+ (BOOL)isAccessibilityGranted {
    NSDictionary *options = @{(__bridge id)kAXTrustedCheckOptionPrompt: @NO};
    return AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)options);
}

+ (BOOL)isSecureEventInputActive {
    return IsSecureEventInputEnabled() ? YES : NO;
}

+ (void)promptSystemAccessibilitySheet {
    NSDictionary *options = @{(__bridge id)kAXTrustedCheckOptionPrompt: @YES};
    AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)options);
}

+ (void)openAccessibilitySettings {
    [self promptSystemAccessibilitySheet];
    [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]];
}

- (BOOL)start {
    if (_eventTap) return YES;

    CGEventMask eventMask = (
        CGEventMaskBit(kCGEventKeyDown) |
        CGEventMaskBit(kCGEventKeyUp) |
        CGEventMaskBit(kCGEventFlagsChanged) |
        CGEventMaskBit(kCGEventLeftMouseDown) |
        CGEventMaskBit(kCGEventLeftMouseUp) |
        CGEventMaskBit(kCGEventRightMouseDown) |
        CGEventMaskBit(kCGEventRightMouseUp) |
        CGEventMaskBit(kCGEventOtherMouseDown) |
        CGEventMaskBit(kCGEventOtherMouseUp) |
        CGEventMaskBit(kCGEventScrollWheel)
    );

    // Use active filter tap ONLY while Cleaning Mode is active so normal typing stays ListenOnly
    CGEventTapOptions tapOption = _cleaningModeEnabled ? kCGEventTapOptionDefault : kCGEventTapOptionListenOnly;

    _eventTap = CGEventTapCreate(
        kCGSessionEventTap,
        kCGHeadInsertEventTap,
        tapOption,
        eventMask,
        eventTapCallback,
        (__bridge void *)self
    );

    if (!_eventTap) {
        _eventTap = CGEventTapCreate(
            kCGHIDEventTap,
            kCGHeadInsertEventTap,
            tapOption,
            eventMask,
            eventTapCallback,
            (__bridge void *)self
        );
    }

    if (!_eventTap) {
        NSLog(@"[Clackity] Failed to create CGEventTap. Accessibility permission may be required.");
        return NO;
    }

    _runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, _eventTap, 0);
    CFRunLoopAddSource(CFRunLoopGetMain(), _runLoopSource, kCFRunLoopCommonModes);
    CGEventTapEnable(_eventTap, true);

    _isRunning = YES;
    return YES;
}

- (BOOL)restart {
    [self stop];
    return [self start];
}

- (void)stop {
    if (_eventTap) {
        CGEventTapEnable(_eventTap, false);
        if (_runLoopSource) {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), _runLoopSource, kCFRunLoopCommonModes);
            CFRelease(_runLoopSource);
            _runLoopSource = NULL;
        }
        CFRelease(_eventTap);
        _eventTap = NULL;
    }
    _isRunning = NO;
}

- (BOOL)matchesShortcutKeyCode:(int64_t)keyCode flags:(CGEventFlags)flags targetCode:(NSInteger)targetCode targetMods:(NSUInteger)targetMods {
    if (targetCode < 0 || keyCode != targetCode) return NO;
    NSUInteger activeMods = 0;
    if (flags & kCGEventFlagMaskCommand) activeMods |= NSEventModifierFlagCommand;
    if (flags & kCGEventFlagMaskShift) activeMods |= NSEventModifierFlagShift;
    if (flags & kCGEventFlagMaskAlternate) activeMods |= NSEventModifierFlagOption;
    if (flags & kCGEventFlagMaskControl) activeMods |= NSEventModifierFlagControl;
    return activeMods == targetMods;
}

- (BOOL)handleEvent:(CGEventRef)event type:(CGEventType)type {
    // Keyboard Cleaning Mode: block all keyboard events while keeping mouse/trackpad active
    if (_cleaningModeEnabled) {
        if (type == kCGEventKeyDown) {
            int64_t keyCode = CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode);
            CGEventFlags flags = CGEventGetFlags(event);

            if ([self matchesShortcutKeyCode:keyCode flags:flags targetCode:_cleaningShortcutKeyCode targetMods:_cleaningShortcutModifiers]) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if ([self.delegate respondsToSelector:@selector(inputMonitorDidTriggerCleaningModeShortcut)]) {
                        [self.delegate inputMonitorDidTriggerCleaningModeShortcut];
                    }
                });
                return YES;
            }

            // Emergency fallback: triple-tap Escape within 1.2s exits Cleaning Mode
            if (keyCode == 53) {
                uint64_t now = mach_absolute_time();
                if (_escapeTapCount > 0) {
                    uint64_t prev = _escapeTapTimestamps[_escapeTapCount - 1];
                    double dt = (double)((now - prev) * _tbInfo.numer / _tbInfo.denom) / 1e9;
                    if (dt > 1.2) {
                        _escapeTapCount = 0;
                    }
                }
                _escapeTapTimestamps[_escapeTapCount++] = now;
                if (_escapeTapCount >= 3) {
                    _escapeTapCount = 0;
                    dispatch_async(dispatch_get_main_queue(), ^{
                        if ([self.delegate respondsToSelector:@selector(inputMonitorDidTriggerCleaningModeShortcut)]) {
                            [self.delegate inputMonitorDidTriggerCleaningModeShortcut];
                        }
                    });
                }
            } else {
                _escapeTapCount = 0;
            }
            return YES;
        }
        if (type == kCGEventKeyUp || type == kCGEventFlagsChanged) {
            return YES;
        }
        // Let mouse clicks & scrolling pass through normally during Cleaning Mode!
    }

    // 1. Password Field Protection: Auto-mute all keystrokes during macOS Secure Event Input
    if (_secureInputProtectionEnabled && IsSecureEventInputEnabled()) {
        if (type == kCGEventKeyDown || type == kCGEventKeyUp || type == kCGEventFlagsChanged) {
            return NO;
        }
    }

    switch (type) {
        case kCGEventKeyDown: {
            int64_t keyCode = CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode);
            CGEventFlags flags = CGEventGetFlags(event);

            if (!_ignoreShortcutsTemporarily) {
                if ([self matchesShortcutKeyCode:keyCode flags:flags targetCode:_muteShortcutKeyCode targetMods:_muteShortcutModifiers]) {
                    if ([self.delegate respondsToSelector:@selector(inputMonitorDidTriggerGlobalMuteShortcut)]) {
                        [self.delegate inputMonitorDidTriggerGlobalMuteShortcut];
                    }
                    break;
                }
                if ([self matchesShortcutKeyCode:keyCode flags:flags targetCode:_cleaningShortcutKeyCode targetMods:_cleaningShortcutModifiers]) {
                    if ([self.delegate respondsToSelector:@selector(inputMonitorDidTriggerCleaningModeShortcut)]) {
                        [self.delegate inputMonitorDidTriggerCleaningModeShortcut];
                    }
                    break;
                }
            }

            if (_ignoreKeyRepeatsEnabled && CGEventGetIntegerValueField(event, kCGKeyboardEventAutorepeat) != 0) {
                break;
            }

            ClackityKeyCategory cat = [self categoryForKeyCode:keyCode];
            if ([self.delegate respondsToSelector:@selector(inputMonitorDidDetectKeyWithCategory:keyCode:isKeyUp:)]) {
                [self.delegate inputMonitorDidDetectKeyWithCategory:cat keyCode:keyCode isKeyUp:NO];
            } else if ([self.delegate respondsToSelector:@selector(inputMonitorDidDetectKeyWithCategory:isKeyUp:)]) {
                [self.delegate inputMonitorDidDetectKeyWithCategory:cat isKeyUp:NO];
            }
            break;
        }

        case kCGEventKeyUp: {
            int64_t keyCode = CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode);
            ClackityKeyCategory cat = [self categoryForKeyCode:keyCode];
            if ([self.delegate respondsToSelector:@selector(inputMonitorDidDetectKeyWithCategory:keyCode:isKeyUp:)]) {
                [self.delegate inputMonitorDidDetectKeyWithCategory:cat keyCode:keyCode isKeyUp:YES];
            } else if ([self.delegate respondsToSelector:@selector(inputMonitorDidDetectKeyWithCategory:isKeyUp:)]) {
                [self.delegate inputMonitorDidDetectKeyWithCategory:cat isKeyUp:YES];
            }
            break;
        }

        case kCGEventFlagsChanged: {
            CGEventFlags currentFlags = CGEventGetFlags(event);
            int64_t keyCode = CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode);
            ClackityKeyCategory cat = [self categoryForKeyCode:keyCode];
            BOOL isKeyUp = [self isModifierKeyUpForCode:keyCode flags:currentFlags];

            if ([self.delegate respondsToSelector:@selector(inputMonitorDidDetectKeyWithCategory:keyCode:isKeyUp:)]) {
                [self.delegate inputMonitorDidDetectKeyWithCategory:cat keyCode:keyCode isKeyUp:isKeyUp];
            } else if ([self.delegate respondsToSelector:@selector(inputMonitorDidDetectKeyWithCategory:isKeyUp:)]) {
                [self.delegate inputMonitorDidDetectKeyWithCategory:cat isKeyUp:isKeyUp];
            }
            break;
        }

        case kCGEventLeftMouseDown: {
            CGPoint location = CGEventGetLocation(event);
            double pressure = CGEventGetDoubleValueField(event, kCGMouseEventPressure);

            if (_forceClickSoundEnabled && pressure >= 0.85) {
                if ([self.delegate respondsToSelector:@selector(inputMonitorDidDetectForceClickAtPoint:)]) {
                    [self.delegate inputMonitorDidDetectForceClickAtPoint:location];
                }
            } else {
                if ([self.delegate respondsToSelector:@selector(inputMonitorDidDetectMouseClickAtPoint:isRightClick:isUp:)]) {
                    [self.delegate inputMonitorDidDetectMouseClickAtPoint:location isRightClick:NO isUp:NO];
                }
            }
            break;
        }

        case kCGEventLeftMouseUp: {
            CGPoint location = CGEventGetLocation(event);
            if ([self.delegate respondsToSelector:@selector(inputMonitorDidDetectMouseClickAtPoint:isRightClick:isUp:)]) {
                [self.delegate inputMonitorDidDetectMouseClickAtPoint:location isRightClick:NO isUp:YES];
            }
            break;
        }

        case kCGEventRightMouseDown: {
            CGPoint location = CGEventGetLocation(event);
            if ([self.delegate respondsToSelector:@selector(inputMonitorDidDetectMouseClickAtPoint:isRightClick:isUp:)]) {
                [self.delegate inputMonitorDidDetectMouseClickAtPoint:location isRightClick:YES isUp:NO];
            }
            break;
        }

        case kCGEventRightMouseUp: {
            CGPoint location = CGEventGetLocation(event);
            if ([self.delegate respondsToSelector:@selector(inputMonitorDidDetectMouseClickAtPoint:isRightClick:isUp:)]) {
                [self.delegate inputMonitorDidDetectMouseClickAtPoint:location isRightClick:YES isUp:YES];
            }
            break;
        }

        case kCGEventScrollWheel: {
            static uint64_t lastScrollTime = 0;
            uint64_t now = mach_absolute_time();
            static mach_timebase_info_data_t timebase;
            if (timebase.denom == 0) mach_timebase_info(&timebase);
            uint64_t elapsedNs = (now - lastScrollTime) * timebase.numer / timebase.denom;

            if (elapsedNs > 40000000) {
                lastScrollTime = now;
                if ([self.delegate respondsToSelector:@selector(inputMonitorDidDetectScroll)]) {
                    [self.delegate inputMonitorDidDetectScroll];
                }
            }
            break;
        }

        default:
            break;
    }
    return NO;
}

- (BOOL)isModifierKeyUpForCode:(int64_t)keyCode flags:(CGEventFlags)flags {
    CGEventFlags mask = 0;
    switch (keyCode) {
        case 56: case 60: mask = kCGEventFlagMaskShift; break;
        case 54: case 55: mask = kCGEventFlagMaskCommand; break;
        case 58: case 61: mask = kCGEventFlagMaskAlternate; break;
        case 59: case 62: mask = kCGEventFlagMaskControl; break;
        case 57: mask = kCGEventFlagMaskAlphaShift; break;
        case 63: mask = kCGEventFlagMaskSecondaryFn; break;
        default: return NO;
    }
    return (flags & mask) == 0;
}

- (ClackityKeyCategory)categoryForKeyCode:(int64_t)keyCode {
    switch (keyCode) {
        case 49: return ClackityKeyCategorySpacebar;
        case 36: case 76: return ClackityKeyCategoryEnter;
        case 51: case 117: return ClackityKeyCategoryBackspace;
        case 54: case 55: case 56: case 60: case 58: case 61:
        case 59: case 62: case 57: case 48: case 53:
            return ClackityKeyCategoryModifier;
        default:
            return ClackityKeyCategoryStandard;
    }
}

@end
