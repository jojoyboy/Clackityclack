#import "AudioEngine.h"
#import "HardwareMonitor.h"
#import "AudioDeviceManager.h"
#import "CommunitySoundPacks.h"
#import <mach/mach_time.h>
#import <os/lock.h>
#import <stdatomic.h>
#import <math.h>

#define MAX_VOICES 32
#define TRIGGER_RING_SIZE 64
#define GARBAGE_RING_SIZE 256
#define IDLE_SLEEP_SECONDS 45.0

typedef struct {
    float *samples;
    AVAudioFrameCount length;
    atomic_int refcount;
} ClackitySampleData;

typedef struct {
    ClackitySampleData *sample;
    float gainL;
    float gainR;
    double pitchRatio;
} ClackityVoiceTrigger;

typedef struct {
    ClackitySampleData *sample;
    double phase;
    double phaseInc;
    float gainL;
    float gainR;
    BOOL active;
} ClackityActiveVoice;

typedef struct {
    ClackityVoiceTrigger triggerRing[TRIGGER_RING_SIZE];
    atomic_uint triggerHead;
    atomic_uint triggerTail;

    ClackitySampleData *garbageRing[GARBAGE_RING_SIZE];
    atomic_uint garbageHead;
    atomic_uint garbageTail;

    ClackityActiveVoice voices[MAX_VOICES];
    os_unfair_lock producerLock;
} ClackityMixerState;

static inline void ClackityReleaseSampleData(ClackitySampleData *s) {
    if (!s) return;
    if (atomic_fetch_sub_explicit(&s->refcount, 1, memory_order_acq_rel) == 1) {
        free(s->samples);
        free(s);
    }
}

@interface ClackitySampleBox : NSObject
@property (nonatomic, assign, readonly) ClackitySampleData *sampleData;
- (nullable instancetype)initWithPCMBuffer:(AVAudioPCMBuffer *)buffer;
@end

@implementation ClackitySampleBox
- (nullable instancetype)initWithPCMBuffer:(AVAudioPCMBuffer *)buffer {
    self = [super init];
    if (self) {
        AVAudioFrameCount len = buffer.frameLength;
        if (len == 0 || !buffer.floatChannelData || !buffer.floatChannelData[0]) {
            return nil;
        }
        ClackitySampleData *s = (ClackitySampleData *)calloc(1, sizeof(ClackitySampleData));
        if (!s) return nil;
        s->samples = (float *)malloc((size_t)len * sizeof(float));
        if (!s->samples) {
            free(s);
            return nil;
        }
        memcpy(s->samples, buffer.floatChannelData[0], (size_t)len * sizeof(float));
        s->length = len;
        atomic_init(&s->refcount, 1);
        _sampleData = s;
    }
    return self;
}

- (void)dealloc {
    ClackityReleaseSampleData(_sampleData);
    _sampleData = NULL;
}
@end

@interface AudioEngine () {
    AVAudioEngine *_engine;
    AVAudioSourceNode *_sourceNode;
    AVAudioMixerNode *_mixerNode;
    AVAudioUnitReverb *_reverbNode;
    AVAudioUnitEQ *_eqNode;

    ClackityMixerState *_mixerState;

    // Pre-converted sample banks owned by _audioQueue
    NSDictionary<NSString *, ClackitySampleBox *> *_synthSampleBank;
    NSDictionary<NSString *, ClackitySampleBox *> *_mouseSampleBank;
    CustomSoundPack *_playbackPack;
    CustomSoundPack *_playbackMousePack;
    NSMapTable<AVAudioPCMBuffer *, ClackitySampleBox *> *_customPackBoxMap;

    dispatch_queue_t _bufferPreparationQueue;
    atomic_ulong _bufferRequest;
    atomic_ulong _mouseBufferRequest;

    ClackitySampleBox *_typewriterBellBox;
    ClackitySampleBox *_typewriterReturnBox;
    ClackitySampleBox *_typewriterRatchetBox;
    ClackitySampleBox *_springPingBox;
    NSInteger _currentLineCharCount;
    BOOL _marginBellFired;

    dispatch_queue_t _audioQueue;
    dispatch_source_t _idleSleepTimer;
    BOOL _engineStartedByApp;
    BOOL _isEngineSleeping;
    NSString *_lastAppliedDeviceUID;
}
@end

@implementation AudioEngine

+ (instancetype)sharedEngine {
    static AudioEngine *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[AudioEngine alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _mixerState = (ClackityMixerState *)calloc(1, sizeof(ClackityMixerState));
        _mixerState->producerLock = OS_UNFAIR_LOCK_INIT;
        atomic_init(&_mixerState->triggerHead, 0);
        atomic_init(&_mixerState->triggerTail, 0);
        atomic_init(&_mixerState->garbageHead, 0);
        atomic_init(&_mixerState->garbageTail, 0);

        _customPackBoxMap = [NSMapTable strongToStrongObjectsMapTable];

        _currentProfile = ClackitySoundProfileGateronOilKing;
        _currentMouseProfile = ClackityMouseProfileMicroswitch;
        _masterVolume = 0.85f;
        _keySoundsEnabled = YES;
        _keyUpSoundsEnabled = YES;
        _mouseSoundsEnabled = YES;
        _scrollSoundsEnabled = YES;
        _muteModifiers = NO;
        _spatialAudioEnabled = YES;
        _spatialWidth = 1.0f;
        _pitchVariation = 0.03f;
        _toneBalance = 0.0f;
        _velocityDynamicsEnabled = YES;
        _forceClickSoundEnabled = YES;
        _idleSleepEnabled = YES;

        NSUserDefaults *defs = [NSUserDefaults standardUserDefaults];
        [defs registerDefaults:@{
            @"typewriterModeEnabled": @NO,
            @"typewriterBellEnabled": @YES,
            @"typewriterRatchetEnabled": @YES,
            @"typewriterReturnGlideEnabled": @YES,
            @"typewriterMarginBellOnly": @YES,
            @"typewriterMarginLength": @72,
            @"keyPitchRowMapping": @YES,
            @"krytoxLube": @NO,
            @"springPing": @NO,
            @"roomAcousticPreset": @(0),
            @"spatialWidth": @(1.0f),
            @"pitchVariation": @(0.03f),
            @"idleSleepEnabled": @YES,
            @"selectedMouseProfile": @(ClackityMouseProfileMicroswitch)
        }];

        _typewriterModeEnabled = [defs boolForKey:@"typewriterModeEnabled"];
        _typewriterBellEnabled = [defs boolForKey:@"typewriterBellEnabled"];
        _typewriterRatchetEnabled = [defs boolForKey:@"typewriterRatchetEnabled"];
        _typewriterReturnGlideEnabled = [defs boolForKey:@"typewriterReturnGlideEnabled"];
        _typewriterMarginBellOnly = [defs boolForKey:@"typewriterMarginBellOnly"];
        _typewriterMarginLength = [defs integerForKey:@"typewriterMarginLength"] ?: 72;

        _keyPitchRowMappingEnabled = [defs boolForKey:@"keyPitchRowMapping"];
        _krytoxLubeEnabled = [defs boolForKey:@"krytoxLube"];
        _springPingEnabled = [defs boolForKey:@"springPing"];
        _roomAcousticPreset = (ClackityRoomAcousticPreset)[defs integerForKey:@"roomAcousticPreset"];
        _spatialWidth = [defs floatForKey:@"spatialWidth"];
        _pitchVariation = [defs floatForKey:@"pitchVariation"];
        _idleSleepEnabled = [defs boolForKey:@"idleSleepEnabled"];
        _currentMouseProfile = (ClackityMouseProfile)[defs integerForKey:@"selectedMouseProfile"];

        if (_typewriterModeEnabled) {
            _typewriterBellBox = [[ClackitySampleBox alloc] initWithPCMBuffer:[SoundSynthesizer typewriterMarginBellBuffer]];
            _typewriterReturnBox = [[ClackitySampleBox alloc] initWithPCMBuffer:[SoundSynthesizer typewriterCarriageReturnBuffer]];
            _typewriterRatchetBox = [[ClackitySampleBox alloc] initWithPCMBuffer:[SoundSynthesizer typewriterBackspaceRatchetBuffer]];
        }
        if (_springPingEnabled) {
            _springPingBox = [[ClackitySampleBox alloc] initWithPCMBuffer:[SoundSynthesizer springPingBuffer]];
        }
        _currentLineCharCount = 0;
        _marginBellFired = NO;

        _audioQueue = dispatch_queue_create("com.clackity.audio", DISPATCH_QUEUE_SERIAL);
        _bufferPreparationQueue = dispatch_queue_create("com.clackity.buffer-preparation", DISPATCH_QUEUE_SERIAL);
        atomic_init(&_bufferRequest, 0);
        atomic_init(&_mouseBufferRequest, 0);

        [self setupAudioEngine];
        [self reloadBuffers];
        [self reloadMouseBuffers];

        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(handleAudioDeviceManagerChange:)
                                                     name:ClackityAudioDeviceDidChangeNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(handleSoundPacksChanged:)
                                                     name:ClackitySoundPacksDidChangeNotification
                                                   object:nil];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    if (_idleSleepTimer) {
        dispatch_source_cancel(_idleSleepTimer);
        _idleSleepTimer = nil;
    }
    [self stop];
    if (_mixerState) {
        [self drainGarbageRing];
        for (int i = 0; i < MAX_VOICES; i++) {
            ClackityReleaseSampleData(_mixerState->voices[i].sample);
            _mixerState->voices[i].sample = NULL;
        }
        unsigned int tail = atomic_load(&_mixerState->triggerTail);
        unsigned int head = atomic_load(&_mixerState->triggerHead);
        while (tail != head) {
            ClackityReleaseSampleData(_mixerState->triggerRing[tail % TRIGGER_RING_SIZE].sample);
            tail++;
        }
        free(_mixerState);
        _mixerState = NULL;
    }
}

- (BOOL)isHeadphoneMuted {
    return [[AudioDeviceManager sharedManager] shouldMuteForHeadphoneFilter];
}

- (BOOL)isEffectivelyMuted {
    return (_masterVolume <= 0.001f) ||
           _isMeetingMuted ||
           _isGamingMuted ||
           _isMusicMuted ||
           _isCleaningMuted ||
           self.isHeadphoneMuted ||
           [[HardwareMonitor sharedMonitor] shouldMuteAudio];
}

- (BOOL)isEngineSleeping {
    return _isEngineSleeping;
}

#pragma mark - Lock-Free Real-Time Audio Mixer

- (void)drainGarbageRing {
    if (!_mixerState) return;
    unsigned int tail = atomic_load_explicit(&_mixerState->garbageTail, memory_order_relaxed);
    unsigned int head = atomic_load_explicit(&_mixerState->garbageHead, memory_order_acquire);
    while (tail != head) {
        ClackitySampleData *s = _mixerState->garbageRing[tail % GARBAGE_RING_SIZE];
        _mixerState->garbageRing[tail % GARBAGE_RING_SIZE] = NULL;
        if (s) {
            free(s->samples);
            free(s);
        }
        tail++;
    }
    atomic_store_explicit(&_mixerState->garbageTail, tail, memory_order_release);
}

- (void)enqueueSampleBox:(nullable ClackitySampleBox *)box pan:(float)pan gain:(float)gain pitchRatio:(double)pitchRatio {
    if (!box || !box.sampleData || !_mixerState) return;

    [self drainGarbageRing];

    // Equal-power stereo panning Law
    float clampedPan = fmaxf(-1.0f, fminf(1.0f, pan));
    float angle = (clampedPan + 1.0f) * (float)(M_PI * 0.25);
    float gainL = cosf(angle) * gain;
    float gainR = sinf(angle) * gain;

    ClackitySampleData *s = box.sampleData;
    atomic_fetch_add_explicit(&s->refcount, 1, memory_order_relaxed);

    os_unfair_lock_lock(&_mixerState->producerLock);
    unsigned int head = atomic_load_explicit(&_mixerState->triggerHead, memory_order_relaxed);
    unsigned int tail = atomic_load_explicit(&_mixerState->triggerTail, memory_order_acquire);
    if ((head - tail) < TRIGGER_RING_SIZE) {
        ClackityVoiceTrigger *trig = &_mixerState->triggerRing[head % TRIGGER_RING_SIZE];
        trig->sample = s;
        trig->gainL = gainL;
        trig->gainR = gainR;
        trig->pitchRatio = (pitchRatio > 0.25 && pitchRatio < 4.0) ? pitchRatio : 1.0;
        atomic_store_explicit(&_mixerState->triggerHead, head + 1, memory_order_release);
        os_unfair_lock_unlock(&_mixerState->producerLock);
    } else {
        os_unfair_lock_unlock(&_mixerState->producerLock);
        ClackityReleaseSampleData(s);
    }
}

- (AVAudioSourceNode *)createRealtimeSourceNodeWithFormat:(AVAudioFormat *)stereoFormat {
    ClackityMixerState *state = _mixerState;
    return [[AVAudioSourceNode alloc] initWithFormat:stereoFormat renderBlock:^OSStatus(BOOL *isSilence, const AudioTimeStamp *timestamp, AVAudioFrameCount frameCount, AudioBufferList *outputData) {
        if (!state || !outputData || outputData->mNumberBuffers == 0) {
            *isSilence = YES;
            return noErr;
        }

        // 1. Pop pending triggers from lock-free ring buffer
        unsigned int tail = atomic_load_explicit(&state->triggerTail, memory_order_relaxed);
        unsigned int head = atomic_load_explicit(&state->triggerHead, memory_order_acquire);
        while (tail != head) {
            ClackityVoiceTrigger trig = state->triggerRing[tail % TRIGGER_RING_SIZE];
            tail++;

            int slot = -1;
            double maxPhase = -1.0;
            int oldestSlot = 0;
            for (int i = 0; i < MAX_VOICES; i++) {
                if (!state->voices[i].active) {
                    slot = i;
                    break;
                }
                if (state->voices[i].phase > maxPhase) {
                    maxPhase = state->voices[i].phase;
                    oldestSlot = i;
                }
            }
            if (slot < 0) {
                slot = oldestSlot;
                ClackitySampleData *oldS = state->voices[slot].sample;
                if (oldS && atomic_fetch_sub_explicit(&oldS->refcount, 1, memory_order_acq_rel) == 1) {
                    unsigned int gHead = atomic_load_explicit(&state->garbageHead, memory_order_relaxed);
                    unsigned int gTail = atomic_load_explicit(&state->garbageTail, memory_order_acquire);
                    if ((gHead - gTail) < GARBAGE_RING_SIZE) {
                        state->garbageRing[gHead % GARBAGE_RING_SIZE] = oldS;
                        atomic_store_explicit(&state->garbageHead, gHead + 1, memory_order_release);
                    }
                }
            }

            state->voices[slot].sample = trig.sample;
            state->voices[slot].phase = 0.0;
            state->voices[slot].phaseInc = trig.pitchRatio;
            state->voices[slot].gainL = trig.gainL;
            state->voices[slot].gainR = trig.gainR;
            state->voices[slot].active = YES;
        }
        atomic_store_explicit(&state->triggerTail, tail, memory_order_release);

        // 2. Zero output buffers
        BOOL nonInterleaved = (outputData->mNumberBuffers >= 2);
        float *outL = (float *)outputData->mBuffers[0].mData;
        float *outR = nonInterleaved ? (float *)outputData->mBuffers[1].mData : outL;
        if (nonInterleaved) {
            memset(outL, 0, frameCount * sizeof(float));
            memset(outR, 0, frameCount * sizeof(float));
        } else {
            memset(outL, 0, frameCount * 2 * sizeof(float));
        }

        // 3. Mix active voices with zero-allocation fractional-phase linear pitch interpolation
        BOOL anyActive = NO;
        for (int v = 0; v < MAX_VOICES; v++) {
            ClackityActiveVoice *voice = &state->voices[v];
            if (!voice->active || !voice->sample) continue;
            anyActive = YES;

            ClackitySampleData *s = voice->sample;
            const float *src = s->samples;
            const AVAudioFrameCount srcLen = s->length;
            double phase = voice->phase;
            const double inc = voice->phaseInc;
            const float gL = voice->gainL;
            const float gR = voice->gainR;

            for (AVAudioFrameCount i = 0; i < frameCount; i++) {
                AVAudioFrameCount idx0 = (AVAudioFrameCount)phase;
                if (idx0 >= srcLen) {
                    voice->active = NO;
                    break;
                }
                float sampleVal;
                if (idx0 + 1 < srcLen) {
                    float frac = (float)(phase - (double)idx0);
                    sampleVal = src[idx0] + frac * (src[idx0 + 1] - src[idx0]);
                } else {
                    sampleVal = src[srcLen - 1];
                }
                if (nonInterleaved) {
                    outL[i] += sampleVal * gL;
                    outR[i] += sampleVal * gR;
                } else {
                    outL[i * 2]     += sampleVal * gL;
                    outL[i * 2 + 1] += sampleVal * gR;
                }
                phase += inc;
            }
            voice->phase = phase;

            if (!voice->active || (AVAudioFrameCount)phase >= srcLen) {
                voice->active = NO;
                voice->sample = NULL;
                if (atomic_fetch_sub_explicit(&s->refcount, 1, memory_order_acq_rel) == 1) {
                    unsigned int gHead = atomic_load_explicit(&state->garbageHead, memory_order_relaxed);
                    unsigned int gTail = atomic_load_explicit(&state->garbageTail, memory_order_acquire);
                    if ((gHead - gTail) < GARBAGE_RING_SIZE) {
                        state->garbageRing[gHead % GARBAGE_RING_SIZE] = s;
                        atomic_store_explicit(&state->garbageHead, gHead + 1, memory_order_release);
                    }
                }
            }
        }

        *isSilence = !anyActive;
        return noErr;
    }];
}

#pragma mark - Audio Engine Graph Setup

- (void)setupAudioEngine {
    _engine = [[AVAudioEngine alloc] init];
    _mixerNode = _engine.mainMixerNode;
    _mixerNode.outputVolume = _masterVolume;

    _eqNode = [[AVAudioUnitEQ alloc] initWithNumberOfBands:4];
    [_engine attachNode:_eqNode];

    AVAudioUnitEQFilterParameters *lowBand = _eqNode.bands[0];
    lowBand.filterType = AVAudioUnitEQFilterTypeLowShelf;
    lowBand.frequency = 320.0f;
    lowBand.bandwidth = 1.0f;
    lowBand.bypass = NO;

    AVAudioUnitEQFilterParameters *highBand = _eqNode.bands[1];
    highBand.filterType = AVAudioUnitEQFilterTypeHighShelf;
    highBand.frequency = 3800.0f;
    highBand.bandwidth = 1.0f;
    highBand.bypass = NO;

    AVAudioUnitEQFilterParameters *scratchBand = _eqNode.bands[2];
    scratchBand.filterType = AVAudioUnitEQFilterTypeParametric;
    scratchBand.frequency = 2600.0f;
    scratchBand.bandwidth = 1.2f;
    scratchBand.gain = 0.0f;
    scratchBand.bypass = YES;

    AVAudioUnitEQFilterParameters *cutoffBand = _eqNode.bands[3];
    cutoffBand.filterType = AVAudioUnitEQFilterTypeLowPass;
    cutoffBand.frequency = 7200.0f;
    cutoffBand.bypass = YES;

    [self applyToneBalance:_toneBalance];
    [self applyKrytoxLube:_krytoxLubeEnabled];

    AVAudioFormat *stereoFormat = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:44100.0 channels:2];
    _sourceNode = [self createRealtimeSourceNodeWithFormat:stereoFormat];
    [_engine attachNode:_sourceNode];

    if (_roomAcousticPreset != ClackityRoomAcousticDirect) {
        _reverbNode = [[AVAudioUnitReverb alloc] init];
        [_engine attachNode:_reverbNode];
        [self applyRoomAcousticPreset:_roomAcousticPreset];
        [_engine connect:_sourceNode to:_reverbNode format:stereoFormat];
        [_engine connect:_reverbNode to:_eqNode format:stereoFormat];
    } else {
        [_engine connect:_sourceNode to:_eqNode format:stereoFormat];
    }
    [_engine connect:_eqNode to:_mixerNode format:stereoFormat];

    [[AudioDeviceManager sharedManager] applyOutputDeviceAndLatencyToAudioUnit:_engine.outputNode.audioUnit];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleEngineConfigurationChange:)
                                                 name:AVAudioEngineConfigurationChangeNotification
                                               object:_engine];
}

- (void)handleAudioDeviceManagerChange:(NSNotification *)notification {
    AudioDeviceManager *adm = [AudioDeviceManager sharedManager];
    NSString *newUID = adm.activeDeviceUID;

    if (newUID.length > 0 && ![newUID isEqualToString:_lastAppliedDeviceUID]) {
        float restored = [adm savedVolumeForDeviceUID:newUID defaultVolume:_masterVolume];
        if (fabsf(restored - _masterVolume) > 0.005f) {
            _masterVolume = restored;
            _mixerNode.outputVolume = restored;
            [[NSUserDefaults standardUserDefaults] setFloat:restored forKey:@"masterVolume"];
        }
        _lastAppliedDeviceUID = [newUID copy];
    }

    [self applyAudioDeviceAndLatencySettings];
}

- (void)handleSoundPacksChanged:(NSNotification *)notification {
    // Hot-reload active custom keyboard or mouse pack if files changed on disk
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.customPack) {
            for (CustomSoundPack *p in [SoundPackManager sharedManager].keyboardPacks) {
                if ([p.folderPath isEqualToString:self.customPack.folderPath]) {
                    self->_customPack = p;
                    [self reloadBuffers];
                    break;
                }
            }
        }
        if (self.customMousePack) {
            for (CustomSoundPack *p in [SoundPackManager sharedManager].mousePacks) {
                if ([p.folderPath isEqualToString:self.customMousePack.folderPath]) {
                    self->_customMousePack = p;
                    [self reloadMouseBuffers];
                    break;
                }
            }
        }
    });
}

- (void)applyAudioDeviceAndLatencySettings {
    dispatch_async(_audioQueue, ^{
        [[AudioDeviceManager sharedManager] applyOutputDeviceAndLatencyToAudioUnit:self->_engine.outputNode.audioUnit];
    });
}

#pragma mark - Idle CPU Sleep Management

- (void)touchAudioActivityOnAudioQueue {
    if (!self->_engineStartedByApp) return;

    if (self->_isEngineSleeping || ![self->_engine isRunning]) {
        NSError *err = nil;
        if ([self->_engine startAndReturnError:&err]) {
            self->_isEngineSleeping = NO;
        }
    }

    if (!self->_idleSleepEnabled) {
        if (self->_idleSleepTimer) {
            dispatch_source_cancel(self->_idleSleepTimer);
            self->_idleSleepTimer = nil;
        }
        return;
    }

    if (!self->_idleSleepTimer) {
        self->_idleSleepTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, self->_audioQueue);
        __weak typeof(self) weakSelf = self;
        dispatch_source_set_event_handler(self->_idleSleepTimer, ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || !strongSelf->_idleSleepEnabled || !strongSelf->_engineStartedByApp) return;
            if ([strongSelf->_engine isRunning]) {
                [strongSelf->_engine pause];
                strongSelf->_isEngineSleeping = YES;
            }
        });
        dispatch_resume(self->_idleSleepTimer);
    }

    dispatch_time_t deadline = dispatch_time(DISPATCH_TIME_NOW, (int64_t)(IDLE_SLEEP_SECONDS * NSEC_PER_SEC));
    dispatch_source_set_timer(self->_idleSleepTimer, deadline, DISPATCH_TIME_FOREVER, (uint64_t)(1.0 * NSEC_PER_SEC));
}

- (void)setIdleSleepEnabled:(BOOL)idleSleepEnabled {
    _idleSleepEnabled = idleSleepEnabled;
    [[NSUserDefaults standardUserDefaults] setBool:idleSleepEnabled forKey:@"idleSleepEnabled"];
    dispatch_async(_audioQueue, ^{
        if (!idleSleepEnabled) {
            if (self->_idleSleepTimer) {
                dispatch_source_cancel(self->_idleSleepTimer);
                self->_idleSleepTimer = nil;
            }
            if (self->_engineStartedByApp && self->_isEngineSleeping) {
                [self touchAudioActivityOnAudioQueue];
            }
        } else {
            [self touchAudioActivityOnAudioQueue];
        }
    });
}

#pragma mark - EQ, Lube, & Room Reverb

- (void)setToneBalance:(float)toneBalance {
    _toneBalance = fmaxf(-1.0f, fminf(1.0f, toneBalance));
    [self applyToneBalance:_toneBalance];
}

- (void)applyToneBalance:(float)tone {
    if (!_eqNode || _eqNode.bands.count < 2) return;

    AVAudioUnitEQFilterParameters *lowBand = _eqNode.bands[0];
    AVAudioUnitEQFilterParameters *highBand = _eqNode.bands[1];

    if (fabsf(tone) < 0.05f) {
        lowBand.gain = 0.0f;
        highBand.gain = 0.0f;
    } else if (tone < 0) {
        float t = -tone;
        lowBand.gain = t * 8.0f;
        highBand.gain = -t * 6.0f;
    } else {
        float t = tone;
        lowBand.gain = -t * 3.0f;
        highBand.gain = t * 7.5f;
    }
}

- (void)setKrytoxLubeEnabled:(BOOL)krytoxLubeEnabled {
    _krytoxLubeEnabled = krytoxLubeEnabled;
    [self applyKrytoxLube:krytoxLubeEnabled];
    [[NSUserDefaults standardUserDefaults] setBool:krytoxLubeEnabled forKey:@"krytoxLube"];
}

- (void)applyKrytoxLube:(BOOL)lubed {
    if (!_eqNode || _eqNode.bands.count < 4) return;

    AVAudioUnitEQFilterParameters *scratchBand = _eqNode.bands[2];
    AVAudioUnitEQFilterParameters *cutoffBand = _eqNode.bands[3];

    if (lubed) {
        scratchBand.gain = -5.5f;
        scratchBand.bypass = NO;
        cutoffBand.filterType = AVAudioUnitEQFilterTypeLowPass;
        cutoffBand.frequency = 7200.0f;
        cutoffBand.bypass = NO;
    } else {
        scratchBand.gain = 0.0f;
        scratchBand.bypass = YES;
        cutoffBand.bypass = YES;
    }
}

- (void)setRoomAcousticPreset:(ClackityRoomAcousticPreset)roomAcousticPreset {
    _roomAcousticPreset = roomAcousticPreset;
    [[NSUserDefaults standardUserDefaults] setInteger:roomAcousticPreset forKey:@"roomAcousticPreset"];

    dispatch_async(_audioQueue, ^{
        AVAudioFormat *stereoFormat = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:44100.0 channels:2];
        if (roomAcousticPreset == ClackityRoomAcousticDirect) {
            if (self->_reverbNode) {
                [self->_engine disconnectNodeOutput:self->_sourceNode];
                [self->_engine disconnectNodeOutput:self->_reverbNode];
                [self->_engine detachNode:self->_reverbNode];
                self->_reverbNode = nil;
                [self->_engine connect:self->_sourceNode to:self->_eqNode format:stereoFormat];
            }
        } else {
            if (!self->_reverbNode) {
                self->_reverbNode = [[AVAudioUnitReverb alloc] init];
                [self->_engine attachNode:self->_reverbNode];
                [self->_engine disconnectNodeOutput:self->_sourceNode];
                [self->_engine connect:self->_sourceNode to:self->_reverbNode format:stereoFormat];
                [self->_engine connect:self->_reverbNode to:self->_eqNode format:stereoFormat];
            }
            [self applyRoomAcousticPreset:roomAcousticPreset];
        }
    });
}

- (void)applyRoomAcousticPreset:(ClackityRoomAcousticPreset)preset {
    if (!_reverbNode) return;

    switch (preset) {
        case ClackityRoomAcousticHardwoodDesk:
            [_reverbNode loadFactoryPreset:AVAudioUnitReverbPresetSmallRoom];
            _reverbNode.wetDryMix = 18.0f;
            _reverbNode.bypass = NO;
            break;
        case ClackityRoomAcousticStudioFoam:
            [_reverbNode loadFactoryPreset:AVAudioUnitReverbPresetMediumChamber];
            _reverbNode.wetDryMix = 28.0f;
            _reverbNode.bypass = NO;
            break;
        case ClackityRoomAcousticOpenLoft:
            [_reverbNode loadFactoryPreset:AVAudioUnitReverbPresetLargeRoom];
            _reverbNode.wetDryMix = 40.0f;
            _reverbNode.bypass = NO;
            break;
        case ClackityRoomAcousticDirect:
        default:
            _reverbNode.wetDryMix = 0.0f;
            _reverbNode.bypass = YES;
            break;
    }
}

- (void)setKeyPitchRowMappingEnabled:(BOOL)keyPitchRowMappingEnabled {
    _keyPitchRowMappingEnabled = keyPitchRowMappingEnabled;
    [[NSUserDefaults standardUserDefaults] setBool:keyPitchRowMappingEnabled forKey:@"keyPitchRowMapping"];
}

- (void)setSpatialWidth:(float)spatialWidth {
    _spatialWidth = fmaxf(0.0f, fminf(2.0f, spatialWidth));
    [[NSUserDefaults standardUserDefaults] setFloat:_spatialWidth forKey:@"spatialWidth"];
}

- (void)setPitchVariation:(float)pitchVariation {
    _pitchVariation = fmaxf(0.0f, fminf(0.20f, pitchVariation));
    [[NSUserDefaults standardUserDefaults] setFloat:_pitchVariation forKey:@"pitchVariation"];
}

- (void)setSpringPingEnabled:(BOOL)springPingEnabled {
    _springPingEnabled = springPingEnabled;
    if (springPingEnabled && !_springPingBox) {
        _springPingBox = [[ClackitySampleBox alloc] initWithPCMBuffer:[SoundSynthesizer springPingBuffer]];
    } else if (!springPingEnabled) {
        _springPingBox = nil;
    }
    [[NSUserDefaults standardUserDefaults] setBool:springPingEnabled forKey:@"springPing"];
}

- (void)handleEngineConfigurationChange:(NSNotification *)notification {
    dispatch_async(_audioQueue, ^{
        NSError *error = nil;
        if ([self->_engine isRunning]) {
            [self->_engine stop];
        }

        [[AudioDeviceManager sharedManager] applyOutputDeviceAndLatencyToAudioUnit:self->_engine.outputNode.audioUnit];

        AVAudioFormat *stereoFormat = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:44100.0 channels:2];
        [self->_engine disconnectNodeOutput:self->_eqNode];
        [self->_engine connect:self->_eqNode to:self->_mixerNode format:stereoFormat];

        [self->_engine disconnectNodeOutput:self->_sourceNode];
        if (self->_reverbNode) {
            [self->_engine disconnectNodeOutput:self->_reverbNode];
            [self->_engine connect:self->_sourceNode to:self->_reverbNode format:stereoFormat];
            [self->_engine connect:self->_reverbNode to:self->_eqNode format:stereoFormat];
        } else {
            [self->_engine connect:self->_sourceNode to:self->_eqNode format:stereoFormat];
        }

        if (self->_engineStartedByApp && !self->_isEngineSleeping) {
            [self->_engine startAndReturnError:&error];
        }
    });
}

- (void)start {
    _engineStartedByApp = YES;
    dispatch_async(_audioQueue, ^{
        [self touchAudioActivityOnAudioQueue];
    });
}

- (void)stop {
    _engineStartedByApp = NO;
    if (_idleSleepTimer) {
        dispatch_source_cancel(_idleSleepTimer);
        _idleSleepTimer = nil;
    }
    if ([_engine isRunning]) {
        [_engine stop];
    }
    _isEngineSleeping = NO;
}

- (void)setMasterVolume:(float)masterVolume {
    _masterVolume = fmaxf(0.0f, fminf(1.0f, masterVolume));
    _mixerNode.outputVolume = _masterVolume;
    [[AudioDeviceManager sharedManager] saveVolume:_masterVolume forDeviceUID:[AudioDeviceManager sharedManager].activeDeviceUID];
}

- (void)setCustomPack:(CustomSoundPack *)customPack {
    _customPack = customPack;
    [self reloadBuffers];
}

- (void)setCurrentProfile:(ClackitySoundProfile)currentProfile {
    if (_currentProfile == currentProfile) return;
    _currentProfile = currentProfile;
    if (!_customPack) [self reloadBuffers];
}

- (void)setCustomMousePack:(CustomSoundPack *)customMousePack {
    _customMousePack = customMousePack;
    [self reloadMouseBuffers];
}

- (void)setCurrentMouseProfile:(ClackityMouseProfile)currentMouseProfile {
    if (_currentMouseProfile == currentMouseProfile) return;
    _currentMouseProfile = currentMouseProfile;
    [[NSUserDefaults standardUserDefaults] setInteger:currentMouseProfile forKey:@"selectedMouseProfile"];
    if (!_customMousePack) [self reloadMouseBuffers];
}

- (void)reloadBuffers {
    unsigned long request = atomic_fetch_add(&_bufferRequest, 1) + 1;
    NSString *packName = [_customPack.name copy];
    NSString *packPath = [_customPack.folderPath copy];
    ClackitySoundProfile profile = _currentProfile;
    dispatch_async(_bufferPreparationQueue, ^{
        if (request != atomic_load(&self->_bufferRequest)) return;

        CustomSoundPack *pack = nil;
        NSMutableDictionary<NSString *, ClackitySampleBox *> *sampleBank = nil;
        if (packPath) {
            pack = [[CustomSoundPack alloc] initWithName:packName folderPath:packPath];
            [pack loadBuffers];
        } else {
            sampleBank = [NSMutableDictionary dictionary];
            for (ClackityKeyCategory category = ClackityKeyCategoryStandard;
                 category <= ClackityKeyCategoryModifier; category++) {
                if (request != atomic_load(&self->_bufferRequest)) return;
                for (int isKeyUp = 0; isKeyUp <= 1; isKeyUp++) {
                    for (int variant = 0; variant < 4; variant++) {
                        AVAudioPCMBuffer *buffer = [SoundSynthesizer bufferForProfile:profile
                                                                            category:category
                                                                             isKeyUp:isKeyUp
                                                                           variation:variant];
                        if (buffer) {
                            ClackitySampleBox *box = [[ClackitySampleBox alloc] initWithPCMBuffer:buffer];
                            if (box) {
                                sampleBank[[NSString stringWithFormat:@"%ld_%d_%d", (long)category, isKeyUp, variant]] = box;
                            }
                        }
                    }
                }
            }
        }

        dispatch_async(self->_audioQueue, ^{
            if (request != atomic_load(&self->_bufferRequest)) return;
            self->_playbackPack = pack;
            self->_synthSampleBank = sampleBank;
            [self->_customPackBoxMap removeAllObjects];
            [self drainGarbageRing];
        });
    });
}

- (void)reloadMouseBuffers {
    unsigned long request = atomic_fetch_add(&_mouseBufferRequest, 1) + 1;
    NSString *packName = [_customMousePack.name copy];
    NSString *packPath = [_customMousePack.folderPath copy];
    ClackityMouseProfile mProfile = _currentMouseProfile;
    dispatch_async(_bufferPreparationQueue, ^{
        if (request != atomic_load(&self->_mouseBufferRequest)) return;

        CustomSoundPack *pack = nil;
        NSMutableDictionary<NSString *, ClackitySampleBox *> *sampleBank = nil;
        if (packPath) {
            pack = [[CustomSoundPack alloc] initWithName:packName folderPath:packPath];
            [pack loadBuffers];
        } else {
            sampleBank = [NSMutableDictionary dictionary];
            for (ClackityKeyCategory category = ClackityKeyCategoryMouseLeft;
                 category <= ClackityKeyCategoryMouseScroll; category++) {
                if (request != atomic_load(&self->_mouseBufferRequest)) return;
                for (int isKeyUp = 0; isKeyUp <= 1; isKeyUp++) {
                    for (int variant = 0; variant < 4; variant++) {
                        AVAudioPCMBuffer *buffer = [SoundSynthesizer bufferForMouseProfile:mProfile
                                                                                 category:category
                                                                                  isKeyUp:isKeyUp
                                                                                variation:variant];
                        if (buffer) {
                            ClackitySampleBox *box = [[ClackitySampleBox alloc] initWithPCMBuffer:buffer];
                            if (box) {
                                sampleBank[[NSString stringWithFormat:@"%ld_%d_%d", (long)category, isKeyUp, variant]] = box;
                            }
                        }
                    }
                }
            }
        }

        dispatch_async(self->_audioQueue, ^{
            if (request != atomic_load(&self->_mouseBufferRequest)) return;
            self->_playbackMousePack = pack;
            self->_mouseSampleBank = sampleBank;
            [self drainGarbageRing];
        });
    });
}

- (nullable ClackitySampleBox *)sampleBoxForPCMBuffer:(nullable AVAudioPCMBuffer *)buffer {
    if (!buffer) return nil;
    ClackitySampleBox *box = [_customPackBoxMap objectForKey:buffer];
    if (!box) {
        box = [[ClackitySampleBox alloc] initWithPCMBuffer:buffer];
        if (box) {
            [_customPackBoxMap setObject:box forKey:buffer];
        }
    }
    return box;
}

- (float)panForKeyCode:(int64_t)keyCode {
    float base = 0.0f;
    switch (keyCode) {
        case 50: case 18: case 12: case 0: case 6: case 48: case 57: case 56: case 59:
            base = -0.35f; break;
        case 19: case 13: case 1: case 7:
            base = -0.25f; break;
        case 20: case 14: case 2: case 8:
            base = -0.15f; break;
        case 21: case 23: case 15: case 3: case 9:
            base = -0.07f; break;
        case 22: case 17: case 5: case 11: case 49:
            base = 0.0f; break;
        case 26: case 16: case 4: case 45:
            base = 0.07f; break;
        case 28: case 32: case 38: case 46:
            base = 0.15f; break;
        case 25: case 34: case 40: case 43:
            base = 0.22f; break;
        case 29: case 31: case 37: case 47:
            base = 0.28f; break;
        case 27: case 24: case 35: case 33: case 30: case 42: case 41: case 39: case 44: case 36: case 51: case 60:
            base = 0.35f; break;
        default:
            base = 0.0f; break;
    }

    // Adaptive spatial width: wider headphone staging vs gentle stereo pan on speakers
    BOOL isHeadphones = [AudioDeviceManager sharedManager].isCurrentDeviceHeadphones;
    float deviceFactor = isHeadphones ? 1.25f : 0.75f;
    return fmaxf(-1.0f, fminf(1.0f, base * _spatialWidth * deviceFactor));
}

- (float)pitchMultiplierForKeyCode:(int64_t)keyCode {
    if (!_keyPitchRowMappingEnabled) return 1.0f;

    switch (keyCode) {
        case 53:
        case 122: case 120: case 99: case 118: case 96: case 97:
        case 98: case 100: case 101: case 109: case 103: case 111:
            return 1.08f;
        case 50:
        case 18: case 19: case 20: case 21: case 23: case 22:
        case 26: case 28: case 25: case 29: case 27: case 24:
            return 1.05f;
        case 48:
        case 12: case 13: case 14: case 15: case 17: case 16:
        case 32: case 34: case 31: case 35: case 33: case 30: case 42:
            return 1.025f;
        case 57:
        case 0: case 1: case 2: case 3: case 5: case 4:
        case 38: case 40: case 37: case 41: case 39: case 36:
            return 1.00f;
        case 56: case 60:
        case 6: case 7: case 8: case 9: case 11:
        case 45: case 46: case 43: case 47: case 44:
            return 0.965f;
        case 59: case 58: case 55: case 49: case 54: case 61:
        case 123: case 124: case 125: case 126:
            return 0.92f;
        default:
            return 1.00f;
    }
}

- (double)randomContinuousPitchOffset {
    if (_pitchVariation <= 0.001f) return 1.0;
    // Continuous real-time random pitch offset in [-pitchVariation, +pitchVariation]
    double unit = ((double)arc4random() / (double)UINT32_MAX) * 2.0 - 1.0;
    return 1.0 + unit * (double)_pitchVariation;
}

- (void)playSpringPing {
    if (!_springPingBox || self.isEffectivelyMuted) return;
    dispatch_async(_audioQueue, ^{
        [self touchAudioActivityOnAudioQueue];
        [self enqueueSampleBox:self->_springPingBox pan:0.0f gain:0.40f pitchRatio:1.0];
    });
}

- (void)playBufferWithCategory:(ClackityKeyCategory)category keyCode:(int64_t)keyCode isKeyUp:(BOOL)isKeyUp {
    if (_isMeetingMuted || _isGamingMuted || _isMusicMuted || _isCleaningMuted || self.isHeadphoneMuted || [[HardwareMonitor sharedMonitor] shouldMuteAudio]) return;

    BOOL isMouse = (category >= ClackityKeyCategoryMouseLeft);
    if (!isMouse && !_keySoundsEnabled) return;
    if (isKeyUp && !_keyUpSoundsEnabled) return;
    if (category == ClackityKeyCategoryModifier && _muteModifiers) return;

    int variant = arc4random_uniform(4);
    float pan = _spatialAudioEnabled ? [self panForKeyCode:keyCode] : 0.0f;
    float rowPitchRatio = isMouse ? 1.0f : [self pitchMultiplierForKeyCode:keyCode];
    double totalPitchRatio = (double)rowPitchRatio * [self randomContinuousPitchOffset];

    float velocityMultiplier = 1.0f;
    if (_velocityDynamicsEnabled && !isKeyUp && !isMouse) {
        static uint64_t lastKeyTime = 0;
        static mach_timebase_info_data_t tb;
        if (tb.denom == 0) mach_timebase_info(&tb);

        uint64_t now = mach_absolute_time();
        if (lastKeyTime > 0) {
            uint64_t deltaNs = (now - lastKeyTime) * tb.numer / tb.denom;
            double deltaMs = deltaNs / 1000000.0;

            if (deltaMs < 130.0) {
                float ratio = (float)(1.0 - (deltaMs / 130.0));
                velocityMultiplier = 1.0f + (ratio * 0.15f);
            } else if (deltaMs > 400.0) {
                velocityMultiplier = 0.90f;
            }
        }
        lastKeyTime = now;
    }

    float hwScale = [[HardwareMonitor sharedMonitor] volumeMultiplier];
    float randomVolumeVariance = 0.94f + (float)arc4random_uniform(120) / 1000.0f;
    float gain = randomVolumeVariance * velocityMultiplier * hwScale;

    dispatch_async(_audioQueue, ^{
        ClackitySampleBox *box = nil;
        if (isMouse) {
            if (self->_playbackMousePack) {
                AVAudioPCMBuffer *pcm = [self->_playbackMousePack bufferForCategory:category keyCode:-1 isKeyUp:isKeyUp];
                box = [self sampleBoxForPCMBuffer:pcm];
            } else if (self->_playbackPack) {
                AVAudioPCMBuffer *pcm = [self->_playbackPack bufferForCategory:category keyCode:-1 isKeyUp:isKeyUp];
                box = [self sampleBoxForPCMBuffer:pcm];
            }
            if (!box) {
                NSString *mKey = [NSString stringWithFormat:@"%ld_%d_%d", (long)category, isKeyUp, variant];
                box = self->_mouseSampleBank[mKey];
            }
        } else {
            if (self->_playbackPack) {
                AVAudioPCMBuffer *pcm = [self->_playbackPack bufferForCategory:category keyCode:keyCode isKeyUp:isKeyUp];
                box = [self sampleBoxForPCMBuffer:pcm];
            } else {
                NSString *cacheKey = [NSString stringWithFormat:@"%ld_%d_%d", (long)category, isKeyUp, variant];
                box = self->_synthSampleBank[cacheKey];
            }
        }
        if (!box) return;

        [self touchAudioActivityOnAudioQueue];
        [self enqueueSampleBox:box pan:pan gain:gain pitchRatio:totalPitchRatio];
    });
}

- (void)setTypewriterModeEnabled:(BOOL)typewriterModeEnabled {
    _typewriterModeEnabled = typewriterModeEnabled;
    if (typewriterModeEnabled) {
        if (!_typewriterBellBox) _typewriterBellBox = [[ClackitySampleBox alloc] initWithPCMBuffer:[SoundSynthesizer typewriterMarginBellBuffer]];
        if (!_typewriterReturnBox) _typewriterReturnBox = [[ClackitySampleBox alloc] initWithPCMBuffer:[SoundSynthesizer typewriterCarriageReturnBuffer]];
        if (!_typewriterRatchetBox) _typewriterRatchetBox = [[ClackitySampleBox alloc] initWithPCMBuffer:[SoundSynthesizer typewriterBackspaceRatchetBuffer]];
    } else {
        _typewriterBellBox = nil;
        _typewriterReturnBox = nil;
        _typewriterRatchetBox = nil;
    }
    [[NSUserDefaults standardUserDefaults] setBool:typewriterModeEnabled forKey:@"typewriterModeEnabled"];
}

- (void)setTypewriterBellEnabled:(BOOL)typewriterBellEnabled {
    _typewriterBellEnabled = typewriterBellEnabled;
    [[NSUserDefaults standardUserDefaults] setBool:typewriterBellEnabled forKey:@"typewriterBellEnabled"];
}

- (void)setTypewriterRatchetEnabled:(BOOL)typewriterRatchetEnabled {
    _typewriterRatchetEnabled = typewriterRatchetEnabled;
    [[NSUserDefaults standardUserDefaults] setBool:typewriterRatchetEnabled forKey:@"typewriterRatchetEnabled"];
}

- (void)setTypewriterReturnGlideEnabled:(BOOL)typewriterReturnGlideEnabled {
    _typewriterReturnGlideEnabled = typewriterReturnGlideEnabled;
    [[NSUserDefaults standardUserDefaults] setBool:typewriterReturnGlideEnabled forKey:@"typewriterReturnGlideEnabled"];
}

- (void)setTypewriterMarginBellOnly:(BOOL)typewriterMarginBellOnly {
    _typewriterMarginBellOnly = typewriterMarginBellOnly;
    [[NSUserDefaults standardUserDefaults] setBool:typewriterMarginBellOnly forKey:@"typewriterMarginBellOnly"];
}

- (void)setTypewriterMarginLength:(NSInteger)typewriterMarginLength {
    _typewriterMarginLength = typewriterMarginLength;
    [[NSUserDefaults standardUserDefaults] setInteger:typewriterMarginLength forKey:@"typewriterMarginLength"];
}

- (void)playTypewriterBell {
    if (self.isEffectivelyMuted) return;
    if (!_typewriterBellBox) _typewriterBellBox = [[ClackitySampleBox alloc] initWithPCMBuffer:[SoundSynthesizer typewriterMarginBellBuffer]];
    ClackitySampleBox *box = _typewriterBellBox;
    if (!box) return;
    float pan = _spatialAudioEnabled ? fmaxf(-1.0f, fminf(1.0f, 0.35f * _spatialWidth)) : 0.0f;
    dispatch_async(_audioQueue, ^{
        [self touchAudioActivityOnAudioQueue];
        [self enqueueSampleBox:box pan:pan gain:0.90f pitchRatio:1.0];
    });
}

- (void)playTypewriterCarriageReturn {
    if (self.isEffectivelyMuted) return;
    if (!_typewriterReturnBox) _typewriterReturnBox = [[ClackitySampleBox alloc] initWithPCMBuffer:[SoundSynthesizer typewriterCarriageReturnBuffer]];
    ClackitySampleBox *box = _typewriterReturnBox;
    if (!box) return;
    float pan = _spatialAudioEnabled ? fmaxf(-1.0f, fminf(1.0f, -0.15f * _spatialWidth)) : 0.0f;
    dispatch_async(_audioQueue, ^{
        [self touchAudioActivityOnAudioQueue];
        [self enqueueSampleBox:box pan:pan gain:0.95f pitchRatio:1.0];
    });
}

- (void)playTypewriterRatchet {
    if (self.isEffectivelyMuted) return;
    if (!_typewriterRatchetBox) _typewriterRatchetBox = [[ClackitySampleBox alloc] initWithPCMBuffer:[SoundSynthesizer typewriterBackspaceRatchetBuffer]];
    ClackitySampleBox *box = _typewriterRatchetBox;
    if (!box) return;
    float pan = _spatialAudioEnabled ? fmaxf(-1.0f, fminf(1.0f, 0.20f * _spatialWidth)) : 0.0f;
    dispatch_async(_audioQueue, ^{
        [self touchAudioActivityOnAudioQueue];
        [self enqueueSampleBox:box pan:pan gain:0.85f pitchRatio:1.0];
    });
}

- (void)playKeyWithCategory:(ClackityKeyCategory)category keyCode:(int64_t)keyCode isKeyUp:(BOOL)isKeyUp {
    [self playBufferWithCategory:category keyCode:keyCode isKeyUp:isKeyUp];

    if (isKeyUp && _springPingEnabled && !self.isEffectivelyMuted && _keySoundsEnabled && category <= ClackityKeyCategoryModifier) {
        [self playSpringPing];
    }

    if (_typewriterModeEnabled && !isKeyUp && !self.isEffectivelyMuted && _keySoundsEnabled) {
        if (category == ClackityKeyCategoryEnter) {
            if (_typewriterReturnGlideEnabled) {
                [self playTypewriterCarriageReturn];
            }
            if (!_typewriterMarginBellOnly && _typewriterBellEnabled) {
                [self playTypewriterBell];
            }
            _currentLineCharCount = 0;
            _marginBellFired = NO;
        } else if (category == ClackityKeyCategoryBackspace) {
            if (_typewriterRatchetEnabled) {
                [self playTypewriterRatchet];
            }
            if (_currentLineCharCount > 0) {
                _currentLineCharCount--;
            }
            if (_currentLineCharCount < _typewriterMarginLength) {
                _marginBellFired = NO;
            }
        } else if (category <= ClackityKeyCategoryModifier) {
            _currentLineCharCount++;
            if (_typewriterBellEnabled && !_marginBellFired && _currentLineCharCount >= _typewriterMarginLength) {
                _marginBellFired = YES;
                [self playTypewriterBell];
            }
        }
    }
}

- (void)playKeyWithCategory:(ClackityKeyCategory)category isKeyUp:(BOOL)isKeyUp {
    [self playBufferWithCategory:category keyCode:49 isKeyUp:isKeyUp];
}

- (void)playMouseClick:(BOOL)isRightClick isUp:(BOOL)isUp {
    if (_isMeetingMuted || _isGamingMuted || _isMusicMuted || _isCleaningMuted || self.isHeadphoneMuted || !_mouseSoundsEnabled) return;
    ClackityKeyCategory cat = isRightClick ? ClackityKeyCategoryMouseRight : ClackityKeyCategoryMouseLeft;
    int64_t dummyCode = isRightClick ? 36 : 48;
    [self playBufferWithCategory:cat keyCode:dummyCode isKeyUp:isUp];
}

- (void)playScroll {
    if (_isMeetingMuted || _isGamingMuted || _isMusicMuted || _isCleaningMuted || self.isHeadphoneMuted || !_scrollSoundsEnabled) return;
    [self playBufferWithCategory:ClackityKeyCategoryMouseScroll keyCode:49 isKeyUp:NO];
}

- (void)playForceClickSound {
    if (_isMeetingMuted || _isGamingMuted || _isMusicMuted || _isCleaningMuted || self.isHeadphoneMuted || !_mouseSoundsEnabled || !_forceClickSoundEnabled) return;
    [self playBufferWithCategory:ClackityKeyCategoryEnter keyCode:36 isKeyUp:NO];
}

- (void)toggleMute {
    _keySoundsEnabled = !_keySoundsEnabled;
    [[NSUserDefaults standardUserDefaults] setBool:_keySoundsEnabled forKey:@"keySoundsEnabled"];
}

@end
