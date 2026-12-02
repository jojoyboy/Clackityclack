#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>

typedef NS_ENUM(NSInteger, ClackitySoundProfile) {
    // Custom Mechanical Switch Profiles
    ClackitySoundProfileGateronOilKing = 0,   // Deep Thock Linear
    ClackitySoundProfileBobaU4T = 1,          // Thocky Tactile (D-Bump)
    ClackitySoundProfileHolyPanda = 2,        // Snappy Pop Tactile
    ClackitySoundProfileAlpaca = 3,           // Marbly High-Pitched Linear
    ClackitySoundProfileTopre = 4,            // Electro-Capacitive Silent (HHKB)
    ClackitySoundProfileNKCream = 5,          // POM Creamy Linear
    ClackitySoundProfileCherryMXBlack = 6,    // Vintage Hyperglide Nylon
    ClackitySoundProfileKailhBoxWhite = 7,    // Precision Click-Bar
    ClackitySoundProfileModelM = 8,           // IBM Buckling Spring
    ClackitySoundProfileAppleALPS = 9,        // Vintage Apple Extended Keyboard (ALPS)
    
    // Retro & Novelty
    ClackitySoundProfileTypewriter = 10,      // Mechanical Typewriter
    ClackitySoundProfilePop = 11              // Modern Bubble Pop (ASMR)
};

typedef NS_ENUM(NSInteger, ClackityMouseProfile) {
    ClackityMouseProfileMicroswitch = 0,     // Classic Crisp Microswitch (Logitech / Razer style)
    ClackityMouseProfileOpticalGaming = 1,   // Omron / Optical Snappy Gaming Mouse
    ClackityMouseProfileSilentStudio = 2,    // Kailh Silent Studio Mouse
    ClackityMouseProfileVintageTrackball = 3 // Heavy Vintage Trackball / Mouse
};

typedef NS_ENUM(NSInteger, ClackityKeyCategory) {
    ClackityKeyCategoryStandard = 0,
    ClackityKeyCategorySpacebar = 1,
    ClackityKeyCategoryEnter = 2,
    ClackityKeyCategoryBackspace = 3,
    ClackityKeyCategoryModifier = 4,
    ClackityKeyCategoryMouseLeft = 5,
    ClackityKeyCategoryMouseRight = 6,
    ClackityKeyCategoryMouseScroll = 7
};

@interface SoundSynthesizer : NSObject

+ (AVAudioPCMBuffer *)bufferForProfile:(ClackitySoundProfile)profile
                              category:(ClackityKeyCategory)category
                               isKeyUp:(BOOL)isKeyUp
                             variation:(NSInteger)variation;

+ (NSString *)nameForProfile:(ClackitySoundProfile)profile;
+ (NSString *)subtitleForProfile:(ClackitySoundProfile)profile;
+ (NSArray<NSNumber *> *)allProfiles;

+ (AVAudioPCMBuffer *)bufferForMouseProfile:(ClackityMouseProfile)mouseProfile
                                   category:(ClackityKeyCategory)category
                                    isKeyUp:(BOOL)isKeyUp
                                  variation:(NSInteger)variation;
+ (NSString *)nameForMouseProfile:(ClackityMouseProfile)profile;
+ (NSString *)subtitleForMouseProfile:(ClackityMouseProfile)profile;
+ (NSArray<NSNumber *> *)allMouseProfiles;

// Vintage Typewriter Authentic Acoustics
+ (AVAudioPCMBuffer *)typewriterMarginBellBuffer;
+ (AVAudioPCMBuffer *)typewriterCarriageReturnBuffer;
+ (AVAudioPCMBuffer *)typewriterBackspaceRatchetBuffer;

// Spring Ping Synthesis
+ (AVAudioPCMBuffer *)springPingBuffer;

// Legacy / Classic Chime
+ (AVAudioPCMBuffer *)typewriterCarriageReturnBellBuffer;
+ (AVAudioPCMBuffer *)typewriterRatchetBuffer;

@end
