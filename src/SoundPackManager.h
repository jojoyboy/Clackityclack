#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface CustomSoundPack : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *folderPath;
@property (nonatomic, copy) NSString *category; // @"keyboard" or @"mouse"
@property (nonatomic, copy, nullable) NSString *packUUID;
@property (nonatomic, strong) NSMutableDictionary<NSString *, AVAudioPCMBuffer *> *buffers;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSArray<AVAudioPCMBuffer *> *> *bufferPools;

- (instancetype)initWithName:(NSString *)name folderPath:(NSString *)folderPath;
- (BOOL)loadMetadataOnly;
- (BOOL)loadBuffers;
- (nullable AVAudioPCMBuffer *)bufferForCategory:(NSInteger)category isKeyUp:(BOOL)isKeyUp;
- (nullable AVAudioPCMBuffer *)bufferForCategory:(NSInteger)category keyCode:(int64_t)keyCode isKeyUp:(BOOL)isKeyUp;
@end

@interface SoundPackManager : NSObject

@property (nonatomic, strong, readonly) NSMutableArray<CustomSoundPack *> *customPacks;
@property (nonatomic, readonly) NSArray<CustomSoundPack *> *keyboardPacks;
@property (nonatomic, readonly) NSArray<CustomSoundPack *> *mousePacks;

+ (instancetype)sharedManager;
- (void)rescanPacks;
- (NSString *)soundPacksDirectory;
- (nullable CustomSoundPack *)importPackFromURL:(NSURL *)url error:(NSError * _Nullable * _Nullable)error;
- (void)startWatchingSoundPacksDirectory;
- (void)stopWatchingSoundPacksDirectory;

@end

NS_ASSUME_NONNULL_END
