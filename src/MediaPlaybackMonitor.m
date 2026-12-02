#import "MediaPlaybackMonitor.h"
#import <CoreAudio/CoreAudio.h>
#import <AppKit/AppKit.h>
#import <dlfcn.h>

NSString * const ClackityMediaPlaybackDidChangeNotification = @"ClackityMediaPlaybackDidChangeNotification";
static NSString * const kPrefMusicAwareEnabled = @"musicAwareEnabled";

typedef void (*ClackityMRGetPlayingFunc)(dispatch_queue_t queue, void (^completion)(Boolean isPlaying));

@interface MediaPlaybackMonitor () {
    NSTimer *_pollTimer;
    BOOL _appleMusicPlaying;
    BOOL _spotifyPlaying;
    void *_mrHandle;
    ClackityMRGetPlayingFunc _mrGetPlaying;
    BOOL _mrReportedPlaying;
}
@property (nonatomic, assign, readwrite) BOOL isMediaPlaying;
@property (nonatomic, copy, readwrite, nullable) NSString *activeMediaAppName;
@end

@implementation MediaPlaybackMonitor

+ (instancetype)sharedMonitor {
    static MediaPlaybackMonitor *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[MediaPlaybackMonitor alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        NSUserDefaults *defs = [NSUserDefaults standardUserDefaults];
        [defs registerDefaults:@{ kPrefMusicAwareEnabled: @NO }];
        _musicAwareEnabled = [defs boolForKey:kPrefMusicAwareEnabled];

        _mrHandle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY);
        if (_mrHandle) {
            _mrGetPlaying = (ClackityMRGetPlayingFunc)dlsym(_mrHandle, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
        }
    }
    return self;
}

- (void)dealloc {
    [self stop];
    if (_mrHandle) {
        dlclose(_mrHandle);
        _mrHandle = NULL;
    }
}

- (void)setMusicAwareEnabled:(BOOL)musicAwareEnabled {
    _musicAwareEnabled = musicAwareEnabled;
    [[NSUserDefaults standardUserDefaults] setBool:musicAwareEnabled forKey:kPrefMusicAwareEnabled];
    if (musicAwareEnabled) {
        [self start];
        [self refreshNow];
    } else {
        [self stop];
        if (self.isMediaPlaying) {
            self.isMediaPlaying = NO;
            self.activeMediaAppName = nil;
            [[NSNotificationCenter defaultCenter] postNotificationName:ClackityMediaPlaybackDidChangeNotification object:self];
        }
    }
}

- (void)start {
    if (!self.musicAwareEnabled) return;
    if (_pollTimer) return;

    NSDistributedNotificationCenter *dnc = [NSDistributedNotificationCenter defaultCenter];
    [dnc addObserver:self selector:@selector(handleMusicNotification:) name:@"com.apple.Music.playerInfo" object:nil];
    [dnc addObserver:self selector:@selector(handleSpotifyNotification:) name:@"com.spotify.client.PlaybackStateChanged" object:nil];

    __weak typeof(self) weakSelf = self;
    _pollTimer = [NSTimer scheduledTimerWithTimeInterval:1.5 repeats:YES block:^(NSTimer * _Nonnull timer) {
        [weakSelf refreshNow];
    }];
    [self refreshNow];
}

- (void)stop {
    [[NSDistributedNotificationCenter defaultCenter] removeObserver:self];
    [_pollTimer invalidate];
    _pollTimer = nil;
    _appleMusicPlaying = NO;
    _spotifyPlaying = NO;
    _mrReportedPlaying = NO;
}

- (void)handleMusicNotification:(NSNotification *)note {
    NSString *state = note.userInfo[@"Player State"];
    _appleMusicPlaying = [state isEqualToString:@"Playing"];
    [self evaluatePlaybackState];
}

- (void)handleSpotifyNotification:(NSNotification *)note {
    NSString *state = note.userInfo[@"Player State"];
    _spotifyPlaying = [state isEqualToString:@"Playing"];
    [self evaluatePlaybackState];
}

- (nullable NSString *)runningAudioMediaAppName {
    AudioObjectPropertyAddress procListAddr = {
        kAudioHardwarePropertyProcessObjectList,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    if (!AudioObjectHasProperty(kAudioObjectSystemObject, &procListAddr)) {
        return nil;
    }

    UInt32 dataSize = 0;
    if (AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &procListAddr, 0, NULL, &dataSize) != noErr || dataSize == 0) {
        return nil;
    }

    UInt32 count = dataSize / sizeof(AudioObjectID);
    AudioObjectID *procs = (AudioObjectID *)malloc(dataSize);
    if (!procs) return nil;

    NSString *foundApp = nil;
    NSSet<NSString *> *mediaBundleIDs = [NSSet setWithObjects:
        @"com.apple.music",
        @"com.spotify.client",
        @"org.videolan.vlc",
        @"com.colliderli.iina",
        @"io.mpv",
        @"com.apple.quicktimeplayerx",
        @"com.apple.tv",
        @"com.apple.podcasts",
        @"com.tidal.desktop",
        @"com.amazon.music",
        @"tv.plex.player",
        @"tv.plex.plexamp",
        nil
    ];

    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &procListAddr, 0, NULL, &dataSize, procs) == noErr) {
        for (UInt32 i = 0; i < count; i++) {
            AudioObjectID procID = procs[i];

            AudioObjectPropertyAddress runningAddr = {
                kAudioProcessPropertyIsRunningOutput,
                kAudioObjectPropertyScopeGlobal,
                kAudioObjectPropertyElementMain
            };
            UInt32 isRunning = 0;
            UInt32 runSize = sizeof(UInt32);
            if (!AudioObjectHasProperty(procID, &runningAddr) ||
                AudioObjectGetPropertyData(procID, &runningAddr, 0, NULL, &runSize, &isRunning) != noErr ||
                !isRunning) {
                continue;
            }

            AudioObjectPropertyAddress bundleAddr = {
                kAudioProcessPropertyBundleID,
                kAudioObjectPropertyScopeGlobal,
                kAudioObjectPropertyElementMain
            };
            CFStringRef bundleCF = NULL;
            UInt32 bSize = sizeof(CFStringRef);
            if (AudioObjectHasProperty(procID, &bundleAddr) &&
                AudioObjectGetPropertyData(procID, &bundleAddr, 0, NULL, &bSize, &bundleCF) == noErr &&
                bundleCF) {
                NSString *bundleID = [(__bridge NSString *)bundleCF lowercaseString];
                CFRelease(bundleCF);
                if ([mediaBundleIDs containsObject:bundleID]) {
                    foundApp = bundleID;
                    break;
                }
            }
        }
    }
    free(procs);
    return foundApp;
}

- (void)refreshNow {
    if (!self.musicAwareEnabled) return;

    if (_mrGetPlaying) {
        __weak typeof(self) weakSelf = self;
        _mrGetPlaying(dispatch_get_main_queue(), ^(Boolean isPlaying) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) return;
            strongSelf->_mrReportedPlaying = (isPlaying != 0);
            [strongSelf evaluatePlaybackState];
        });
    } else {
        [self evaluatePlaybackState];
    }
}

- (void)evaluatePlaybackState {
    if (!self.musicAwareEnabled) return;

    NSString *coreAudioApp = [self runningAudioMediaAppName];

    // Verify Apple Music / Spotify aren't stale if closed
    if (_appleMusicPlaying) {
        if ([NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.apple.Music"].count == 0) {
            _appleMusicPlaying = NO;
        }
    }
    if (_spotifyPlaying) {
        if ([NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.spotify.client"].count == 0) {
            _spotifyPlaying = NO;
        }
    }

    BOOL playing = (coreAudioApp != nil) || _appleMusicPlaying || _spotifyPlaying || _mrReportedPlaying;
    NSString *appName = nil;
    if (coreAudioApp) {
        if ([coreAudioApp containsString:@"spotify"]) appName = @"Spotify";
        else if ([coreAudioApp containsString:@"music"]) appName = @"Apple Music";
        else if ([coreAudioApp containsString:@"vlc"]) appName = @"VLC";
        else if ([coreAudioApp containsString:@"iina"]) appName = @"IINA";
        else appName = @"Media Player";
    } else if (_spotifyPlaying) {
        appName = @"Spotify";
    } else if (_appleMusicPlaying) {
        appName = @"Apple Music";
    } else if (_mrReportedPlaying) {
        appName = @"Now Playing";
    }

    BOOL changed = (self.isMediaPlaying != playing) ||
                   (self.activeMediaAppName != appName && ![self.activeMediaAppName isEqualToString:appName]);
    self.isMediaPlaying = playing;
    self.activeMediaAppName = appName;

    if (changed) {
        [[NSNotificationCenter defaultCenter] postNotificationName:ClackityMediaPlaybackDidChangeNotification object:self];
    }
}

@end
