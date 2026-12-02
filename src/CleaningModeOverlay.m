#import "CleaningModeOverlay.h"

@interface CleaningModeOverlay () {
    NSPanel *_panel;
    NSTextField *_subtitleLabel;
}
@end

@implementation CleaningModeOverlay

+ (instancetype)sharedOverlay {
    static CleaningModeOverlay *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[CleaningModeOverlay alloc] init];
    });
    return instance;
}

- (void)ensurePanel {
    if (_panel) return;

    NSRect frame = NSMakeRect(0, 0, 440, 74);
    _panel = [[NSPanel alloc] initWithContentRect:frame
                                        styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                                          backing:NSBackingStoreBuffered
                                            defer:NO];
    _panel.backgroundColor = [NSColor clearColor];
    _panel.opaque = NO;
    _panel.hasShadow = YES;
    _panel.level = NSScreenSaverWindowLevel;
    _panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
                                NSWindowCollectionBehaviorFullScreenAuxiliary |
                                NSWindowCollectionBehaviorStationary;

    NSVisualEffectView *bg = [[NSVisualEffectView alloc] initWithFrame:frame];
    bg.material = NSVisualEffectMaterialHUDWindow;
    bg.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    bg.state = NSVisualEffectStateActive;
    bg.wantsLayer = YES;
    bg.layer.cornerRadius = 16.0;
    bg.layer.masksToBounds = YES;
    bg.layer.borderWidth = 1.0;
    bg.layer.borderColor = [NSColor colorWithCalibratedWhite:1.0 alpha:0.2].CGColor;
    _panel.contentView = bg;

    NSTextField *icon = [[NSTextField alloc] initWithFrame:NSMakeRect(16, 20, 34, 34)];
    icon.stringValue = @"🧼";
    icon.font = [NSFont systemFontOfSize:26];
    icon.editable = NO;
    icon.bezeled = NO;
    icon.drawsBackground = NO;
    [bg addSubview:icon];

    NSTextField *title = [[NSTextField alloc] initWithFrame:NSMakeRect(56, 38, 255, 20)];
    title.stringValue = NSLocalizedString(@"Keyboard Cleaning Mode Active", @"Cleaning mode HUD title");
    title.font = [NSFont systemFontOfSize:13.5 weight:NSFontWeightSemibold];
    title.textColor = [NSColor labelColor];
    title.editable = NO;
    title.bezeled = NO;
    title.drawsBackground = NO;
    [bg addSubview:title];

    _subtitleLabel = [[NSTextField alloc] initWithFrame:NSMakeRect(56, 16, 255, 18)];
    _subtitleLabel.stringValue = NSLocalizedString(@"Keys locked · Click Unlock or press Esc 3×", @"Cleaning mode HUD subtitle");
    _subtitleLabel.font = [NSFont systemFontOfSize:11];
    _subtitleLabel.textColor = [NSColor secondaryLabelColor];
    _subtitleLabel.editable = NO;
    _subtitleLabel.bezeled = NO;
    _subtitleLabel.drawsBackground = NO;
    [bg addSubview:_subtitleLabel];

    NSButton *unlockBtn = [[NSButton alloc] initWithFrame:NSMakeRect(318, 20, 106, 34)];
    unlockBtn.title = NSLocalizedString(@"Unlock", @"Cleaning mode unlock button");
    unlockBtn.bezelStyle = NSBezelStyleRounded;
    unlockBtn.controlSize = NSControlSizeRegular;
    unlockBtn.keyEquivalent = @"";
    unlockBtn.target = self;
    unlockBtn.action = @selector(unlockClicked:);
    [bg addSubview:unlockBtn];
}

- (void)unlockClicked:(id)sender {
    if (self.onUnlockRequested) {
        self.onUnlockRequested();
    }
}

- (void)showWithShortcutDescription:(nullable NSString *)shortcutDesc {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self ensurePanel];
        if (shortcutDesc.length > 0) {
            self->_subtitleLabel.stringValue = [NSString stringWithFormat:NSLocalizedString(@"Keys locked · Click Unlock, %@, or Esc 3×", @"Cleaning mode HUD subtitle with shortcut"), shortcutDesc];
        } else {
            self->_subtitleLabel.stringValue = NSLocalizedString(@"Keys locked · Click Unlock or press Esc 3×", @"Cleaning mode HUD subtitle");
        }

        NSScreen *screen = [NSScreen mainScreen] ?: [NSScreen screens].firstObject;
        if (screen) {
            NSRect sf = screen.visibleFrame;
            CGFloat x = NSMidX(sf) - 220.0;
            CGFloat y = NSMaxY(sf) - 96.0;
            [self->_panel setFrameOrigin:NSMakePoint(x, y)];
        }
        [self->_panel orderFrontRegardless];
    });
}

- (void)hide {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self->_panel orderOut:nil];
    });
}

@end
