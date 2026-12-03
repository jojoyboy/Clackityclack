#import "CLIServer.h"
#import "AppDelegate.h"
#import "AudioEngine.h"
#import "AudioDeviceManager.h"
#import "MediaPlaybackMonitor.h"
#import "SoundPackManager.h"
#import "SoundSynthesizer.h"
#import "AppProfileManager.h"
#import "HapticEngine.h"
#import "InputMonitor.h"
#import "MenuBarController.h"
#import "SettingsWindowController.h"
#import <sys/socket.h>
#import <sys/un.h>
#import <unistd.h>

static BOOL ClackityResolveBoolState(NSString * _Nullable raw, BOOL current) {
    NSString *s = raw.lowercaseString;
    if (s.length == 0 || [s isEqualToString:@"toggle"]) return !current;
    if ([s isEqualToString:@"on"] || [s isEqualToString:@"true"] || [s isEqualToString:@"1"] || [s isEqualToString:@"enable"]) return YES;
    if ([s isEqualToString:@"off"] || [s isEqualToString:@"false"] || [s isEqualToString:@"0"] || [s isEqualToString:@"disable"]) return NO;
    return !current;
}

@implementation CLIServer {
    int _listenFD;
    dispatch_queue_t _acceptQueue;
    dispatch_source_t _acceptSource;
}

+ (instancetype)sharedServer {
    static CLIServer *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[CLIServer alloc] init];
    });
    return instance;
}

+ (NSString *)socketPath {
    NSString *appSupport = [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES) firstObject];
    NSString *dir = [appSupport stringByAppendingPathComponent:@"Clackity"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return [dir stringByAppendingPathComponent:@"clackity.sock"];
}

- (void)start {
    if (_listenFD > 0) return;

    NSString *sockPath = [CLIServer socketPath];
    unlink([sockPath fileSystemRepresentation]);

    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return;

    struct sockaddr_un addr;
    memset(&addr, 0, sizeof(addr));
    addr.sun_family = AF_UNIX;
    if (strlen([sockPath fileSystemRepresentation]) >= sizeof(addr.sun_path)) {
        close(fd);
        return;
    }
    strlcpy(addr.sun_path, [sockPath fileSystemRepresentation], sizeof(addr.sun_path));

    if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) < 0 || listen(fd, 16) < 0) {
        close(fd);
        return;
    }

    _listenFD = fd;
    _acceptQueue = dispatch_queue_create("com.clackity.cli-server", DISPATCH_QUEUE_CONCURRENT);
    _acceptSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)fd, 0, _acceptQueue);

    __weak typeof(self) weakSelf = self;
    dispatch_source_set_event_handler(_acceptSource, ^{
        int clientFD = accept(fd, NULL, NULL);
        if (clientFD >= 0) {
            [weakSelf handleClientSocket:clientFD];
        }
    });
    dispatch_resume(_acceptSource);
}

- (void)stop {
    if (_acceptSource) {
        dispatch_source_cancel(_acceptSource);
        _acceptSource = nil;
    }
    if (_listenFD > 0) {
        close(_listenFD);
        _listenFD = -1;
    }
    unlink([[CLIServer socketPath] fileSystemRepresentation]);
}

- (void)handleClientSocket:(int)clientFD {
    char buf[4096];
    ssize_t n = read(clientFD, buf, sizeof(buf) - 1);
    if (n <= 0) {
        close(clientFD);
        return;
    }
    buf[n] = '\0';
    NSString *raw = [[NSString stringWithUTF8String:buf] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSArray<NSString *> *parts = [raw componentsSeparatedByString:@"\t"];
    NSString *cmd = parts.firstObject ?: @"";
    NSString *arg1 = parts.count > 1 ? parts[1] : nil;
    NSString *arg2 = parts.count > 2 ? parts[2] : nil;

    __block NSString *response = @"";
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_main_queue(), ^{
        response = [self executeCommand:cmd arg1:arg1 arg2:arg2];
        dispatch_semaphore_signal(sem);
    });
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)));

    NSData *outData = [[response stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
    if (outData.length > 0) {
        write(clientFD, outData.bytes, outData.length);
    }
    close(clientFD);
}

- (NSString *)jsonStringForObject:(id)obj {
    NSData *data = [NSJSONSerialization dataWithJSONObject:obj options:NSJSONWritingPrettyPrinted error:nil];
    if (!data) return @"{}";
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"{}";
}

- (NSString *)executeCommand:(NSString *)rawCmd arg1:(nullable NSString *)arg1 arg2:(nullable NSString *)arg2 {
    NSString *cmd = rawCmd.lowercaseString;
    if (cmd.length == 0) return @"{\"error\":\"empty command\"}";

    AudioEngine *audio = [AudioEngine sharedEngine];
    AppDelegate *appDel = (AppDelegate *)[NSApp delegate];
    AudioDeviceManager *adm = [AudioDeviceManager sharedManager];
    MediaPlaybackMonitor *media = [MediaPlaybackMonitor sharedMonitor];

    if ([cmd isEqualToString:@"status"]) {
        NSString *activeKB = audio.customPack ? audio.customPack.name : [SoundSynthesizer nameForProfile:audio.currentProfile];
        NSString *activeMouse = audio.customMousePack ? audio.customMousePack.name : [SoundSynthesizer nameForMouseProfile:audio.currentMouseProfile];
        return [self jsonStringForObject:@{
            @"enabled": @(audio.keySoundsEnabled),
            @"effectivelyMuted": @(audio.isEffectivelyMuted),
            @"activeSoundpack": activeKB ?: @"",
            @"activeMousepack": activeMouse ?: @"",
            @"volume": @(roundf(audio.masterVolume * 100.0f)),
            @"cleaningMode": @(appDel.cleaningModeEnabled),
            @"gamingMode": @(appDel.manualGamingModeEnabled),
            @"musicAware": @(media.musicAwareEnabled),
            @"musicMuted": @(audio.isMusicMuted),
            @"headphoneOnly": @(adm.headphoneOnlyModeEnabled),
            @"headphonesConnected": @(adm.isCurrentDeviceHeadphones),
            @"outputDevice": adm.activeDeviceName ?: @"System Default",
            @"latencyFrames": @([AudioDeviceManager bufferFramesForLatencyTier:adm.latencyTier]),
            @"idleSleep": @(audio.idleSleepEnabled),
            @"engineSleeping": @(audio.isEngineSleeping),
            @"pitchVariation": @(roundf(audio.pitchVariation * 100.0f)),
            @"spatialWidth": @(audio.spatialWidth),
            @"wpm": @(appDel.currentWPM),
            @"sessionClacks": @(appDel.sessionClackCount)
        }];
    }

    if ([cmd isEqualToString:@"ls"] || [cmd isEqualToString:@"list"]) {
        [[SoundPackManager sharedManager] rescanPacks];
        NSMutableArray *kbCustom = [NSMutableArray array];
        for (CustomSoundPack *p in [SoundPackManager sharedManager].keyboardPacks) {
            [kbCustom addObject:@{@"name": p.name ?: @"", @"uuid": p.packUUID ?: @"", @"type": @"custom"}];
        }
        NSMutableArray *kbSynth = [NSMutableArray array];
        for (NSNumber *num in [SoundSynthesizer allProfiles]) {
            [kbSynth addObject:[SoundSynthesizer nameForProfile:(ClackitySoundProfile)num.integerValue]];
        }
        NSMutableArray *mousePacks = [NSMutableArray array];
        for (CustomSoundPack *p in [SoundPackManager sharedManager].mousePacks) {
            [mousePacks addObject:@{@"name": p.name ?: @"", @"uuid": p.packUUID ?: @"", @"type": @"custom"}];
        }
        NSMutableArray *mouseSynth = [NSMutableArray array];
        for (NSNumber *num in [SoundSynthesizer allMouseProfiles]) {
            [mouseSynth addObject:[SoundSynthesizer nameForMouseProfile:(ClackityMouseProfile)num.integerValue]];
        }
        return [self jsonStringForObject:@{
            @"keyboardPacks": kbCustom,
            @"synthesizedSwitches": kbSynth,
            @"mousePacks": mousePacks,
            @"synthesizedMice": mouseSynth
        }];
    }

    if ([cmd isEqualToString:@"enable"] || [cmd isEqualToString:@"unmute"] ||
        [cmd isEqualToString:@"disable"] || [cmd isEqualToString:@"mute"] ||
        [cmd isEqualToString:@"toggle"] || [cmd isEqualToString:@"toggle-mute"] ||
        [cmd isEqualToString:@"set-enabled"]) {
        BOOL next = !audio.keySoundsEnabled;
        if ([cmd isEqualToString:@"enable"] || [cmd isEqualToString:@"unmute"]) next = YES;
        else if ([cmd isEqualToString:@"disable"] || [cmd isEqualToString:@"mute"]) next = NO;
        else if ([cmd isEqualToString:@"set-enabled"]) next = ClackityResolveBoolState(arg1, audio.keySoundsEnabled);

        audio.keySoundsEnabled = next;
        [[NSUserDefaults standardUserDefaults] setBool:next forKey:@"keySoundsEnabled"];
        [[MenuBarController sharedController] updateStatusItem];
        return next ? @"ok: enabled" : @"ok: muted";
    }

    if ([cmd isEqualToString:@"switch"] || [cmd isEqualToString:@"set-soundpack"]) {
        if (arg1.length == 0) return @"error: missing soundpack name or uuid";
        NSString *target = arg1;
        for (CustomSoundPack *p in [SoundPackManager sharedManager].keyboardPacks) {
            if (p.packUUID.length > 0 && [p.packUUID caseInsensitiveCompare:target] == NSOrderedSame) {
                target = p.name;
                break;
            }
        }
        BOOL ok = [[AppProfileManager sharedManager] switchToProfileNamed:target isAutoSwitch:NO];
        [[MenuBarController sharedController] updateStatusItem];
        return ok ? [NSString stringWithFormat:@"ok: switched to %@", target] : [NSString stringWithFormat:@"error: pack not found (%@)", target];
    }

    if ([cmd isEqualToString:@"mouse"] || [cmd isEqualToString:@"set-mousepack"]) {
        if (arg1.length == 0) return @"error: missing mouse pack name";
        BOOL ok = [appDel selectMouseProfileOrPackNamed:arg1];
        return ok ? [NSString stringWithFormat:@"ok: mouse set to %@", arg1] : [NSString stringWithFormat:@"error: mouse pack not found (%@)", arg1];
    }

    if ([cmd isEqualToString:@"volume"] && arg1.length > 0) {
        float v = [arg1 floatValue];
        if (v > 1.0f) v /= 100.0f;
        v = fmaxf(0.0f, fminf(1.0f, v));
        audio.masterVolume = v;
        [[NSUserDefaults standardUserDefaults] setFloat:v forKey:@"masterVolume"];
        [[MenuBarController sharedController] updateStatusItem];
        return [NSString stringWithFormat:@"ok: volume %d%%", (int)roundf(v * 100.0f)];
    }

    if ([cmd isEqualToString:@"clean"] || [cmd isEqualToString:@"cleaning"]) {
        BOOL next = ClackityResolveBoolState(arg1, appDel.cleaningModeEnabled);
        [appDel setCleaningModeEnabled:next];
        return next ? @"ok: cleaning mode on" : @"ok: cleaning mode off";
    }

    if ([cmd isEqualToString:@"headphone-only"]) {
        BOOL next = ClackityResolveBoolState(arg1, adm.headphoneOnlyModeEnabled);
        adm.headphoneOnlyModeEnabled = next;
        [[MenuBarController sharedController] updateStatusItem];
        return next ? @"ok: headphone-only on" : @"ok: headphone-only off";
    }

    if ([cmd isEqualToString:@"music-aware"]) {
        BOOL next = ClackityResolveBoolState(arg1, media.musicAwareEnabled);
        media.musicAwareEnabled = next;
        [[MenuBarController sharedController] updateStatusItem];
        return next ? @"ok: music-aware on" : @"ok: music-aware off";
    }

    if ([cmd isEqualToString:@"gaming"]) {
        BOOL next = ClackityResolveBoolState(arg1, appDel.manualGamingModeEnabled);
        appDel.manualGamingModeEnabled = next;
        [[NSUserDefaults standardUserDefaults] setBool:next forKey:@"manualGamingMode"];
        [appDel refreshGamingModeForApp:nil];
        [[MenuBarController sharedController] updateStatusItem];
        return next ? @"ok: gaming mode on" : @"ok: gaming mode off";
    }

    if ([cmd isEqualToString:@"typewriter"]) {
        BOOL next = ClackityResolveBoolState(arg1, audio.typewriterModeEnabled);
        audio.typewriterModeEnabled = next;
        if (next) [audio playTypewriterCarriageReturn];
        return next ? @"ok: typewriter on" : @"ok: typewriter off";
    }

    if ([cmd isEqualToString:@"haptics"]) {
        HapticEngine *h = [HapticEngine sharedEngine];
        NSString *p = (arg1 ?: @"").lowercaseString;
        if ([p isEqualToString:@"off"] || [p isEqualToString:@"false"] || [p isEqualToString:@"0"]) {
            h.enabled = NO;
            return @"ok: haptics off";
        }
        if ([p isEqualToString:@"on"] || [p isEqualToString:@"true"] || [p isEqualToString:@"1"]) {
            h.enabled = YES;
            return @"ok: haptics on";
        }
        h.enabled = YES;
        if ([p containsString:@"subtle"]) h.intensity = ClackityHapticIntensitySubtle;
        else if ([p containsString:@"heavy"]) h.intensity = ClackityHapticIntensityHeavy;
        else h.intensity = ClackityHapticIntensityCrisp;
        [h triggerKeyHaptic];
        return [NSString stringWithFormat:@"ok: haptics %@", p.length ? p : @"crisp"];
    }

    if ([cmd isEqualToString:@"profile"]) {
        NSString *sub = (arg1 ?: @"").lowercaseString;
        if (arg2.length > 0 && arg1.length > 0) {
            if ([@[@"code", @"writing", @"chat", @"browser", @"default"] containsObject:sub]) {
                [[AppProfileManager sharedManager] setProfile:arg2 forCategory:sub];
            } else {
                [[AppProfileManager sharedManager] setProfile:arg2 forBundleId:arg1 appName:nil];
            }
            return [NSString stringWithFormat:@"ok: assigned %@ to %@", arg2, arg1];
        }
        BOOL next = ClackityResolveBoolState(sub, [AppProfileManager sharedManager].enabled);
        [AppProfileManager sharedManager].enabled = next;
        return next ? @"ok: app profiles enabled" : @"ok: app profiles disabled";
    }

    if ([cmd isEqualToString:@"devices"]) {
        NSMutableArray *devs = [NSMutableArray array];
        for (AudioOutputDeviceInfo *d in adm.availableOutputDevices) {
            [devs addObject:@{
                @"name": d.name ?: @"",
                @"uid": d.uid ?: @"",
                @"isHeadphones": @(d.isHeadphones),
                @"selected": @([adm.selectedDeviceUID isEqualToString:d.uid])
            }];
        }
        return [self jsonStringForObject:@{
            @"activeDevice": adm.activeDeviceName ?: @"System Default",
            @"selectedUID": adm.selectedDeviceUID ?: @"",
            @"devices": devs
        }];
    }

    if ([cmd isEqualToString:@"device"]) {
        if (arg1.length == 0 || [arg1.lowercaseString isEqualToString:@"default"] || [arg1.lowercaseString isEqualToString:@"system"]) {
            adm.selectedDeviceUID = nil;
            [[MenuBarController sharedController] updateStatusItem];
            return @"ok: output device set to System Default";
        }
        for (AudioOutputDeviceInfo *d in adm.availableOutputDevices) {
            if ([d.uid isEqualToString:arg1] || [d.name localizedCaseInsensitiveContainsString:arg1]) {
                adm.selectedDeviceUID = d.uid;
                [[MenuBarController sharedController] updateStatusItem];
                return [NSString stringWithFormat:@"ok: output device set to %@", d.name];
            }
        }
        return [NSString stringWithFormat:@"error: output device not found (%@)", arg1];
    }

    if ([cmd isEqualToString:@"latency"]) {
        NSString *t = (arg1 ?: @"").lowercaseString;
        if ([t containsString:@"ultra"] || [t isEqualToString:@"64"]) adm.latencyTier = ClackityLatencyUltraLow;
        else if ([t containsString:@"low"] || [t isEqualToString:@"128"]) adm.latencyTier = ClackityLatencyLow;
        else if ([t containsString:@"bal"] || [t isEqualToString:@"256"]) adm.latencyTier = ClackityLatencyBalanced;
        else if ([t containsString:@"power"] || [t isEqualToString:@"512"]) adm.latencyTier = ClackityLatencyPowerSaver;
        else return @"error: latency must be ultra|low|balanced|power";
        return [NSString stringWithFormat:@"ok: latency %u frames", [AudioDeviceManager bufferFramesForLatencyTier:adm.latencyTier]];
    }

    if ([cmd isEqualToString:@"pitch"]) {
        float p = [arg1 floatValue];
        if (p > 1.0f) p /= 100.0f;
        audio.pitchVariation = p;
        return [NSString stringWithFormat:@"ok: pitch variation %.0f%%", audio.pitchVariation * 100.0f];
    }

    if ([cmd isEqualToString:@"spatial"]) {
        float w = [arg1 floatValue];
        if (w > 2.0f) w /= 100.0f;
        audio.spatialWidth = w;
        return [NSString stringWithFormat:@"ok: spatial width %.0f%%", audio.spatialWidth * 100.0f];
    }

    if ([cmd isEqualToString:@"key-repeats"]) {
        InputMonitor *im = [InputMonitor sharedMonitor];
        BOOL next = !im.ignoreKeyRepeatsEnabled;
        NSString *s = (arg1 ?: @"").lowercaseString;
        if ([s isEqualToString:@"off"] || [s isEqualToString:@"ignore"]) next = YES;
        else if ([s isEqualToString:@"on"] || [s isEqualToString:@"allow"]) next = NO;
        im.ignoreKeyRepeatsEnabled = next;
        return next ? @"ok: held key repeats ignored" : @"ok: held key repeats allowed";
    }

    if ([cmd isEqualToString:@"settings"]) {
        [NSApp activateIgnoringOtherApps:YES];
        [[SettingsWindowController sharedController] showSettingsWindow:nil];
        return @"ok: opened settings";
    }

    return [NSString stringWithFormat:@"error: unknown command '%@'", cmd];
}

@end
