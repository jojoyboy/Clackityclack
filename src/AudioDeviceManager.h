#import <Foundation/Foundation.h>
#import <CoreAudio/CoreAudio.h>
#import <AudioToolbox/AudioToolbox.h>

NS_ASSUME_NONNULL_BEGIN

extern NSString * const ClackityAudioDeviceDidChangeNotification;

typedef NS_ENUM(NSInteger, ClackityLatencyTier) {
    ClackityLatencyUltraLow = 0,   // 64 frames (~1.5ms)
    ClackityLatencyLow = 1,        // 128 frames (~2.9ms)
    ClackityLatencyBalanced = 2,   // 256 frames (~5.8ms)
    ClackityLatencyPowerSaver = 3  // 512 frames (~11.6ms)
};

@interface AudioOutputDeviceInfo : NSObject
@property (nonatomic, assign) AudioDeviceID deviceID;
@property (nonatomic, copy) NSString *uid;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, assign) UInt32 transportType;
@property (nonatomic, assign) BOOL isHeadphones;
@end

@interface AudioDeviceManager : NSObject

@property (nonatomic, copy, nullable) NSString *selectedDeviceUID; // nil or "" = System Default
@property (nonatomic, assign) BOOL headphoneOnlyModeEnabled;
@property (nonatomic, assign) BOOL perOutputVolumeEnabled;
@property (nonatomic, assign) ClackityLatencyTier latencyTier;

@property (nonatomic, readonly, copy, nullable) NSString *activeDeviceUID;
@property (nonatomic, readonly, copy) NSString *activeDeviceName;
@property (nonatomic, readonly) AudioDeviceID activeDeviceID;
@property (nonatomic, readonly) BOOL isCurrentDeviceHeadphones;
@property (nonatomic, readonly) NSArray<AudioOutputDeviceInfo *> *availableOutputDevices;

+ (instancetype)sharedManager;

- (void)start;
- (void)stop;
- (void)refreshDevices;

- (BOOL)shouldMuteForHeadphoneFilter;
- (void)applyOutputDeviceAndLatencyToAudioUnit:(AudioUnit)outputUnit;

- (float)savedVolumeForDeviceUID:(nullable NSString *)uid defaultVolume:(float)fallback;
- (void)saveVolume:(float)volume forDeviceUID:(nullable NSString *)uid;

+ (UInt32)bufferFramesForLatencyTier:(ClackityLatencyTier)tier;

@end

NS_ASSUME_NONNULL_END
