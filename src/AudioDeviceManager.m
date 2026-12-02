#import "AudioDeviceManager.h"

NSString * const ClackityAudioDeviceDidChangeNotification = @"ClackityAudioDeviceDidChangeNotification";

static NSString * const kPrefSelectedOutputUID = @"selectedOutputDeviceUID";
static NSString * const kPrefHeadphoneOnly = @"headphoneOnlyModeEnabled";
static NSString * const kPrefPerOutputVol = @"perOutputVolumeEnabled";
static NSString * const kPrefLatencyTier = @"audioLatencyTier";
static NSString * const kPrefPerOutputVolumeMap = @"perOutputVolumeMap";

@implementation AudioOutputDeviceInfo
@end

@interface AudioDeviceManager () {
    AudioObjectPropertyListenerBlock _devicesListener;
    AudioObjectPropertyListenerBlock _defaultDeviceListener;
    AudioObjectPropertyListenerBlock _dataSourceListener;
    AudioDeviceID _observedDataSourceDevice;
}
@property (nonatomic, copy, readwrite, nullable) NSString *activeDeviceUID;
@property (nonatomic, copy, readwrite) NSString *activeDeviceName;
@property (nonatomic, assign, readwrite) AudioDeviceID activeDeviceID;
@property (nonatomic, assign, readwrite) BOOL isCurrentDeviceHeadphones;
@property (nonatomic, strong, readwrite) NSArray<AudioOutputDeviceInfo *> *availableOutputDevices;
@end

@implementation AudioDeviceManager

+ (instancetype)sharedManager {
    static AudioDeviceManager *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[AudioDeviceManager alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        NSUserDefaults *defs = [NSUserDefaults standardUserDefaults];
        [defs registerDefaults:@{
            kPrefHeadphoneOnly: @NO,
            kPrefPerOutputVol: @YES,
            kPrefLatencyTier: @(ClackityLatencyLow)
        }];
        _selectedDeviceUID = [defs stringForKey:kPrefSelectedOutputUID];
        if (_selectedDeviceUID.length == 0) _selectedDeviceUID = nil;
        _headphoneOnlyModeEnabled = [defs boolForKey:kPrefHeadphoneOnly];
        _perOutputVolumeEnabled = [defs boolForKey:kPrefPerOutputVol];
        _latencyTier = (ClackityLatencyTier)[defs integerForKey:kPrefLatencyTier];
        _availableOutputDevices = @[];
        _activeDeviceName = @"System Default";
    }
    return self;
}

+ (UInt32)bufferFramesForLatencyTier:(ClackityLatencyTier)tier {
    switch (tier) {
        case ClackityLatencyUltraLow:  return 64;
        case ClackityLatencyLow:       return 128;
        case ClackityLatencyBalanced:  return 256;
        case ClackityLatencyPowerSaver:return 512;
        default:                       return 128;
    }
}

- (void)start {
    __weak typeof(self) weakSelf = self;
    AudioObjectPropertyAddress devAddr = {
        kAudioHardwarePropertyDevices,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    _devicesListener = ^(UInt32 inNumberAddresses, const AudioObjectPropertyAddress *inAddresses) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf refreshDevices];
        });
    };
    AudioObjectAddPropertyListenerBlock(kAudioObjectSystemObject, &devAddr, dispatch_get_main_queue(), _devicesListener);

    AudioObjectPropertyAddress defAddr = {
        kAudioHardwarePropertyDefaultOutputDevice,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    _defaultDeviceListener = ^(UInt32 inNumberAddresses, const AudioObjectPropertyAddress *inAddresses) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf refreshDevices];
        });
    };
    AudioObjectAddPropertyListenerBlock(kAudioObjectSystemObject, &defAddr, dispatch_get_main_queue(), _defaultDeviceListener);

    [self refreshDevices];
}

- (void)stop {
    if (_devicesListener) {
        AudioObjectPropertyAddress devAddr = {
            kAudioHardwarePropertyDevices,
            kAudioObjectPropertyScopeGlobal,
            kAudioObjectPropertyElementMain
        };
        AudioObjectRemovePropertyListenerBlock(kAudioObjectSystemObject, &devAddr, dispatch_get_main_queue(), _devicesListener);
        _devicesListener = nil;
    }
    if (_defaultDeviceListener) {
        AudioObjectPropertyAddress defAddr = {
            kAudioHardwarePropertyDefaultOutputDevice,
            kAudioObjectPropertyScopeGlobal,
            kAudioObjectPropertyElementMain
        };
        AudioObjectRemovePropertyListenerBlock(kAudioObjectSystemObject, &defAddr, dispatch_get_main_queue(), _defaultDeviceListener);
        _defaultDeviceListener = nil;
    }
    [self removeDataSourceListener];
}

- (void)removeDataSourceListener {
    if (_dataSourceListener && _observedDataSourceDevice != kAudioObjectUnknown) {
        AudioObjectPropertyAddress dsAddr = {
            kAudioDevicePropertyDataSource,
            kAudioDevicePropertyScopeOutput,
            kAudioObjectPropertyElementMain
        };
        AudioObjectRemovePropertyListenerBlock(_observedDataSourceDevice, &dsAddr, dispatch_get_main_queue(), _dataSourceListener);
        _dataSourceListener = nil;
        _observedDataSourceDevice = kAudioObjectUnknown;
    }
}

- (void)attachDataSourceListenerToDevice:(AudioDeviceID)devID {
    if (_observedDataSourceDevice == devID && _dataSourceListener) return;
    [self removeDataSourceListener];
    if (devID == kAudioObjectUnknown) return;

    AudioObjectPropertyAddress dsAddr = {
        kAudioDevicePropertyDataSource,
        kAudioDevicePropertyScopeOutput,
        kAudioObjectPropertyElementMain
    };
    if (!AudioObjectHasProperty(devID, &dsAddr)) return;

    __weak typeof(self) weakSelf = self;
    _observedDataSourceDevice = devID;
    _dataSourceListener = ^(UInt32 inNumberAddresses, const AudioObjectPropertyAddress *inAddresses) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf refreshDevices];
        });
    };
    AudioObjectAddPropertyListenerBlock(devID, &dsAddr, dispatch_get_main_queue(), _dataSourceListener);
}

- (BOOL)deviceHasOutputStreams:(AudioDeviceID)devID {
    AudioObjectPropertyAddress streamAddr = {
        kAudioDevicePropertyStreamConfiguration,
        kAudioDevicePropertyScopeOutput,
        kAudioObjectPropertyElementMain
    };
    UInt32 dataSize = 0;
    if (AudioObjectGetPropertyDataSize(devID, &streamAddr, 0, NULL, &dataSize) != noErr || dataSize == 0) {
        return NO;
    }
    AudioBufferList *bufferList = (AudioBufferList *)malloc(dataSize);
    if (!bufferList) return NO;
    BOOL hasOutput = NO;
    if (AudioObjectGetPropertyData(devID, &streamAddr, 0, NULL, &dataSize, bufferList) == noErr) {
        for (UInt32 i = 0; i < bufferList->mNumberBuffers; i++) {
            if (bufferList->mBuffers[i].mNumberChannels > 0) {
                hasOutput = YES;
                break;
            }
        }
    }
    free(bufferList);
    return hasOutput;
}

- (nullable NSString *)stringProperty:(AudioObjectPropertySelector)selector forDevice:(AudioDeviceID)devID {
    AudioObjectPropertyAddress addr = {
        selector,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    CFStringRef cfStr = NULL;
    UInt32 size = sizeof(CFStringRef);
    if (AudioObjectGetPropertyData(devID, &addr, 0, NULL, &size, &cfStr) == noErr && cfStr) {
        NSString *res = [(__bridge NSString *)cfStr copy];
        CFRelease(cfStr);
        return res;
    }
    return nil;
}

- (BOOL)isDeviceHeadphones:(AudioDeviceID)devID transport:(UInt32)transport name:(NSString *)name {
    // 1. Built-in 3.5mm jack reports data source 'hdpn'
    AudioObjectPropertyAddress dsAddr = {
        kAudioDevicePropertyDataSource,
        kAudioDevicePropertyScopeOutput,
        kAudioObjectPropertyElementMain
    };
    if (AudioObjectHasProperty(devID, &dsAddr)) {
        UInt32 dataSource = 0;
        UInt32 size = sizeof(UInt32);
        if (AudioObjectGetPropertyData(devID, &dsAddr, 0, NULL, &size, &dataSource) == noErr) {
            if (dataSource == 'hdpn') {
                return YES;
            }
        }
    }

    // 2. Bluetooth / BLE audio devices are headphones/earbuds unless explicitly named speaker/soundbar
    NSString *lower = name.lowercaseString ?: @"";
    if (transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE) {
        if ([lower containsString:@"speaker"] || [lower containsString:@"homepod"] || [lower containsString:@"soundbar"]) {
            return NO;
        }
        return YES;
    }

    // 3. Name-based check for USB DACs / headsets / AirPods
    NSArray<NSString *> *keywords = @[@"headphone", @"headset", @"airpods", @"earpods", @"beats", @"earphone", @"iem", @"studio buds"];
    for (NSString *kw in keywords) {
        if ([lower containsString:kw]) return YES;
    }
    return NO;
}

- (AudioDeviceID)defaultSystemOutputDeviceID {
    AudioObjectPropertyAddress addr = {
        kAudioHardwarePropertyDefaultOutputDevice,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    AudioDeviceID devID = kAudioObjectUnknown;
    UInt32 size = sizeof(AudioDeviceID);
    AudioObjectGetPropertyData(kAudioObjectSystemObject, &addr, 0, NULL, &size, &devID);
    return devID;
}

- (void)refreshDevices {
    AudioObjectPropertyAddress addr = {
        kAudioHardwarePropertyDevices,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    UInt32 dataSize = 0;
    if (AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &addr, 0, NULL, &dataSize) != noErr || dataSize == 0) {
        return;
    }
    UInt32 count = dataSize / sizeof(AudioDeviceID);
    AudioDeviceID *deviceIDs = (AudioDeviceID *)malloc(dataSize);
    if (!deviceIDs) return;

    NSMutableArray<AudioOutputDeviceInfo *> *list = [NSMutableArray array];
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &addr, 0, NULL, &dataSize, deviceIDs) == noErr) {
        for (UInt32 i = 0; i < count; i++) {
            AudioDeviceID devID = deviceIDs[i];
            if (![self deviceHasOutputStreams:devID]) continue;

            NSString *uid = [self stringProperty:kAudioDevicePropertyDeviceUID forDevice:devID];
            NSString *name = [self stringProperty:kAudioObjectPropertyName forDevice:devID] ?: @"Audio Output";
            if (!uid) continue;

            UInt32 transport = 0;
            AudioObjectPropertyAddress tAddr = {
                kAudioDevicePropertyTransportType,
                kAudioObjectPropertyScopeGlobal,
                kAudioObjectPropertyElementMain
            };
            UInt32 tSize = sizeof(UInt32);
            AudioObjectGetPropertyData(devID, &tAddr, 0, NULL, &tSize, &transport);

            AudioOutputDeviceInfo *info = [[AudioOutputDeviceInfo alloc] init];
            info.deviceID = devID;
            info.uid = uid;
            info.name = name;
            info.transportType = transport;
            info.isHeadphones = [self isDeviceHeadphones:devID transport:transport name:name];
            [list addObject:info];
        }
    }
    free(deviceIDs);
    self.availableOutputDevices = list;

    NSString *prevUID = self.activeDeviceUID;
    BOOL prevHeadphones = self.isCurrentDeviceHeadphones;

    AudioOutputDeviceInfo *resolved = nil;
    if (self.selectedDeviceUID.length > 0) {
        for (AudioOutputDeviceInfo *info in list) {
            if ([info.uid isEqualToString:self.selectedDeviceUID]) {
                resolved = info;
                break;
            }
        }
    }
    if (!resolved) {
        AudioDeviceID defID = [self defaultSystemOutputDeviceID];
        for (AudioOutputDeviceInfo *info in list) {
            if (info.deviceID == defID) {
                resolved = info;
                break;
            }
        }
    }

    if (resolved) {
        self.activeDeviceID = resolved.deviceID;
        self.activeDeviceUID = resolved.uid;
        self.activeDeviceName = resolved.name;
        self.isCurrentDeviceHeadphones = resolved.isHeadphones;
        [self attachDataSourceListenerToDevice:resolved.deviceID];
    } else {
        self.activeDeviceID = kAudioObjectUnknown;
        self.activeDeviceUID = nil;
        self.activeDeviceName = @"System Default";
        self.isCurrentDeviceHeadphones = NO;
        [self removeDataSourceListener];
    }

    BOOL changed = (prevUID != self.activeDeviceUID && ![prevUID isEqualToString:self.activeDeviceUID]) ||
                   (prevHeadphones != self.isCurrentDeviceHeadphones);
    if (changed || !prevUID) {
        [[NSNotificationCenter defaultCenter] postNotificationName:ClackityAudioDeviceDidChangeNotification object:self];
    }
}

- (void)setSelectedDeviceUID:(nullable NSString *)selectedDeviceUID {
    NSString *clean = (selectedDeviceUID.length > 0) ? [selectedDeviceUID copy] : nil;
    if ((_selectedDeviceUID == clean) || [_selectedDeviceUID isEqualToString:clean]) return;
    _selectedDeviceUID = clean;
    if (clean) {
        [[NSUserDefaults standardUserDefaults] setObject:clean forKey:kPrefSelectedOutputUID];
    } else {
        [[NSUserDefaults standardUserDefaults] removeObjectForKey:kPrefSelectedOutputUID];
    }
    [self refreshDevices];
    [[NSNotificationCenter defaultCenter] postNotificationName:ClackityAudioDeviceDidChangeNotification object:self];
}

- (void)setHeadphoneOnlyModeEnabled:(BOOL)headphoneOnlyModeEnabled {
    _headphoneOnlyModeEnabled = headphoneOnlyModeEnabled;
    [[NSUserDefaults standardUserDefaults] setBool:headphoneOnlyModeEnabled forKey:kPrefHeadphoneOnly];
    [[NSNotificationCenter defaultCenter] postNotificationName:ClackityAudioDeviceDidChangeNotification object:self];
}

- (void)setPerOutputVolumeEnabled:(BOOL)perOutputVolumeEnabled {
    _perOutputVolumeEnabled = perOutputVolumeEnabled;
    [[NSUserDefaults standardUserDefaults] setBool:perOutputVolumeEnabled forKey:kPrefPerOutputVol];
}

- (void)setLatencyTier:(ClackityLatencyTier)latencyTier {
    _latencyTier = latencyTier;
    [[NSUserDefaults standardUserDefaults] setInteger:latencyTier forKey:kPrefLatencyTier];
    [[NSNotificationCenter defaultCenter] postNotificationName:ClackityAudioDeviceDidChangeNotification object:self];
}

- (BOOL)shouldMuteForHeadphoneFilter {
    return self.headphoneOnlyModeEnabled && !self.isCurrentDeviceHeadphones;
}

- (void)applyOutputDeviceAndLatencyToAudioUnit:(AudioUnit)outputUnit {
    if (!outputUnit) return;

    AudioDeviceID targetID = self.activeDeviceID;
    if (targetID == kAudioObjectUnknown) {
        targetID = [self defaultSystemOutputDeviceID];
    }
    if (targetID == kAudioObjectUnknown) return;

    if (self.selectedDeviceUID.length > 0) {
        AudioUnitSetProperty(outputUnit,
                             kAudioOutputUnitProperty_CurrentDevice,
                             kAudioUnitScope_Global,
                             0,
                             &targetID,
                             sizeof(AudioDeviceID));
    } else {
        AudioDeviceID defID = [self defaultSystemOutputDeviceID];
        if (defID != kAudioObjectUnknown) {
            AudioUnitSetProperty(outputUnit,
                                 kAudioOutputUnitProperty_CurrentDevice,
                                 kAudioUnitScope_Global,
                                 0,
                                 &defID,
                                 sizeof(AudioDeviceID));
            targetID = defID;
        }
    }

    // Apply requested buffer frame size (clamped to hardware-supported range)
    UInt32 desiredFrames = [AudioDeviceManager bufferFramesForLatencyTier:self.latencyTier];
    AudioObjectPropertyAddress rangeAddr = {
        kAudioDevicePropertyBufferFrameSizeRange,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    AudioValueRange range = {0, 0};
    UInt32 rSize = sizeof(AudioValueRange);
    if (AudioObjectHasProperty(targetID, &rangeAddr) &&
        AudioObjectGetPropertyData(targetID, &rangeAddr, 0, NULL, &rSize, &range) == noErr &&
        range.mMaximum > 0) {
        if (desiredFrames < (UInt32)range.mMinimum) desiredFrames = (UInt32)range.mMinimum;
        if (desiredFrames > (UInt32)range.mMaximum) desiredFrames = (UInt32)range.mMaximum;
    }

    AudioObjectPropertyAddress bufAddr = {
        kAudioDevicePropertyBufferFrameSize,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    Boolean isSettable = false;
    if (AudioObjectHasProperty(targetID, &bufAddr) &&
        AudioObjectIsPropertySettable(targetID, &bufAddr, &isSettable) == noErr &&
        isSettable) {
        AudioObjectSetPropertyData(targetID, &bufAddr, 0, NULL, sizeof(UInt32), &desiredFrames);
    }
}

- (float)savedVolumeForDeviceUID:(nullable NSString *)uid defaultVolume:(float)fallback {
    if (!self.perOutputVolumeEnabled || uid.length == 0) return fallback;
    NSDictionary *map = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kPrefPerOutputVolumeMap];
    NSNumber *val = [map objectForKey:uid];
    if ([val isKindOfClass:[NSNumber class]]) {
        return fmaxf(0.0f, fminf(1.0f, [val floatValue]));
    }
    return fallback;
}

- (void)saveVolume:(float)volume forDeviceUID:(nullable NSString *)uid {
    if (!self.perOutputVolumeEnabled || uid.length == 0) return;
    NSUserDefaults *defs = [NSUserDefaults standardUserDefaults];
    NSMutableDictionary *map = [([defs dictionaryForKey:kPrefPerOutputVolumeMap] ?: @{}) mutableCopy];
    map[uid] = @(fmaxf(0.0f, fminf(1.0f, volume)));
    [defs setObject:map forKey:kPrefPerOutputVolumeMap];
}

@end
