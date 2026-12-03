#import "MenuBarController.h"
#import "AudioEngine.h"
#import "InputMonitor.h"
#import "RippleOverlay.h"
#import "SoundPackManager.h"
#import "AppDelegate.h"
#import "UpdateManager.h"
#import "SettingsWindowController.h"
#import "CommunitySoundPacks.h"
#import "AudioDeviceManager.h"
#import "MediaPlaybackMonitor.h"
#import <ServiceManagement/ServiceManagement.h>

@interface MenuBarController () {
    NSStatusItem *_statusItem;
    NSMenu *_menu;
}
@end

@implementation MenuBarController

+ (instancetype)sharedController {
    static MenuBarController *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[MenuBarController alloc] init];
    });
    return instance;
}

- (NSImage *)statusItemIcon {
    NSImage *icon = [NSImage imageNamed:@"MenuBarIcon"];
    if (!icon) {
        NSString *path = [[NSBundle mainBundle] pathForResource:@"MenuBarIcon" ofType:@"png"];
        if (path) {
            icon = [[NSImage alloc] initWithContentsOfFile:path];
        }
    }
    if (!icon) {
        icon = [self createKeycapIcon];
    }
    icon.size = NSMakeSize(18.0, 18.0);
    icon.template = YES;
    return icon;
}

- (void)setupStatusItem {
    _statusItem = [[NSStatusBar systemStatusBar] statusItemWithLength:NSVariableStatusItemLength];
    
    NSImage *icon = [self statusItemIcon];
    _statusItem.button.image = icon;
    _statusItem.button.imagePosition = NSImageOnly;
    _statusItem.button.toolTip = @"Clackity - Keyboard Acoustics";
    [_statusItem.button setAccessibilityLabel:NSLocalizedString(@"Clackity Mechanical Keyboard Sounds", @"Menu bar icon accessibility label")];
    [_statusItem.button setAccessibilityHelp:NSLocalizedString(@"Opens Clackity quick controls and soundpack selector", @"Menu bar icon accessibility help")];
    
    _menu = [[NSMenu alloc] initWithTitle:@"Clackity"];
    _menu.delegate = self;
    _statusItem.menu = _menu;
    
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(rebuildMenuIfOpen)
                                                 name:ClackitySoundPacksDidChangeNotification
                                               object:nil];
}

- (void)rebuildMenuIfOpen {
    // Menu is rebuilt lazily in menuWillOpen: to avoid retaining unused NSMenuItems in RAM
}

- (NSImage *)createKeycapIcon {
    // Pixel-perfect vector rendering for all display resolutions (Retina, 4K, 5K) & dynamic dark/light mode
    NSSize size = NSMakeSize(18.0, 18.0);
    NSImage *image = [NSImage imageWithSize:size flipped:NO drawingHandler:^BOOL(NSRect dstRect) {
        // Outer keycap border (beveled trapezoid / rounded rect)
        NSRect outerRect = NSMakeRect(1.5, 2.0, 15.0, 14.0);
        NSBezierPath *outerPath = [NSBezierPath bezierPathWithRoundedRect:outerRect xRadius:3.0 yRadius:3.0];
        outerPath.lineWidth = 1.4;
        [[NSColor blackColor] setStroke];
        [outerPath stroke];
        
        // Inner keycap top face
        NSRect topFace = NSMakeRect(4.0, 5.0, 10.0, 8.5);
        NSBezierPath *innerPath = [NSBezierPath bezierPathWithRoundedRect:topFace xRadius:1.5 yRadius:1.5];
        innerPath.lineWidth = 1.0;
        [innerPath stroke];
        
        // Center mechanical cross stem (+)
        NSRect ch = NSMakeRect(7.0, 8.5, 4.0, 1.3);
        NSRect cv = NSMakeRect(8.35, 7.15, 1.3, 4.0);
        [[NSColor blackColor] setFill];
        NSRectFill(ch);
        NSRectFill(cv);
        
        return YES;
    }];
    [image setTemplate:YES]; // Seamless macOS Dark Mode and Light Mode automatic tinting
    return image;
}

- (void)menuWillOpen:(NSMenu *)menu {
    if ([InputMonitor isAccessibilityGranted] && ![InputMonitor sharedMonitor].isRunning) {
        [[InputMonitor sharedMonitor] restart];
    }
    [[SoundPackManager sharedManager] rescanPacks];
    [self rebuildMenu];
}

- (void)menuDidClose:(NSMenu *)menu {
    [_menu removeAllItems];
}

- (void)rebuildMenu {
    [_menu removeAllItems];
    
    AudioEngine *audio = [AudioEngine sharedEngine];
    BOOL hasAccess = [InputMonitor isAccessibilityGranted];
    UpdateManager *updater = [UpdateManager sharedManager];
    
    // 1. App Header: Title & Version
    NSString *appVersion = [UpdateManager currentAppVersion];
    NSMenuItem *titleItem = [[NSMenuItem alloc] initWithTitle:@"Clackity" action:nil keyEquivalent:@""];
    titleItem.attributedTitle = [[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"Clackity  v%@", appVersion]
                                                                attributes:@{NSFontAttributeName: [NSFont boldSystemFontOfSize:13]}];
    [_menu addItem:titleItem];
    
    // 2. Status / Cleaning / Headphone / Music / Meeting / Gaming Mode Indicator
    AppDelegate *delegate = (AppDelegate *)[NSApp delegate];
    if (hasAccess) {
        if (delegate.cleaningModeEnabled) {
            NSMenuItem *cleanNotice = [[NSMenuItem alloc] initWithTitle:@"🧼 Keyboard Cleaning Mode (Keys Locked)" action:nil keyEquivalent:@""];
            cleanNotice.attributedTitle = [[NSAttributedString alloc] initWithString:NSLocalizedString(@"🧼 Keyboard Cleaning Mode Active", @"Menu status cleaning mode")
                                                                           attributes:@{
                NSForegroundColorAttributeName: [NSColor systemTealColor],
                NSFontAttributeName: [NSFont boldSystemFontOfSize:11]
            }];
            [_menu addItem:cleanNotice];
        } else if (audio.isGamingMuted) {
            NSMenuItem *gameNotice = [[NSMenuItem alloc] initWithTitle:@"🎮 Gaming Mode Active (Silenced)" action:nil keyEquivalent:@""];
            gameNotice.attributedTitle = [[NSAttributedString alloc] initWithString:NSLocalizedString(@"🎮 Gaming Mode Active (Silenced)", @"Menu status gaming mode")
                                                                         attributes:@{
                NSForegroundColorAttributeName: [NSColor systemPurpleColor],
                NSFontAttributeName: [NSFont boldSystemFontOfSize:11]
            }];
            [_menu addItem:gameNotice];
        } else if (audio.isMeetingMuted) {
            NSMenuItem *muteNotice = [[NSMenuItem alloc] initWithTitle:@"🔇 Muted (Meeting in Foreground)" action:nil keyEquivalent:@""];
            muteNotice.attributedTitle = [[NSAttributedString alloc] initWithString:NSLocalizedString(@"🔇 Muted (Meeting Active)", @"Menu status meeting muted")
                                                                         attributes:@{
                NSForegroundColorAttributeName: [NSColor systemOrangeColor],
                NSFontAttributeName: [NSFont boldSystemFontOfSize:11]
            }];
            [_menu addItem:muteNotice];
        } else if (audio.isMusicMuted) {
            NSString *mediaName = [MediaPlaybackMonitor sharedMonitor].activeMediaAppName ?: @"Media";
            NSMenuItem *musicNotice = [[NSMenuItem alloc] initWithTitle:@"🎵 Muted (Music Playing)" action:nil keyEquivalent:@""];
            musicNotice.attributedTitle = [[NSAttributedString alloc] initWithString:[NSString stringWithFormat:NSLocalizedString(@"🎵 Muted (%@ Playing)", @"Menu status music muted"), mediaName]
                                                                          attributes:@{
                NSForegroundColorAttributeName: [NSColor systemIndigoColor],
                NSFontAttributeName: [NSFont boldSystemFontOfSize:11]
            }];
            [_menu addItem:musicNotice];
        } else if (audio.isHeadphoneMuted) {
            NSMenuItem *hpNotice = [[NSMenuItem alloc] initWithTitle:@"🎧 Muted (No Headphones)" action:nil keyEquivalent:@""];
            hpNotice.attributedTitle = [[NSAttributedString alloc] initWithString:NSLocalizedString(@"🎧 Muted (Headphone-Only Mode)", @"Menu status headphone filter")
                                                                       attributes:@{
                NSForegroundColorAttributeName: [NSColor secondaryLabelColor],
                NSFontAttributeName: [NSFont boldSystemFontOfSize:11]
            }];
            [_menu addItem:hpNotice];
        } else if (audio.masterVolume <= 0.001f || !audio.keySoundsEnabled) {
            NSMenuItem *muteNotice = [[NSMenuItem alloc] initWithTitle:@"🔇 Typing Sounds Muted" action:nil keyEquivalent:@""];
            muteNotice.attributedTitle = [[NSAttributedString alloc] initWithString:NSLocalizedString(@"🔇 Audio Muted", @"Menu status muted")
                                                                         attributes:@{
                NSForegroundColorAttributeName: [NSColor secondaryLabelColor],
                NSFontAttributeName: [NSFont systemFontOfSize:11]
            }];
            [_menu addItem:muteNotice];
        } else {
            NSMenuItem *status = [[NSMenuItem alloc] initWithTitle:@"● Ready & Listening" action:nil keyEquivalent:@""];
            status.attributedTitle = [[NSAttributedString alloc] initWithString:NSLocalizedString(@"● Ready & Listening", @"Menu status ready")
                                                                     attributes:@{NSForegroundColorAttributeName: [NSColor systemGreenColor],
                                                                                  NSFontAttributeName: [NSFont systemFontOfSize:11]}];
            [_menu addItem:status];
        }
    } else {
        NSMenuItem *warning = [[NSMenuItem alloc] initWithTitle:@"⚠️ Grant Accessibility Permission..."
                                                         action:@selector(openAccessibilitySettings:)
                                                  keyEquivalent:@""];
        warning.target = self;
        warning.attributedTitle = [[NSAttributedString alloc] initWithString:@"⚠️ Enable Accessibility (Click Here)"
                                                                  attributes:@{NSForegroundColorAttributeName: [NSColor systemOrangeColor],
                                                                               NSFontAttributeName: [NSFont boldSystemFontOfSize:12]}];
        [_menu addItem:warning];
    }
    
    // Update banner if new release detected
    if (updater.latestRelease && updater.latestRelease.isNewerVersion) {
        NSMenuItem *updateBanner = [[NSMenuItem alloc] initWithTitle:[NSString stringWithFormat:@"✨ Update Available (v%@)...", updater.latestRelease.version]
                                                              action:@selector(installAvailableUpdate:)
                                                       keyEquivalent:@""];
        updateBanner.target = self;
        updateBanner.attributedTitle = [[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"✨ Update to v%@...", updater.latestRelease.version]
                                                                       attributes:@{
            NSForegroundColorAttributeName: [NSColor systemBlueColor],
            NSFontAttributeName: [NSFont boldSystemFontOfSize:12]
        }];
        [_menu addItem:updateBanner];
    }
    
    [_menu addItem:[NSMenuItem separatorItem]];
    
    // 3. Quick Switch Profiles Submenu
    NSString *currentProfileName = audio.customPack ? [NSString stringWithFormat:@"📁 %@", audio.customPack.name] : [SoundSynthesizer nameForProfile:audio.currentProfile];
    NSMenuItem *profileSubmenuItem = [[NSMenuItem alloc] initWithTitle:[NSString stringWithFormat:@"Switch: %@", currentProfileName] action:nil keyEquivalent:@""];
    NSMenu *profileMenu = [[NSMenu alloc] initWithTitle:@"Switch Profiles"];
    
    // 1. Studio Mechanical Switch Recordings (Keyboard Packs)
    NSArray<CustomSoundPack *> *customPacks = [SoundPackManager sharedManager].keyboardPacks;
    if (customPacks.count > 0) {
        NSMenuItem *customHeader = [[NSMenuItem alloc] initWithTitle:@"STUDIO MECHANICAL SWITCHES (AUTHENTIC)" action:nil keyEquivalent:@""];
        customHeader.enabled = NO;
        customHeader.attributedTitle = [[NSAttributedString alloc] initWithString:@"STUDIO MECHANICAL SWITCHES (AUTHENTIC)"
                                                                     attributes:@{
            NSFontAttributeName: [NSFont boldSystemFontOfSize:10],
            NSForegroundColorAttributeName: [NSColor systemBlueColor]
        }];
        [profileMenu addItem:customHeader];
        
        for (CustomSoundPack *pack in customPacks) {
            NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:[NSString stringWithFormat:@"🎙️ %@", pack.name]
                                                          action:@selector(selectCustomPack:)
                                                   keyEquivalent:@""];
            item.target = self;
            item.representedObject = pack;
            item.state = (audio.customPack && [audio.customPack.name isEqualToString:pack.name]) ? NSControlStateValueOn : NSControlStateValueOff;
            [profileMenu addItem:item];
        }
        [profileMenu addItem:[NSMenuItem separatorItem]];
    }
    
    NSArray *profileGroups = @[
        @{@"header": @"SYNTHESIZED LINEAR", @"items": @[
            @(ClackitySoundProfileGateronOilKing),
            @(ClackitySoundProfileAlpaca),
            @(ClackitySoundProfileNKCream),
            @(ClackitySoundProfileCherryMXBlack)
        ]},
        @{@"header": @"SYNTHESIZED TACTILE", @"items": @[
            @(ClackitySoundProfileBobaU4T),
            @(ClackitySoundProfileHolyPanda),
            @(ClackitySoundProfileAppleALPS)
        ]},
        @{@"header": @"CLICKY & SPRING", @"items": @[
            @(ClackitySoundProfileKailhBoxWhite),
            @(ClackitySoundProfileModelM)
        ]},
        @{@"header": @"ELECTRO-CAPACITIVE", @"items": @[
            @(ClackitySoundProfileTopre)
        ]},
        @{@"header": @"RETRO & NOVELTY", @"items": @[
            @(ClackitySoundProfileTypewriter),
            @(ClackitySoundProfilePop)
        ]}
    ];
    
    for (NSDictionary *group in profileGroups) {
        NSMenuItem *headerItem = [[NSMenuItem alloc] initWithTitle:group[@"header"] action:nil keyEquivalent:@""];
        headerItem.enabled = NO;
        headerItem.attributedTitle = [[NSAttributedString alloc] initWithString:group[@"header"]
                                                                     attributes:@{
            NSFontAttributeName: [NSFont boldSystemFontOfSize:10],
            NSForegroundColorAttributeName: [NSColor secondaryLabelColor]
        }];
        [profileMenu addItem:headerItem];
        
        for (NSNumber *num in group[@"items"]) {
            ClackitySoundProfile prof = (ClackitySoundProfile)[num integerValue];
            NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:[SoundSynthesizer nameForProfile:prof]
                                                          action:@selector(selectProfile:)
                                                   keyEquivalent:@""];
            item.target = self;
            item.tag = prof;
            item.toolTip = [SoundSynthesizer subtitleForProfile:prof];
            item.state = (audio.customPack == nil && audio.currentProfile == prof) ? NSControlStateValueOn : NSControlStateValueOff;
            [profileMenu addItem:item];
        }
    }
    
    [profileMenu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *downloadPacksItem = [[NSMenuItem alloc] initWithTitle:@"⬇️  Download Sound Packs..." action:@selector(openSoundPacksStore:) keyEquivalent:@""];
    downloadPacksItem.target = self;
    [profileMenu addItem:downloadPacksItem];
    
    profileSubmenuItem.submenu = profileMenu;
    [_menu addItem:profileSubmenuItem];

    // 3.5 Mouse Sound Submenu (Independent Mouse Packs & Synthesized Profiles)
    NSString *currentMouseName = audio.customMousePack ? [NSString stringWithFormat:@"🖱️ %@", audio.customMousePack.name] : [SoundSynthesizer nameForMouseProfile:audio.currentMouseProfile];
    NSMenuItem *mouseSubmenuItem = [[NSMenuItem alloc] initWithTitle:[NSString stringWithFormat:@"Mouse: %@", currentMouseName] action:nil keyEquivalent:@""];
    NSMenu *mouseMenu = [[NSMenu alloc] initWithTitle:@"Mouse Sound"];
    NSArray<CustomSoundPack *> *mousePacks = [SoundPackManager sharedManager].mousePacks;
    if (mousePacks.count > 0) {
        for (CustomSoundPack *mPack in mousePacks) {
            NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:[NSString stringWithFormat:@"🖱️ %@", mPack.name]
                                                          action:@selector(selectCustomMousePack:)
                                                   keyEquivalent:@""];
            item.target = self;
            item.representedObject = mPack;
            item.state = (audio.customMousePack && [audio.customMousePack.name isEqualToString:mPack.name]) ? NSControlStateValueOn : NSControlStateValueOff;
            [mouseMenu addItem:item];
        }
        [mouseMenu addItem:[NSMenuItem separatorItem]];
    }
    for (NSNumber *num in [SoundSynthesizer allMouseProfiles]) {
        ClackityMouseProfile prof = (ClackityMouseProfile)num.integerValue;
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:[SoundSynthesizer nameForMouseProfile:prof]
                                                      action:@selector(selectMouseProfile:)
                                               keyEquivalent:@""];
        item.target = self;
        item.tag = prof;
        item.state = (audio.customMousePack == nil && audio.currentMouseProfile == prof) ? NSControlStateValueOn : NSControlStateValueOff;
        [mouseMenu addItem:item];
    }
    mouseSubmenuItem.submenu = mouseMenu;
    [_menu addItem:mouseSubmenuItem];

    // 3.6 Audio Output Device Submenu
    AudioDeviceManager *adm = [AudioDeviceManager sharedManager];
    NSString *outLabel = adm.selectedDeviceUID.length > 0 ? adm.activeDeviceName : [NSString stringWithFormat:@"System Default (%@)", adm.activeDeviceName ?: @"Auto"];
    NSMenuItem *outSubmenuItem = [[NSMenuItem alloc] initWithTitle:[NSString stringWithFormat:@"Output: %@", outLabel] action:nil keyEquivalent:@""];
    NSMenu *outMenu = [[NSMenu alloc] initWithTitle:@"Audio Output"];
    NSMenuItem *sysDefaultItem = [[NSMenuItem alloc] initWithTitle:@"System Default" action:@selector(selectOutputDevice:) keyEquivalent:@""];
    sysDefaultItem.target = self;
    sysDefaultItem.representedObject = @"";
    sysDefaultItem.state = (adm.selectedDeviceUID.length == 0) ? NSControlStateValueOn : NSControlStateValueOff;
    [outMenu addItem:sysDefaultItem];
    [outMenu addItem:[NSMenuItem separatorItem]];
    for (AudioOutputDeviceInfo *dev in adm.availableOutputDevices) {
        NSString *prefix = dev.isHeadphones ? @"🎧 " : @"🔊 ";
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:[prefix stringByAppendingString:dev.name]
                                                      action:@selector(selectOutputDevice:)
                                               keyEquivalent:@""];
        item.target = self;
        item.representedObject = dev.uid;
        item.state = [adm.selectedDeviceUID isEqualToString:dev.uid] ? NSControlStateValueOn : NSControlStateValueOff;
        [outMenu addItem:item];
    }
    outSubmenuItem.submenu = outMenu;
    [_menu addItem:outSubmenuItem];
    
    // 4. Quick Volume Submenu
    int volPercent = (int)roundf(audio.masterVolume * 100);
    NSMenuItem *volSubmenuItem = [[NSMenuItem alloc] initWithTitle:[NSString stringWithFormat:@"Volume: %d%%", volPercent] action:nil keyEquivalent:@""];
    NSMenu *volMenu = [[NSMenu alloc] initWithTitle:@"Volume"];
    NSArray *volumeSteps = @[
        @{@"title": @"100% (Full)", @"vol": @(1.0f)},
        @{@"title": @"85% (Default)", @"vol": @(0.85f)},
        @{@"title": @"70% (Balanced)", @"vol": @(0.70f)},
        @{@"title": @"50% (Subtle)", @"vol": @(0.50f)},
        @{@"title": @"25% (Quiet)", @"vol": @(0.25f)},
        @{@"title": @"Mute (0%)", @"vol": @(0.0f)}
    ];
    for (NSDictionary *dict in volumeSteps) {
        float val = [dict[@"vol"] floatValue];
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:dict[@"title"]
                                                      action:@selector(selectVolume:)
                                               keyEquivalent:@""];
        item.target = self;
        item.representedObject = dict[@"vol"];
        BOOL isMatch = fabs(audio.masterVolume - val) < 0.05f;
        item.state = isMatch ? NSControlStateValueOn : NSControlStateValueOff;
        [volMenu addItem:item];
    }
    volSubmenuItem.submenu = volMenu;
    [_menu addItem:volSubmenuItem];
    
    // 5. Quick Mute, Headphone-Only, Music Aware, Gaming, & Cleaning Mode Toggles
    InputMonitor *im = [InputMonitor sharedMonitor];
    NSString *muteSc = [InputMonitor displayStringForKeyCode:im.muteShortcutKeyCode modifiers:im.muteShortcutModifiers];
    NSString *muteTitle = (im.muteShortcutKeyCode >= 0) ? [NSString stringWithFormat:@"Mute Audio (%@)", muteSc] : @"Mute Audio";
    NSMenuItem *muteItem = [[NSMenuItem alloc] initWithTitle:muteTitle
                                                      action:@selector(toggleMuteAudio:)
                                               keyEquivalent:@""];
    muteItem.target = self;
    muteItem.state = (!audio.keySoundsEnabled || audio.masterVolume <= 0.001f || audio.isMeetingMuted || audio.isGamingMuted) ? NSControlStateValueOn : NSControlStateValueOff;
    [_menu addItem:muteItem];

    NSMenuItem *hpItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"🎧 Headphone-Only Mode", @"Menu item headphone only")
                                                    action:@selector(toggleHeadphoneOnly:)
                                             keyEquivalent:@""];
    hpItem.target = self;
    hpItem.state = adm.headphoneOnlyModeEnabled ? NSControlStateValueOn : NSControlStateValueOff;
    [_menu addItem:hpItem];

    NSMenuItem *musicItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"🎵 Music Aware Auto-Mute", @"Menu item music aware")
                                                       action:@selector(toggleMusicAware:)
                                                keyEquivalent:@""];
    musicItem.target = self;
    musicItem.state = [MediaPlaybackMonitor sharedMonitor].musicAwareEnabled ? NSControlStateValueOn : NSControlStateValueOff;
    [_menu addItem:musicItem];

    NSMenuItem *gamingItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"🎮 Gaming Mode (Mute All)", @"Menu item gaming mode")
                                                        action:@selector(toggleGamingMode:)
                                                 keyEquivalent:@"g"];
    gamingItem.target = self;
    gamingItem.state = delegate.manualGamingModeEnabled ? NSControlStateValueOn : NSControlStateValueOff;
    [_menu addItem:gamingItem];

    NSMenuItem *cleanItem = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"🧼 Keyboard Cleaning Mode", @"Menu item cleaning mode")
                                                       action:@selector(toggleCleaningMode:)
                                                keyEquivalent:@""];
    cleanItem.target = self;
    cleanItem.state = delegate.cleaningModeEnabled ? NSControlStateValueOn : NSControlStateValueOff;
    [_menu addItem:cleanItem];
    
    [_menu addItem:[NSMenuItem separatorItem]];
    
    // 5.5 Download Sound Packs...
    NSMenuItem *downloadMenuItem = [[NSMenuItem alloc] initWithTitle:@"Download Sound Packs..."
                                                              action:@selector(openSoundPacksStore:)
                                                       keyEquivalent:@"d"];
    downloadMenuItem.target = self;
    [_menu addItem:downloadMenuItem];
    
    // 6. Settings... (Cmd + Comma)
    NSMenuItem *settingsItem = [[NSMenuItem alloc] initWithTitle:@"Settings..."
                                                          action:@selector(openSettings:)
                                                   keyEquivalent:@","];
    settingsItem.target = self;
    [_menu addItem:settingsItem];
    
    [_menu addItem:[NSMenuItem separatorItem]];
    
    // 7. Quit Clackity
    NSMenuItem *quitItem = [[NSMenuItem alloc] initWithTitle:@"Quit Clackity"
                                                      action:@selector(quitApp:)
                                               keyEquivalent:@"q"];
    quitItem.target = self;
    [_menu addItem:quitItem];
}

#pragma mark - Actions

- (void)selectProfile:(NSMenuItem *)sender {
    AudioEngine *audio = [AudioEngine sharedEngine];
    audio.customPack = nil;
    audio.currentProfile = (ClackitySoundProfile)sender.tag;
    [[NSUserDefaults standardUserDefaults] setInteger:sender.tag forKey:@"selectedProfile"];
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:@"selectedCustomPack"];
    [self rebuildMenu];
    
    // Play a preview clack of the chosen profile
    [audio playKeyWithCategory:ClackityKeyCategoryEnter isKeyUp:NO];
}

- (void)selectCustomPack:(NSMenuItem *)sender {
    CustomSoundPack *pack = sender.representedObject;
    AudioEngine *audio = [AudioEngine sharedEngine];
    audio.customPack = pack;
    [[NSUserDefaults standardUserDefaults] setObject:pack.name forKey:@"selectedCustomPack"];
    [self rebuildMenu];
    
    [audio playKeyWithCategory:ClackityKeyCategoryEnter isKeyUp:NO];
}

- (void)selectVolume:(NSMenuItem *)sender {
    float vol = [sender.representedObject floatValue];
    AudioEngine *audio = [AudioEngine sharedEngine];
    audio.masterVolume = vol;
    [[NSUserDefaults standardUserDefaults] setFloat:vol forKey:@"masterVolume"];
    [self rebuildMenu];
    
    [audio playKeyWithCategory:ClackityKeyCategoryStandard isKeyUp:NO];
}

- (void)toggleMuteAudio:(id)sender {
    [[AudioEngine sharedEngine] toggleMute];
    [self rebuildMenu];
}

- (void)toggleGamingMode:(id)sender {
    AppDelegate *del = (AppDelegate *)[NSApp delegate];
    del.manualGamingModeEnabled = !del.manualGamingModeEnabled;
    [[NSUserDefaults standardUserDefaults] setBool:del.manualGamingModeEnabled forKey:@"manualGamingMode"];
    [del refreshGamingModeForApp:nil];
    [self rebuildMenu];
}

- (void)selectMouseProfile:(NSMenuItem *)sender {
    AudioEngine *audio = [AudioEngine sharedEngine];
    audio.customMousePack = nil;
    audio.currentMouseProfile = (ClackityMouseProfile)sender.tag;
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:@"selectedMousePack"];
    [self rebuildMenu];
    [audio playMouseClick:NO isUp:NO];
}

- (void)selectCustomMousePack:(NSMenuItem *)sender {
    CustomSoundPack *pack = sender.representedObject;
    AudioEngine *audio = [AudioEngine sharedEngine];
    audio.customMousePack = pack;
    [[NSUserDefaults standardUserDefaults] setObject:pack.name forKey:@"selectedMousePack"];
    [self rebuildMenu];
    [audio playMouseClick:NO isUp:NO];
}

- (void)selectOutputDevice:(NSMenuItem *)sender {
    NSString *uid = sender.representedObject;
    [AudioDeviceManager sharedManager].selectedDeviceUID = (uid.length > 0) ? uid : nil;
    [self rebuildMenu];
}

- (void)toggleHeadphoneOnly:(id)sender {
    AudioDeviceManager *adm = [AudioDeviceManager sharedManager];
    adm.headphoneOnlyModeEnabled = !adm.headphoneOnlyModeEnabled;
    [self rebuildMenu];
}

- (void)toggleMusicAware:(id)sender {
    MediaPlaybackMonitor *mm = [MediaPlaybackMonitor sharedMonitor];
    mm.musicAwareEnabled = !mm.musicAwareEnabled;
    [self rebuildMenu];
}

- (void)toggleCleaningMode:(id)sender {
    AppDelegate *del = (AppDelegate *)[NSApp delegate];
    [del setCleaningModeEnabled:!del.cleaningModeEnabled];
    [self rebuildMenu];
}

- (void)openSettings:(id)sender {
    [[SettingsWindowController sharedController] showSettingsWindow:nil];
}

- (void)openSoundPacksStore:(id)sender {
    SettingsWindowController *settings = [SettingsWindowController sharedController];
    [settings showSettingsWindow:sender];
    [settings selectTabAtIndex:4];
}

- (void)openAccessibilitySettings:(id)sender {
    [InputMonitor openAccessibilitySettings];
}

- (void)installAvailableUpdate:(id)sender {
    UpdateManager *updater = [UpdateManager sharedManager];
    if (updater.latestRelease) {
        [updater showUpdatePromptForRelease:updater.latestRelease];
    } else {
        [updater checkForUpdatesUserInitiated:YES];
    }
}

- (void)quitApp:(id)sender {
    [NSApp terminate:nil];
}

- (void)updateStatusItemTitle {
    dispatch_async(dispatch_get_main_queue(), ^{
        AppDelegate *delegate = (AppDelegate *)[NSApp delegate];
        self->_statusItem.button.image = [self statusItemIcon];
        if (delegate.menuBarDisplayStyle == 1) {
            NSUInteger count = delegate.sessionClackCount;
            NSString *countStr;
            if (count >= 1000) countStr = [NSString stringWithFormat:@"%.1fk", count / 1000.0];
            else countStr = [NSString stringWithFormat:@"%lu", (unsigned long)count];
            
            self->_statusItem.button.title = [NSString stringWithFormat:@" %@", countStr];
            self->_statusItem.button.imagePosition = NSImageLeft;
        } else if (delegate.menuBarDisplayStyle == 2) {
            self->_statusItem.button.title = [NSString stringWithFormat:@" %lu wpm", (unsigned long)delegate.currentWPM];
            self->_statusItem.button.imagePosition = NSImageLeft;
        } else {
            self->_statusItem.button.title = @"";
            self->_statusItem.button.imagePosition = NSImageOnly;
        }
    });
}

- (void)updateStatusItem {
    [self updateStatusItemTitle];
}

@end
