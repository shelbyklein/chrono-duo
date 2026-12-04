#import <Foundation/Foundation.h>
#import <stdint.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, CTButton) {
    CTButtonB = 0,
    CTButtonY = 1,
    CTButtonSelect = 2,
    CTButtonStart = 3,
    CTButtonUp = 4,
    CTButtonDown = 5,
    CTButtonLeft = 6,
    CTButtonRight = 7,
    CTButtonA = 8,
    CTButtonX = 9,
    CTButtonL = 10,
    CTButtonR = 11
};

typedef NS_ENUM(NSInteger, CTHaptic) {
    CTHapticNone = 0,
    CTHapticTick = 1,
    CTHapticClick = 2,
    CTHapticWin = 3,
    CTHapticHit = 4,
    CTHapticEncounter = 5,
    CTHapticSmash = 6,
    CTHapticMortal = 7,
    CTHapticLevelUp = 8,
    CTHapticDefeat = 9
};

typedef NS_ENUM(NSInteger, CTScene) {
    CTSceneBoot = 0,
    CTSceneTitle = 1,
    CTSceneField = 2,
    CTSceneWorldMap = 3,
    CTSceneBattle = 4,
    CTSceneMenu = 5,
    CTSceneOther = 6
};

typedef NS_ENUM(NSInteger, CTRomStatus) {
    CTRomStatusOk = 0,
    CTRomStatusWrongSize = 1,
    CTRomStatusWrongGame = 2,
    CTRomStatusUnreadable = 3
};

@interface CTTechInfo : NSObject
@property (nonatomic, readonly) NSInteger techId;         // 1..116
@property (nonatomic, readonly, copy) NSString *name;
@property (nonatomic, readonly) NSInteger icon;           // 0x2F magic star or 0
@property (nonatomic, readonly) NSInteger mp;             // single-tech MP cost (0 for combo)
@property (nonatomic, readonly) BOOL learned;
@property (nonatomic, readonly) NSArray<NSNumber *> *memberIds; // participant char ids
@end

@interface CTMemberInfo : NSObject
@property (nonatomic, readonly) NSInteger characterId;   // 0 Crono .. 6 Magus
@property (nonatomic, readonly, copy) NSString *name;
@property (nonatomic, readonly) NSInteger hp, maxHp, mp, maxMp;
@property (nonatomic, readonly) NSInteger level, exp, expNext, tpNext;
@property (nonatomic, readonly) NSInteger power, stamina, speed, magic, hit, evade, magicDefense, attack, defense;
@property (nonatomic, readonly, copy) NSString *weapon, *armor, *helmet, *accessory;
@property (nonatomic, readonly) NSInteger weaponIcon, armorIcon, helmetIcon, accessoryIcon;   // font glyph codes
@property (nonatomic, readonly) NSInteger techsLearned;
@property (nonatomic, readonly) NSArray<CTTechInfo *> *singleTechs;
@property (nonatomic, readonly) NSInteger atb;            // -1 outside battle
@end

@interface CTItemInfo : NSObject
@property (nonatomic, readonly) NSInteger itemId;
@property (nonatomic, readonly, copy) NSString *name;
@property (nonatomic, readonly) NSInteger count;
@property (nonatomic, readonly) NSInteger icon;   // font glyph code (0 none)
@end

@interface CTEnemyInfo : NSObject
@property (nonatomic, readonly) NSInteger slot;
@property (nonatomic, readonly) NSInteger hp, maxHp;
@property (nonatomic, readonly, copy) NSString *name;
@end

@interface CTGameSnapshot : NSObject
@property (nonatomic, readonly) BOOL inGame;
@property (nonatomic, readonly) BOOL fieldIdle;
@property (nonatomic, readonly) CTScene scene;
@property (nonatomic, readonly) NSArray<CTMemberInfo *> *party;     // active members, in order
@property (nonatomic, readonly) NSArray<CTMemberInfo *> *reserve;   // recruited, not in party
@property (nonatomic, readonly) NSArray<CTItemInfo *> *items;
@property (nonatomic, readonly) NSArray<CTTechInfo *> *dualTechs;
@property (nonatomic, readonly) NSArray<CTTechInfo *> *tripleTechs;
@property (nonatomic, readonly) NSArray<CTEnemyInfo *> *enemies;
@property (nonatomic, readonly) NSInteger gold;
@property (nonatomic, readonly) NSInteger playSeconds;
@property (nonatomic, readonly) NSInteger location;
@property (nonatomic, readonly, copy) NSString *locationName;
@property (nonatomic, readonly) uint64_t frame;
@end

typedef void (^CTTopFrameBlock)(const uint32_t *pixels,
                                const uint8_t * _Nullable fixedMask,
                                NSInteger width,
                                NSInteger height,
                                NSInteger shiftX4,
                                NSInteger shiftY4,
                                NSInteger orbitX,
                                NSInteger orbitY,
                                uint64_t generation);

@interface CTEngineBridge : NSObject

@property (nonatomic, readonly) BOOL isRunning;
@property (nonatomic, readonly) NSInteger topWidth;
@property (nonatomic, readonly) NSInteger topHeight;
@property (nonatomic, readonly) BOOL isFastForward;
@property (nonatomic, readonly) CTScene scene;
@property (nonatomic, readonly) BOOL isFieldIdle;
@property (nonatomic, readonly) BOOL hasWalkTarget;
@property (nonatomic, readonly) float walkTargetNormX;
@property (nonatomic, readonly) float walkTargetNormY;
@property (nonatomic, readonly) NSInteger stillSeconds;
@property (nonatomic, readonly) uint64_t topGeneration;
@property (nonatomic, readonly) uint64_t snapshotGeneration;

+ (CTRomStatus)checkROMAtPath:(NSString *)path;

- (BOOL)startWithROMPath:(NSString *)romPath saveDirectory:(NSString *)saveDir;
- (void)stop;
- (void)setPaused:(BOOL)paused;
- (void)suspend;

/// Called from CADisplayLink on every display refresh (timestamp in nanoseconds).
- (void)vsyncWithTimestampNanos:(int64_t)timestampNanos;

- (void)setButton:(CTButton)button pressed:(BOOL)pressed;
- (void)releaseAllButtons;
- (BOOL)setWalkTargetNormX:(CGFloat)nx y:(CGFloat)ny;
- (void)setFollowFingerNormX:(CGFloat)nx y:(CGFloat)ny;
- (void)clearWalkTarget;
- (void)toggleFastForward;
- (void)setFastForwardToggle:(BOOL)enabled;
- (void)setFastForwardHold:(BOOL)held;
- (void)setFastForwardSpeed:(NSInteger)speed;
- (void)setAutoRun:(BOOL)enabled;
- (void)setTopExtraColumns:(NSInteger)extraColumns;
- (void)setHideBattleHud:(BOOL)hide;
- (void)setOverclock:(BOOL)enabled;

/// Lock-free real-time audio pull (called on AVAudioSourceNode render thread).
- (NSInteger)pullAudioFrames:(NSInteger)frameCount
                    intoLeft:(float *)left
                       right:(float *)right;

- (void)withTopFrame:(CTTopFrameBlock)block;

/// The game's 8x8 menu font from the ROM (256 glyphs x 16 bytes, 2bpp), once a ROM is running.
- (nullable NSData *)copyFontData;

/// Latest game state (built on the calling thread from the engine's last frame).
- (nullable CTGameSnapshot *)copySnapshot;

- (CTHaptic)takeHaptic;

/// Save states: slot 0..2. Returns NO if nothing could be saved/loaded.
- (BOOL)saveStateSlot:(NSInteger)slot;
- (BOOL)loadStateSlot:(NSInteger)slot;
- (BOOL)hasStateSlot:(NSInteger)slot;
- (BOOL)resumeAvailable;
- (BOOL)resumeSuspended;
- (void)resetGame;

/// Battery save import: 0 = ok, 1 = not a Chrono Trigger save, 2 = write failed, 3 = read failed.
- (NSInteger)importSaveData:(NSData * _Nullable)data;

@end

NS_ASSUME_NONNULL_END
