#import "SoundPackManager.h"
#import "CommunitySoundPacks.h"
#import <fcntl.h>

@implementation CustomSoundPack {
    NSMutableDictionary<NSString *, AVAudioPCMBuffer *> *_loadedAudioFileCache;
}

- (instancetype)initWithName:(NSString *)name folderPath:(NSString *)folderPath {
    self = [super init];
    if (self) {
        _name = name;
        _folderPath = folderPath;
        _category = @"keyboard";
        _buffers = [NSMutableDictionary dictionary];
        _bufferPools = [NSMutableDictionary dictionary];
        _loadedAudioFileCache = [NSMutableDictionary dictionary];
    }
    return self;
}

- (nullable AVAudioPCMBuffer *)loadBufferFromFileNames:(NSArray<NSString *> *)candidates {
    NSFileManager *fm = [NSFileManager defaultManager];
    AVAudioFormat *standardFormat = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:44100.0 channels:1];

    for (NSString *name in candidates) {
        if (![name isKindOfClass:[NSString class]] || name.length == 0) continue;

        AVAudioPCMBuffer *cached = _loadedAudioFileCache[name];
        if (cached) return cached;

        NSArray<NSString *> *searchPaths = @[
            [_folderPath stringByAppendingPathComponent:name],
            [_folderPath stringByAppendingPathComponent:[@"press" stringByAppendingPathComponent:name]],
            [_folderPath stringByAppendingPathComponent:[@"release" stringByAppendingPathComponent:name]]
        ];

        for (NSString *path in searchPaths) {
            if ([fm fileExistsAtPath:path]) {
                NSURL *url = [NSURL fileURLWithPath:path];
                NSError *error = nil;
                AVAudioFile *file = [[AVAudioFile alloc] initForReading:url error:&error];
                if (file && !error) {
                    AVAudioFormat *srcFormat = file.processingFormat;
                    AVAudioFrameCount capacity = (AVAudioFrameCount)file.length;
                    AVAudioPCMBuffer *srcBuffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:srcFormat frameCapacity:capacity];
                    if (![file readIntoBuffer:srcBuffer error:&error]) continue;

                    AVAudioPCMBuffer *finalBuffer = srcBuffer;
                    if (srcFormat.sampleRate != 44100.0 || srcFormat.channelCount != 1) {
                        AVAudioConverter *converter = [[AVAudioConverter alloc] initFromFormat:srcFormat toFormat:standardFormat];
                        if (converter) {
                            double ratio = 44100.0 / srcFormat.sampleRate;
                            AVAudioFrameCount dstCapacity = (AVAudioFrameCount)(capacity * ratio) + 100;
                            AVAudioPCMBuffer *dstBuffer = [[AVAudioPCMBuffer alloc] initWithPCMFormat:standardFormat frameCapacity:dstCapacity];

                            NSError *convError = nil;
                            [converter convertToBuffer:dstBuffer error:&convError withInputFromBlock:^AVAudioBuffer * _Nullable(AVAudioFrameCount inNumberOfFrames, AVAudioConverterInputStatus * _Nonnull outStatus) {
                                *outStatus = AVAudioConverterInputStatus_HaveData;
                                return srcBuffer;
                            }];

                            if (!convError && dstBuffer.frameLength > 0) {
                                finalBuffer = dstBuffer;
                            }
                        }
                    }

                    if (finalBuffer) {
                        _loadedAudioFileCache[name] = finalBuffer;
                        return finalBuffer;
                    }
                }
            }
        }
    }
    return nil;
}

- (NSArray<AVAudioPCMBuffer *> *)loadBuffersFromMappingValue:(id)val {
    NSMutableArray<AVAudioPCMBuffer *> *out = [NSMutableArray array];
    if ([val isKindOfClass:[NSString class]]) {
        AVAudioPCMBuffer *b = [self loadBufferFromFileNames:@[val]];
        if (b) [out addObject:b];
    } else if ([val isKindOfClass:[NSArray class]]) {
        for (id item in (NSArray *)val) {
            if ([item isKindOfClass:[NSString class]]) {
                AVAudioPCMBuffer *b = [self loadBufferFromFileNames:@[item]];
                if (b) [out addObject:b];
            }
        }
    }
    return out;
}

+ (NSDictionary<NSString *, NSNumber *> *)keyNameToCGKeyCodeMap {
    static NSDictionary<NSString *, NSNumber *> *map = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        map = @{
            @"a": @(0), @"s": @(1), @"d": @(2), @"f": @(3), @"h": @(4), @"g": @(5),
            @"z": @(6), @"x": @(7), @"c": @(8), @"v": @(9), @"b": @(11), @"q": @(12),
            @"w": @(13), @"e": @(14), @"r": @(15), @"y": @(16), @"t": @(17),
            @"1": @(18), @"2": @(19), @"3": @(20), @"4": @(21), @"6": @(22), @"5": @(23),
            @"equal": @(24), @"9": @(25), @"7": @(26), @"minus": @(27), @"8": @(28), @"0": @(29),
            @"rightbracket": @(30), @"o": @(31), @"u": @(32), @"leftbracket": @(33), @"i": @(34),
            @"p": @(35), @"return": @(36), @"enter": @(36), @"l": @(37), @"j": @(38),
            @"quote": @(39), @"k": @(40), @"semicolon": @(41), @"backslash": @(42),
            @"comma": @(43), @"slash": @(44), @"n": @(45), @"m": @(46), @"period": @(47),
            @"tab": @(48), @"space": @(49), @"grave": @(50), @"backspace": @(51), @"delete": @(51),
            @"escape": @(53), @"esc": @(53),
            @"command": @(55), @"cmd": @(55), @"shift": @(56), @"capslock": @(57),
            @"option": @(58), @"alt": @(58), @"control": @(59), @"ctrl": @(59),
            @"rightshift": @(60), @"rightoption": @(61), @"rightcontrol": @(62),
            @"left": @(123), @"right": @(124), @"down": @(125), @"up": @(126)
        };
    });
    return map;
}

- (BOOL)loadBuffers {
    [_buffers removeAllObjects];
    [_bufferPools removeAllObjects];
    [_loadedAudioFileCache removeAllObjects];

    // Check for config.json (Mechvibes / Klack / Thock format)
    NSString *configPath = [_folderPath stringByAppendingPathComponent:@"config.json"];
    NSData *configData = [NSData dataWithContentsOfFile:configPath];
    NSDictionary *defines = nil;
    NSArray *defaults = nil;
    NSDictionary *soundsDict = nil;

    if (configData) {
        NSDictionary *json = [NSJSONSerialization JSONObjectWithData:configData options:0 error:nil];
        if ([json isKindOfClass:[NSDictionary class]]) {
            NSString *customName = json[@"name"];
            if ([customName isKindOfClass:[NSString class]] && customName.length > 0) {
                _name = customName;
            }
            NSString *cat = json[@"category"];
            if ([cat isKindOfClass:[NSString class]] && [cat.lowercaseString isEqualToString:@"mouse"]) {
                _category = @"mouse";
            } else {
                _category = @"keyboard";
            }
            NSString *uuid = json[@"uuid"] ?: json[@"id"];
            if ([uuid isKindOfClass:[NSString class]] && uuid.length > 0) {
                _packUUID = uuid;
            }
            defines = json[@"defines"] ?: json[@"mappings"];
            defaults = [json[@"defaults"] isKindOfClass:[NSArray class]] ? json[@"defaults"] : nil;
            soundsDict = [json[@"sounds"] isKindOfClass:[NSDictionary class]] ? json[@"sounds"] : nil;
        }
    }

    // Thock-style sounds: { "down": [...], "up": [...] }
    if ([soundsDict isKindOfClass:[NSDictionary class]]) {
        NSArray<AVAudioPCMBuffer *> *downPool = [self loadBuffersFromMappingValue:soundsDict[@"down"] ?: soundsDict[@"default"]];
        if (downPool.count > 0) {
            if ([_category isEqualToString:@"mouse"]) {
                _bufferPools[@"5_0"] = downPool;
                _bufferPools[@"6_0"] = downPool;
                _buffers[@"5_0"] = downPool.firstObject;
                _buffers[@"6_0"] = downPool.firstObject;
            } else {
                _bufferPools[@"0_0"] = downPool;
                _buffers[@"0_0"] = downPool.firstObject;
            }
        }
        NSArray<AVAudioPCMBuffer *> *upPool = [self loadBuffersFromMappingValue:soundsDict[@"up"]];
        if (upPool.count > 0) {
            if ([_category isEqualToString:@"mouse"]) {
                _bufferPools[@"5_1"] = upPool;
                _bufferPools[@"6_1"] = upPool;
                _buffers[@"5_1"] = upPool.firstObject;
                _buffers[@"6_1"] = upPool.firstObject;
            } else {
                _bufferPools[@"0_1"] = upPool;
                _buffers[@"0_1"] = upPool.firstObject;
            }
        }
    }

    // Check defines/mappings from config.json
    if ([defines isKindOfClass:[NSDictionary class]]) {
        NSDictionary<NSString *, NSNumber *> *keyMap = [CustomSoundPack keyNameToCGKeyCodeMap];

        // Mouse mappings in Thock / custom packs
        if ([_category isEqualToString:@"mouse"]) {
            NSArray<AVAudioPCMBuffer *> *leftDown = [self loadBuffersFromMappingValue:defines[@"left"] ?: defines[@"mouse_left"] ?: defines[@"down"] ?: defines[@"1"]];
            NSArray<AVAudioPCMBuffer *> *leftUp = [self loadBuffersFromMappingValue:defines[@"left_up"] ?: defines[@"left-up"] ?: defines[@"up"]];
            NSArray<AVAudioPCMBuffer *> *rightDown = [self loadBuffersFromMappingValue:defines[@"right"] ?: defines[@"mouse_right"] ?: defines[@"2"]] ?: leftDown;
            NSArray<AVAudioPCMBuffer *> *rightUp = [self loadBuffersFromMappingValue:defines[@"right_up"] ?: defines[@"right-up"] ?: defines[@"up"]] ?: leftUp;
            NSArray<AVAudioPCMBuffer *> *scroll = [self loadBuffersFromMappingValue:defines[@"scroll"] ?: defines[@"wheel"]];

            if (leftDown.count > 0) { _bufferPools[@"5_0"] = leftDown; _buffers[@"5_0"] = leftDown.firstObject; }
            if (leftUp.count > 0) { _bufferPools[@"5_1"] = leftUp; _buffers[@"5_1"] = leftUp.firstObject; }
            if (rightDown.count > 0) { _bufferPools[@"6_0"] = rightDown; _buffers[@"6_0"] = rightDown.firstObject; }
            if (rightUp.count > 0) { _bufferPools[@"6_1"] = rightUp; _buffers[@"6_1"] = rightUp.firstObject; }
            if (scroll.count > 0) { _bufferPools[@"7_0"] = scroll; _buffers[@"7_0"] = scroll.firstObject; }
        }

        // Space
        NSArray<AVAudioPCMBuffer *> *sp = [self loadBuffersFromMappingValue:defines[@"57"] ?: defines[@"SPACE"] ?: defines[@"space"]];
        if (sp.count > 0) { _bufferPools[@"1_0"] = sp; _buffers[@"1_0"] = sp.firstObject; }
        NSArray<AVAudioPCMBuffer *> *spUp = [self loadBuffersFromMappingValue:defines[@"57-up"] ?: defines[@"SPACE_UP"] ?: defines[@"space-up"] ?: defines[@"space_up"]];
        if (spUp.count > 0) { _bufferPools[@"1_1"] = spUp; _buffers[@"1_1"] = spUp.firstObject; }

        // Enter
        NSArray<AVAudioPCMBuffer *> *ent = [self loadBuffersFromMappingValue:defines[@"28"] ?: defines[@"ENTER"] ?: defines[@"enter"] ?: defines[@"return"]];
        if (ent.count > 0) { _bufferPools[@"2_0"] = ent; _buffers[@"2_0"] = ent.firstObject; }
        NSArray<AVAudioPCMBuffer *> *entUp = [self loadBuffersFromMappingValue:defines[@"28-up"] ?: defines[@"ENTER_UP"] ?: defines[@"enter-up"] ?: defines[@"enter_up"]];
        if (entUp.count > 0) { _bufferPools[@"2_1"] = entUp; _buffers[@"2_1"] = entUp.firstObject; }

        // Backspace
        NSArray<AVAudioPCMBuffer *> *bs = [self loadBuffersFromMappingValue:defines[@"14"] ?: defines[@"BACKSPACE"] ?: defines[@"backspace"] ?: defines[@"delete"]];
        if (bs.count > 0) { _bufferPools[@"3_0"] = bs; _buffers[@"3_0"] = bs.firstObject; }
        NSArray<AVAudioPCMBuffer *> *bsUp = [self loadBuffersFromMappingValue:defines[@"14-up"] ?: defines[@"BACKSPACE_UP"] ?: defines[@"backspace-up"] ?: defines[@"backspace_up"]];
        if (bsUp.count > 0) { _bufferPools[@"3_1"] = bsUp; _buffers[@"3_1"] = bsUp.firstObject; }

        // Modifiers
        NSArray<AVAudioPCMBuffer *> *mod = [self loadBuffersFromMappingValue:defines[@"42"] ?: defines[@"15"] ?: defines[@"56"] ?: defines[@"29"] ?: defines[@"SHIFT"] ?: defines[@"shift"]];
        if (mod.count > 0) { _bufferPools[@"4_0"] = mod; _buffers[@"4_0"] = mod.firstObject; }

        // Generic down/up keys in defines
        NSArray<AVAudioPCMBuffer *> *defDown = [self loadBuffersFromMappingValue:defines[@"down"] ?: defines[@"default"]];
        if (defDown.count > 0 && !_buffers[@"0_0"]) {
            _bufferPools[@"0_0"] = defDown;
            _buffers[@"0_0"] = defDown.firstObject;
        }
        NSArray<AVAudioPCMBuffer *> *defUp = [self loadBuffersFromMappingValue:defines[@"up"] ?: defines[@"default_up"]];
        if (defUp.count > 0 && !_buffers[@"0_1"]) {
            _bufferPools[@"0_1"] = defUp;
            _buffers[@"0_1"] = defUp.firstObject;
        }

        // Per-key CGKeyCode overrides (e.g., "a", "s", "space", "a-up")
        for (NSString *rawKey in defines) {
            if (![rawKey isKindOfClass:[NSString class]]) continue;
            NSString *lower = rawKey.lowercaseString;
            BOOL isUp = NO;
            NSString *baseName = lower;
            if ([lower hasSuffix:@"-up"]) {
                isUp = YES;
                baseName = [lower substringToIndex:lower.length - 3];
            } else if ([lower hasSuffix:@"_up"]) {
                isUp = YES;
                baseName = [lower substringToIndex:lower.length - 3];
            }
            NSNumber *cgCode = keyMap[baseName];
            if (cgCode) {
                NSArray<AVAudioPCMBuffer *> *pool = [self loadBuffersFromMappingValue:defines[rawKey]];
                if (pool.count > 0) {
                    NSString *poolKey = [NSString stringWithFormat:@"key_%ld_%d", (long)cgCode.integerValue, isUp ? 1 : 0];
                    _bufferPools[poolKey] = pool;
                }
            }
        }

        // Regular key variations (from Mechvibes keys 2..6 or 16..20)
        for (int v = 0; v < 5; v++) {
            NSString *k = [NSString stringWithFormat:@"%d", v + 2];
            id f = defines[k] ?: defines[[NSString stringWithFormat:@"%d", v + 16]];
            NSArray<AVAudioPCMBuffer *> *pool = [self loadBuffersFromMappingValue:f];
            if (pool.count > 0) {
                _buffers[[NSString stringWithFormat:@"0_0_%d", v]] = pool.firstObject;
            }
        }
    }

    // Fallback key pool from defaults array (random multi-sample support)
    if ([defaults isKindOfClass:[NSArray class]] && defaults.count > 0) {
        NSArray<AVAudioPCMBuffer *> *defPool = [self loadBuffersFromMappingValue:defaults];
        if (defPool.count > 0) {
            if ([_category isEqualToString:@"mouse"]) {
                if (!_bufferPools[@"5_0"]) _bufferPools[@"5_0"] = defPool;
                if (!_bufferPools[@"6_0"]) _bufferPools[@"6_0"] = defPool;
                if (!_buffers[@"5_0"]) _buffers[@"5_0"] = defPool.firstObject;
                if (!_buffers[@"6_0"]) _buffers[@"6_0"] = defPool.firstObject;
            } else {
                if (!_bufferPools[@"0_0"]) _bufferPools[@"0_0"] = defPool;
                if (!_buffers[@"0_0"]) _buffers[@"0_0"] = defPool.firstObject;
            }
        }
    }

    // Standard key variations
    NSArray *keyFiles = @[
        @[@"key_0.wav", @"GENERIC_R0.mp3", @"1.wav", @"down.wav", @"q.wav"],
        @[@"key_1.wav", @"GENERIC_R1.mp3", @"2.wav", @"w.wav"],
        @[@"key_2.wav", @"GENERIC_R2.mp3", @"3.wav", @"e.wav"],
        @[@"key_3.wav", @"GENERIC_R3.mp3", @"4.wav", @"r.wav"],
        @[@"key_4.wav", @"GENERIC_R4.mp3", @"5.wav", @"t.wav"]
    ];
    for (int v = 0; v < 5; v++) {
        AVAudioPCMBuffer *varBuf = [self loadBufferFromFileNames:keyFiles[v]];
        if (varBuf) {
            _buffers[[NSString stringWithFormat:@"0_0_%d", v]] = varBuf;
        }
    }

    // Standard key down & up
    AVAudioPCMBuffer *keyDown = _buffers[@"0_0"] ?: _buffers[@"0_0_0"] ?: [self loadBufferFromFileNames:@[@"down.wav", @"press.wav", @"key_down.wav", @"key.wav", @"1.wav", @"GENERIC.mp3", @"q.wav"]];
    AVAudioPCMBuffer *keyUp = _buffers[@"0_1"] ?: [self loadBufferFromFileNames:@[@"up.wav", @"release.wav", @"key_up.wav", @"keyup.wav", @"GENERIC.mp3"]];

    // Spacebar
    AVAudioPCMBuffer *spaceDown = _buffers[@"1_0"] ?: [self loadBufferFromFileNames:@[@"space.wav", @"spacebar.wav", @"space_down.wav", @"SPACE.mp3"]] ?: keyDown;
    AVAudioPCMBuffer *spaceUp = _buffers[@"1_1"] ?: [self loadBufferFromFileNames:@[@"space_up.wav", @"spacebar_up.wav", @"release/SPACE.mp3"]] ?: keyUp;

    // Enter
    AVAudioPCMBuffer *enterDown = _buffers[@"2_0"] ?: [self loadBufferFromFileNames:@[@"enter.wav", @"return.wav", @"enter_down.wav", @"ENTER.mp3"]] ?: keyDown;
    AVAudioPCMBuffer *enterUp = _buffers[@"2_1"] ?: [self loadBufferFromFileNames:@[@"enter_up.wav", @"return_up.wav", @"release/ENTER.mp3"]] ?: keyUp;

    // Backspace
    AVAudioPCMBuffer *backspaceDown = _buffers[@"3_0"] ?: [self loadBufferFromFileNames:@[@"backspace.wav", @"delete.wav", @"backspace_down.wav", @"BACKSPACE.mp3"]] ?: keyDown;
    AVAudioPCMBuffer *backspaceUp = _buffers[@"3_1"] ?: [self loadBufferFromFileNames:@[@"backspace_up.wav", @"delete_up.wav", @"release/BACKSPACE.mp3"]] ?: keyUp;

    // Modifier (Shift, Cmd, Opt)
    AVAudioPCMBuffer *modDown = _buffers[@"4_0"] ?: [self loadBufferFromFileNames:@[@"shift.wav", @"modifier.wav", @"caps lock.wav", @"tab.wav"]] ?: keyDown;
    AVAudioPCMBuffer *modUp = _buffers[@"4_1"] ?: [self loadBufferFromFileNames:@[@"shift_up.wav", @"modifier_up.wav"]] ?: keyUp;

    // Mouse click
    AVAudioPCMBuffer *click = _buffers[@"5_0"] ?: [self loadBufferFromFileNames:@[@"click.wav", @"mouse.wav", @"mouse_down.wav", @"left.wav", @"left.mp3", @"click.mp3"]];
    AVAudioPCMBuffer *clickUp = _buffers[@"5_1"] ?: [self loadBufferFromFileNames:@[@"click_up.wav", @"mouse_up.wav", @"left_up.wav", @"left_up.mp3"]];

    // Mouse scroll
    AVAudioPCMBuffer *scroll = _buffers[@"7_0"] ?: [self loadBufferFromFileNames:@[@"scroll.wav", @"wheel.wav", @"scroll.mp3"]];

    if (keyDown && ![_category isEqualToString:@"mouse"]) _buffers[@"0_0"] = keyDown;
    if (keyUp && ![_category isEqualToString:@"mouse"]) _buffers[@"0_1"] = keyUp;
    if (spaceDown && ![_category isEqualToString:@"mouse"]) _buffers[@"1_0"] = spaceDown;
    if (spaceUp && ![_category isEqualToString:@"mouse"]) _buffers[@"1_1"] = spaceUp;
    if (enterDown && ![_category isEqualToString:@"mouse"]) _buffers[@"2_0"] = enterDown;
    if (enterUp && ![_category isEqualToString:@"mouse"]) _buffers[@"2_1"] = enterUp;
    if (backspaceDown && ![_category isEqualToString:@"mouse"]) _buffers[@"3_0"] = backspaceDown;
    if (backspaceUp && ![_category isEqualToString:@"mouse"]) _buffers[@"3_1"] = backspaceUp;
    if (modDown && ![_category isEqualToString:@"mouse"]) _buffers[@"4_0"] = modDown;
    if (modUp && ![_category isEqualToString:@"mouse"]) _buffers[@"4_1"] = modUp;
    if (click) {
        if (!_buffers[@"5_0"]) _buffers[@"5_0"] = click;
        if (!_buffers[@"6_0"]) _buffers[@"6_0"] = click;
    }
    if (clickUp) {
        if (!_buffers[@"5_1"]) _buffers[@"5_1"] = clickUp;
        if (!_buffers[@"6_1"]) _buffers[@"6_1"] = clickUp;
    }
    if (scroll) _buffers[@"7_0"] = scroll;

    [_loadedAudioFileCache removeAllObjects];
    return (_buffers.count > 0 || _bufferPools.count > 0);
}

- (BOOL)loadMetadataOnly {
    NSString *configPath = [_folderPath stringByAppendingPathComponent:@"config.json"];
    NSData *configData = [NSData dataWithContentsOfFile:configPath];
    if (configData) {
        NSDictionary *json = [NSJSONSerialization JSONObjectWithData:configData options:0 error:nil];
        if ([json isKindOfClass:[NSDictionary class]]) {
            NSString *customName = json[@"name"];
            if ([customName isKindOfClass:[NSString class]] && customName.length > 0) {
                _name = customName;
            }
            NSString *cat = json[@"category"];
            if ([cat isKindOfClass:[NSString class]] && [cat.lowercaseString isEqualToString:@"mouse"]) {
                _category = @"mouse";
            } else {
                _category = @"keyboard";
            }
            NSString *uuid = json[@"uuid"] ?: json[@"id"];
            if ([uuid isKindOfClass:[NSString class]] && uuid.length > 0) {
                _packUUID = uuid;
            }
            return YES;
        }
    }
    NSArray<NSString *> *audioExts = @[@"wav", @"mp3", @"m4a", @"aiff", @"caf"];
    BOOL hasAudio = NO;
    BOOL onlyMouseFiles = YES;
    for (NSString *sub in [[NSFileManager defaultManager] subpathsAtPath:_folderPath]) {
        if ([audioExts containsObject:sub.pathExtension.lowercaseString]) {
            hasAudio = YES;
            NSString *low = sub.lastPathComponent.lowercaseString;
            if (!([low containsString:@"click"] || [low containsString:@"mouse"] || [low containsString:@"scroll"] || [low containsString:@"left"] || [low containsString:@"right"])) {
                onlyMouseFiles = NO;
            }
        }
    }
    if (hasAudio && onlyMouseFiles) {
        _category = @"mouse";
    }
    return hasAudio;
}

- (nullable AVAudioPCMBuffer *)randomBufferFromPool:(NSArray<AVAudioPCMBuffer *> *)pool {
    if (pool.count == 0) return nil;
    if (pool.count == 1) return pool[0];
    return pool[arc4random_uniform((uint32_t)pool.count)];
}

- (nullable AVAudioPCMBuffer *)bufferForCategory:(NSInteger)category isKeyUp:(BOOL)isKeyUp {
    return [self bufferForCategory:category keyCode:-1 isKeyUp:isKeyUp];
}

- (nullable AVAudioPCMBuffer *)bufferForCategory:(NSInteger)category keyCode:(int64_t)keyCode isKeyUp:(BOOL)isKeyUp {
    // 1. Exact per-key override pool if present
    if (category < 5 && keyCode >= 0) {
        NSString *keyPoolKey = [NSString stringWithFormat:@"key_%ld_%d", (long)keyCode, isKeyUp ? 1 : 0];
        NSArray<AVAudioPCMBuffer *> *keyPool = _bufferPools[keyPoolKey];
        if (keyPool.count > 0) {
            return [self randomBufferFromPool:keyPool];
        }
    }

    // 2. Category + direction pool (e.g. "0_0", "1_0", "5_0")
    NSString *catKey = [NSString stringWithFormat:@"%ld_%d", (long)category, isKeyUp ? 1 : 0];
    NSArray<AVAudioPCMBuffer *> *catPool = _bufferPools[catKey];
    if (catPool.count > 0) {
        return [self randomBufferFromPool:catPool];
    }

    // 3. Standard key variations (key_0..key_4)
    if (category == 0 && !isKeyUp) {
        int v = arc4random_uniform(5);
        AVAudioPCMBuffer *varBuf = _buffers[[NSString stringWithFormat:@"0_0_%d", v]];
        if (varBuf) return varBuf;
    }

    AVAudioPCMBuffer *buf = _buffers[catKey];

    // Mouse clicks (5, 6) and scroll (7) should only return dedicated mouse buffers, never fall back to keyboard keydown!
    if (category >= 5) {
        return buf;
    }

    if (!buf && isKeyUp) {
        NSArray<AVAudioPCMBuffer *> *upPool = _bufferPools[@"0_1"];
        if (upPool.count > 0) return [self randomBufferFromPool:upPool];
        buf = _buffers[@"0_1"];
    }
    if (!buf) {
        NSArray<AVAudioPCMBuffer *> *downPool = _bufferPools[@"0_0"];
        if (downPool.count > 0) return [self randomBufferFromPool:downPool];
        buf = _buffers[@"0_0"];
    }
    return buf;
}

@end

@implementation SoundPackManager {
    dispatch_source_t _dirWatchSource;
    int _dirFD;
    BOOL _debounceScheduled;
}

+ (instancetype)sharedManager {
    static SoundPackManager *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[SoundPackManager alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _customPacks = [NSMutableArray array];
        _dirFD = -1;
        [self rescanPacks];
        [self startWatchingSoundPacksDirectory];
    }
    return self;
}

- (void)dealloc {
    [self stopWatchingSoundPacksDirectory];
}

- (NSArray<CustomSoundPack *> *)keyboardPacks {
    NSMutableArray<CustomSoundPack *> *out = [NSMutableArray array];
    for (CustomSoundPack *p in _customPacks) {
        if (![p.category isEqualToString:@"mouse"]) {
            [out addObject:p];
        }
    }
    return out;
}

- (NSArray<CustomSoundPack *> *)mousePacks {
    NSMutableArray<CustomSoundPack *> *out = [NSMutableArray array];
    for (CustomSoundPack *p in _customPacks) {
        if ([p.category isEqualToString:@"mouse"]) {
            [out addObject:p];
        }
    }
    return out;
}

- (NSString *)soundPacksDirectory {
    NSString *appSupport = [NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES) firstObject];
    NSString *dir = [appSupport stringByAppendingPathComponent:@"Clackity/SoundPacks"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return dir;
}

- (void)startWatchingSoundPacksDirectory {
    if (_dirWatchSource) return;
    NSString *dir = [self soundPacksDirectory];
    _dirFD = open([dir fileSystemRepresentation], O_EVTONLY);
    if (_dirFD < 0) return;

    __weak typeof(self) weakSelf = self;
    _dirWatchSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_VNODE, (uintptr_t)_dirFD, DISPATCH_VNODE_WRITE | DISPATCH_VNODE_DELETE | DISPATCH_VNODE_RENAME, dispatch_get_main_queue());
    if (!_dirWatchSource) {
        close(_dirFD);
        _dirFD = -1;
        return;
    }

    dispatch_source_set_event_handler(_dirWatchSource, ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || strongSelf->_debounceScheduled) return;
        strongSelf->_debounceScheduled = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            strongSelf->_debounceScheduled = NO;
            [strongSelf rescanPacks];
            [[NSNotificationCenter defaultCenter] postNotificationName:ClackitySoundPacksDidChangeNotification object:nil];
        });
    });

    int fdToClose = _dirFD;
    dispatch_source_set_cancel_handler(_dirWatchSource, ^{
        if (fdToClose >= 0) close(fdToClose);
    });
    dispatch_resume(_dirWatchSource);
}

- (void)stopWatchingSoundPacksDirectory {
    if (_dirWatchSource) {
        dispatch_source_cancel(_dirWatchSource);
        _dirWatchSource = nil;
        _dirFD = -1;
    }
}

- (void)rescanPacks {
    [_customPacks removeAllObjects];
    NSFileManager *fm = [NSFileManager defaultManager];

    // 1. Built-in Studio Sound Packs from Bundle Resources (or local development folder)
    NSString *bundlePacksDir = [[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"SoundPacks"];
    if (![fm fileExistsAtPath:bundlePacksDir]) {
        bundlePacksDir = @"Resources/SoundPacks";
    }
    NSArray *bundleItems = [fm contentsOfDirectoryAtPath:bundlePacksDir error:nil];
    for (NSString *item in bundleItems) {
        if ([item hasPrefix:@"."]) continue;
        NSString *fullPath = [bundlePacksDir stringByAppendingPathComponent:item];
        BOOL isDir = NO;
        if ([fm fileExistsAtPath:fullPath isDirectory:&isDir] && isDir) {
            CustomSoundPack *pack = [[CustomSoundPack alloc] initWithName:item folderPath:fullPath];
            if ([pack loadMetadataOnly]) {
                [_customPacks addObject:pack];
            }
        }
    }

    // 2. User Custom Sound Packs from Application Support
    NSString *dir = [self soundPacksDirectory];
    NSArray *items = [fm contentsOfDirectoryAtPath:dir error:nil];
    for (NSString *item in items) {
        if ([item hasPrefix:@"."]) continue;
        NSString *fullPath = [dir stringByAppendingPathComponent:item];
        BOOL isDir = NO;
        if ([fm fileExistsAtPath:fullPath isDirectory:&isDir] && isDir) {
            BOOL exists = NO;
            for (CustomSoundPack *existing in _customPacks) {
                if ([existing.name isEqualToString:item]) { exists = YES; break; }
            }
            if (!exists) {
                CustomSoundPack *pack = [[CustomSoundPack alloc] initWithName:item folderPath:fullPath];
                if ([pack loadMetadataOnly]) {
                    [_customPacks addObject:pack];
                }
            }
        }
    }
}

- (nullable NSString *)findPackRootInDirectory:(NSString *)dir {
    NSFileManager *fm = [NSFileManager defaultManager];
    if ([fm fileExistsAtPath:[dir stringByAppendingPathComponent:@"config.json"]]) {
        return dir;
    }
    NSArray<NSString *> *audioExts = @[@"wav", @"mp3", @"m4a", @"aiff", @"caf"];
    for (NSString *item in [fm contentsOfDirectoryAtPath:dir error:nil]) {
        if ([audioExts containsObject:item.pathExtension.lowercaseString]) {
            return dir;
        }
    }
    for (NSString *sub in [fm subpathsAtPath:dir]) {
        if ([sub containsString:@"__MACOSX"] || [sub.lastPathComponent hasPrefix:@"."]) continue;
        NSString *full = [dir stringByAppendingPathComponent:sub];
        BOOL isDir = NO;
        if ([fm fileExistsAtPath:full isDirectory:&isDir] && isDir) {
            if ([fm fileExistsAtPath:[full stringByAppendingPathComponent:@"config.json"]]) {
                return full;
            }
            for (NSString *item in [fm contentsOfDirectoryAtPath:full error:nil]) {
                if ([audioExts containsObject:item.pathExtension.lowercaseString]) {
                    return full;
                }
            }
        }
    }
    return nil;
}

- (nullable CustomSoundPack *)importPackFromURL:(NSURL *)url error:(NSError * _Nullable * _Nullable)error {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *srcPath = url.path;
    BOOL isDir = NO;
    if (![fm fileExistsAtPath:srcPath isDirectory:&isDir]) {
        if (error) *error = [NSError errorWithDomain:@"ClackitySoundPack" code:1 userInfo:@{NSLocalizedDescriptionKey: @"Selected file or folder does not exist."}];
        return nil;
    }

    NSString *tempExtractDir = nil;
    NSString *candidateDir = srcPath;

    if (!isDir && [srcPath.pathExtension.lowercaseString isEqualToString:@"zip"]) {
        tempExtractDir = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"clackity_import_%@", [[NSUUID UUID] UUIDString]]];
        [fm createDirectoryAtPath:tempExtractDir withIntermediateDirectories:YES attributes:nil error:nil];

        NSTask *unzip = [[NSTask alloc] init];
        unzip.launchPath = @"/usr/bin/ditto";
        unzip.arguments = @[@"-x", @"-k", srcPath, tempExtractDir];
        [unzip launch];
        [unzip waitUntilExit];
        if (unzip.terminationStatus != 0) {
            [fm removeItemAtPath:tempExtractDir error:nil];
            if (error) *error = [NSError errorWithDomain:@"ClackitySoundPack" code:2 userInfo:@{NSLocalizedDescriptionKey: @"Could not extract the .zip archive."}];
            return nil;
        }
        candidateDir = tempExtractDir;
    } else if (!isDir) {
        if (error) *error = [NSError errorWithDomain:@"ClackitySoundPack" code:3 userInfo:@{NSLocalizedDescriptionKey: @"Please drop or select a Mechvibes/Thock Sound Pack folder or .zip archive."}];
        return nil;
    }

    NSString *packRoot = [self findPackRootInDirectory:candidateDir];
    if (!packRoot) {
        if (tempExtractDir) [fm removeItemAtPath:tempExtractDir error:nil];
        if (error) *error = [NSError errorWithDomain:@"ClackitySoundPack" code:4 userInfo:@{NSLocalizedDescriptionKey: @"No config.json or supported audio files (.wav, .mp3, .m4a) were found in this pack."}];
        return nil;
    }

    NSString *packName = [[url.lastPathComponent stringByDeletingPathExtension] copy];
    NSData *cfgData = [NSData dataWithContentsOfFile:[packRoot stringByAppendingPathComponent:@"config.json"]];
    if (cfgData) {
        NSDictionary *json = [NSJSONSerialization JSONObjectWithData:cfgData options:0 error:nil];
        if ([json isKindOfClass:[NSDictionary class]] && [json[@"name"] isKindOfClass:[NSString class]] && [json[@"name"] length] > 0) {
            packName = json[@"name"];
        }
    }
    packName = [[packName stringByReplacingOccurrencesOfString:@"/" withString:@"-"] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (packName.length == 0) packName = @"Imported Sound Pack";

    NSString *destPath = [[self soundPacksDirectory] stringByAppendingPathComponent:packName];
    [fm removeItemAtPath:destPath error:nil];

    NSError *copyErr = nil;
    if (![fm copyItemAtPath:packRoot toPath:destPath error:&copyErr]) {
        if (tempExtractDir) [fm removeItemAtPath:tempExtractDir error:nil];
        if (error) *error = copyErr;
        return nil;
    }

    if (tempExtractDir) [fm removeItemAtPath:tempExtractDir error:nil];

    CustomSoundPack *testPack = [[CustomSoundPack alloc] initWithName:packName folderPath:destPath];
    if (![testPack loadBuffers]) {
        [fm removeItemAtPath:destPath error:nil];
        if (error) *error = [NSError errorWithDomain:@"ClackitySoundPack" code:5 userInfo:@{NSLocalizedDescriptionKey: @"Pack contained no readable keystroke or mouse audio samples."}];
        return nil;
    }

    [self rescanPacks];
    for (CustomSoundPack *p in _customPacks) {
        if ([p.folderPath isEqualToString:destPath] || [p.name isEqualToString:testPack.name]) {
            return p;
        }
    }
    return testPack;
}

@end
