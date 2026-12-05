#import "CTEngineBridge.h"
#import <UIKit/UIKit.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cmath>
#include <cstring>
#include <fstream>
#include <mutex>
#include <pthread.h>
#include <string>
#include <thread>
#include <vector>

#include "ct_engine.h"

namespace {

constexpr int kSampleRate = 48000;
constexpr int kFramesPerTick = kSampleRate / 60;  // 800 frames per 60 Hz tick
constexpr size_t kAudioRingCapacity = 16384;      // power of two stereo frames (~340 ms)
constexpr size_t kAudioRingMask = kAudioRingCapacity - 1;

// Lock-free single-producer / single-consumer stereo ring (emulation thread -> CoreAudio).
struct AudioRing {
    int16_t buf[kAudioRingCapacity * 2] = {};
    std::atomic<uint64_t> writePos{0};
    std::atomic<uint64_t> readPos{0};

    void clear() { readPos.store(writePos.load(std::memory_order_relaxed), std::memory_order_release); }

    int64_t availableFrames() const {
        return static_cast<int64_t>(writePos.load(std::memory_order_acquire) - readPos.load(std::memory_order_acquire));
    }

    void push(const int16_t *interleaved, size_t frames) {
        uint64_t w = writePos.load(std::memory_order_relaxed);
        uint64_t r = readPos.load(std::memory_order_acquire);
        size_t freeSpace = kAudioRingCapacity - static_cast<size_t>(w - r);
        if (frames > freeSpace) readPos.store(r + (frames - freeSpace), std::memory_order_release);
        size_t idx = static_cast<size_t>(w & kAudioRingMask);
        size_t first = std::min(frames, kAudioRingCapacity - idx);
        std::memcpy(&buf[idx * 2], interleaved, first * 2 * sizeof(int16_t));
        if (frames > first) std::memcpy(&buf[0], interleaved + first * 2, (frames - first) * 2 * sizeof(int16_t));
        writePos.store(w + frames, std::memory_order_release);
    }

    size_t pull(float *left, float *right, size_t frames) {
        uint64_t w = writePos.load(std::memory_order_acquire);
        uint64_t r = readPos.load(std::memory_order_relaxed);
        size_t take = std::min(frames, static_cast<size_t>(w - r));
        constexpr float kScale = 1.0f / 32768.0f;
        for (size_t i = 0; i < take; i++) {
            size_t idx = static_cast<size_t>((r + i) & kAudioRingMask) * 2;
            left[i] = static_cast<float>(buf[idx]) * kScale;
            right[i] = static_cast<float>(buf[idx + 1]) * kScale;
        }
        readPos.store(r + take, std::memory_order_release);
        return take;
    }
};

struct TopSnapshot {
    std::vector<uint32_t> px;
    int width = 256;
    int height = 224;
    int orbitX = 0;
    int orbitY = 0;
    uint64_t generation = 0;
};

int64_t nowMs() {
    return std::chrono::duration_cast<std::chrono::milliseconds>(
        std::chrono::steady_clock::now().time_since_epoch()).count();
}

// OLED care: shift the picture by up to 2 px every few minutes.
void screenShift(int &dx, int &dy) {
    static const int kOrbit[8][2] = {{0, 0}, {1, 0}, {2, 1}, {2, 2}, {1, 2}, {0, 1}, {1, 1}, {2, 0}};
    int k = static_cast<int>((nowMs() / (3 * 60 * 1000)) % 8);
    dx = kOrbit[k][0];
    dy = kOrbit[k][1];
}

NSString *ns(const std::string &s) { return [NSString stringWithUTF8String:s.c_str()] ?: @""; }

}  // namespace

// MARK: - Snapshot value objects

@interface CTTechInfo ()
@property (nonatomic, readwrite) NSInteger techId;
@property (nonatomic, readwrite, copy) NSString *name;
@property (nonatomic, readwrite) NSInteger icon;
@property (nonatomic, readwrite) NSInteger mp;
@property (nonatomic, readwrite) BOOL learned;
@property (nonatomic, readwrite) NSArray<NSNumber *> *memberIds;
@end
@implementation CTTechInfo
@end

@interface CTMemberInfo ()
@property (nonatomic, readwrite) NSInteger characterId;
@property (nonatomic, readwrite, copy) NSString *name;
@property (nonatomic, readwrite) NSInteger hp, maxHp, mp, maxMp;
@property (nonatomic, readwrite) NSInteger level, exp, expNext, tpNext;
@property (nonatomic, readwrite) NSInteger power, stamina, speed, magic, hit, evade, magicDefense, attack, defense;
@property (nonatomic, readwrite, copy) NSString *weapon, *armor, *helmet, *accessory;
@property (nonatomic, readwrite) NSInteger weaponIcon, armorIcon, helmetIcon, accessoryIcon;
@property (nonatomic, readwrite) NSInteger techsLearned;
@property (nonatomic, readwrite) NSArray<CTTechInfo *> *singleTechs;
@property (nonatomic, readwrite) NSInteger atb;
@end
@implementation CTMemberInfo
@end

@interface CTItemInfo ()
@property (nonatomic, readwrite) NSInteger itemId;
@property (nonatomic, readwrite, copy) NSString *name;
@property (nonatomic, readwrite) NSInteger count;
@property (nonatomic, readwrite) NSInteger icon;
@end
@implementation CTItemInfo
@end

@interface CTEnemyInfo ()
@property (nonatomic, readwrite) NSInteger slot;
@property (nonatomic, readwrite) NSInteger hp, maxHp;
@property (nonatomic, readwrite, copy) NSString *name;
@end
@implementation CTEnemyInfo
@end

@interface CTGameSnapshot ()
@property (nonatomic, readwrite) BOOL inGame;
@property (nonatomic, readwrite) BOOL fieldIdle;
@property (nonatomic, readwrite) CTScene scene;
@property (nonatomic, readwrite) NSArray<CTMemberInfo *> *party;
@property (nonatomic, readwrite) NSArray<CTMemberInfo *> *reserve;
@property (nonatomic, readwrite) NSArray<CTItemInfo *> *items;
@property (nonatomic, readwrite) NSArray<CTTechInfo *> *dualTechs;
@property (nonatomic, readwrite) NSArray<CTTechInfo *> *tripleTechs;
@property (nonatomic, readwrite) NSArray<CTEnemyInfo *> *enemies;
@property (nonatomic, readwrite) NSInteger gold;
@property (nonatomic, readwrite) NSInteger playSeconds;
@property (nonatomic, readwrite) NSInteger location;
@property (nonatomic, readwrite, copy) NSString *locationName;
@property (nonatomic, readwrite) uint64_t frame;
@end
@implementation CTGameSnapshot
@end

// MARK: - Bridge

@implementation CTEngineBridge {
    std::mutex _engineLock;
    std::unique_ptr<ctd::Engine> _engine;
    std::thread _emuThread;
    std::atomic<bool> _running;
    std::atomic<bool> _paused;
    std::atomic<int> _haptic;
    std::atomic<int> _scene;
    std::atomic<bool> _fieldIdle;
    std::atomic<bool> _hasWalkTarget;
    std::atomic<float> _walkTargetNormX, _walkTargetNormY;
    std::atomic<bool> _fastForward;
    std::atomic<bool> _autoRun;
    std::atomic<bool> _hideBattleHud;
    std::atomic<int> _topW, _topH, _topExtra;
    std::atomic<uint64_t> _topGen, _snapGen;
    std::atomic<int64_t> _lastMotionMs;

    // Direct touch-to-move navigation and input composition (protected by _engineLock).
    int _walkMode; // 0 = off, 1 = tap-to-walk, 2 = follow-finger
    int _walkTargetWorldX, _walkTargetWorldY;
    int _stuckRefX, _stuckRefY, _stuckFrames;
    float _followScreenX, _followScreenY;
    bool _userHeld[12];
    bool _navHeld[5]; // up, down, left, right, B (run)
    bool _sentHeld[12];

    std::mutex _vsLock;
    std::condition_variable _vsCv;
    int64_t _vsTime;
    uint64_t _vsCount;

    AudioRing _audioRing;
    float _lastL, _lastR;

    std::mutex _topLock;
    TopSnapshot _topSnap;

    std::mutex _snapLock;
    ctd::Snapshot _gameSnap;
    std::vector<std::string> _itemNames;   // id -> name, filled once the ROM is in
    std::vector<int> _itemIcons;           // id -> icon glyph code
    std::vector<std::string> _techNames;   // 1..116 -> name
    std::vector<int> _techIcons;           // 1..116 -> icon glyph code
    std::vector<int> _techMp;              // 1..56 -> single-tech MP cost
    std::vector<uint8_t> _font;

    // Haptic event tracking (emulation thread only).
    int _prevScene;
    int _prevLevel[7];
    int _prevHp[7];
    size_t _prevEnemies;

    std::vector<uint32_t> _motionPrev;
}

+ (CTRomStatus)checkROMAtPath:(NSString *)path {
    std::ifstream f([path fileSystemRepresentation], std::ios::binary);
    if (!f) return CTRomStatusUnreadable;
    std::vector<uint8_t> data((std::istreambuf_iterator<char>(f)), {});
    if (data.empty()) return CTRomStatusUnreadable;
    switch (ctd::Engine::checkRom(data.data(), data.size())) {
        case ctd::RomCheck::Ok: return CTRomStatusOk;
        case ctd::RomCheck::WrongSize: return CTRomStatusWrongSize;
        default: return CTRomStatusWrongGame;
    }
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _running.store(false);
        _paused.store(false);
        _haptic.store(0);
        _scene.store(0);
        _fieldIdle.store(false);
        _hasWalkTarget.store(false);
        _walkTargetNormX.store(0.5f);
        _walkTargetNormY.store(0.5f);
        _fastForward.store(false);
        _autoRun.store(false);
        _hideBattleHud.store(true);
        _walkMode = 0;
        _walkTargetWorldX = _walkTargetWorldY = 0;
        _stuckRefX = _stuckRefY = _stuckFrames = 0;
        _followScreenX = 128.0f;
        _followScreenY = 112.0f;
        for (int i = 0; i < 12; i++) { _userHeld[i] = false; _sentHeld[i] = false; }
        for (int i = 0; i < 5; i++) _navHeld[i] = false;
        _topW.store(256);
        _topH.store(224);
        _topExtra.store(0);
        _topGen.store(0);
        _snapGen.store(0);
        _lastMotionMs.store(0);
        _vsTime = 0;
        _vsCount = 0;
        _lastL = _lastR = 0;
        _prevScene = 0;
        _prevEnemies = 0;
        for (int i = 0; i < 7; i++) { _prevLevel[i] = 0; _prevHp[i] = 0; }
    }
    return self;
}

- (void)dealloc {
    [self stop];
}

- (BOOL)isRunning { return _running.load(std::memory_order_acquire); }
- (NSInteger)topWidth { return _topW.load(std::memory_order_relaxed); }
- (NSInteger)topHeight { return _topH.load(std::memory_order_relaxed); }
- (BOOL)isFastForward { return _fastForward.load(std::memory_order_relaxed); }
- (CTScene)scene { return static_cast<CTScene>(_scene.load(std::memory_order_relaxed)); }
- (BOOL)isFieldIdle { return _fieldIdle.load(std::memory_order_relaxed); }
- (BOOL)hasWalkTarget { return _hasWalkTarget.load(std::memory_order_relaxed); }
- (float)walkTargetNormX { return _walkTargetNormX.load(std::memory_order_relaxed); }
- (float)walkTargetNormY { return _walkTargetNormY.load(std::memory_order_relaxed); }
- (uint64_t)topGeneration { return _topGen.load(std::memory_order_acquire); }
- (uint64_t)snapshotGeneration { return _snapGen.load(std::memory_order_acquire); }

- (NSInteger)stillSeconds {
    int64_t t = _lastMotionMs.load(std::memory_order_relaxed);
    return t > 0 ? static_cast<NSInteger>((nowMs() - t) / 1000) : 0;
}

- (void)loadBundledSideArtLocked {
    if (!_engine) return;
    NSMutableArray<NSURL *> *urls = [NSMutableArray array];
    NSArray<NSURL *> *sub = [[NSBundle mainBundle] URLsForResourcesWithExtension:@"png" subdirectory:@"WideArt"];
    if (sub) [urls addObjectsFromArray:sub];
    NSArray<NSURL *> *root = [[NSBundle mainBundle] URLsForResourcesWithExtension:@"png" subdirectory:nil];
    if (root) [urls addObjectsFromArray:root];

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    for (NSURL *url in urls) {
        NSString *stem = url.URLByDeletingPathExtension.lastPathComponent;
        if (![stem hasPrefix:@"loc_"]) continue;
        NSString *hexStr = [stem substringFromIndex:4];
        unsigned int locId = 0;
        NSScanner *scanner = [NSScanner scannerWithString:hexStr];
        if (![scanner scanHexInt:&locId] || !scanner.isAtEnd) continue;

        UIImage *img = [UIImage imageWithContentsOfFile:url.path];
        CGImageRef cg = img.CGImage;
        if (!cg) continue;
        const size_t w = CGImageGetWidth(cg);
        const size_t h = CGImageGetHeight(cg);
        if (h != 224 || w < 2 || (w & 1) != 0) continue;

        std::vector<uint8_t> rgba(w * h * 4, 0);
        CGContextRef ctx = CGBitmapContextCreate(rgba.data(), w, h, 8, w * 4, cs,
                                                 kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
        if (!ctx) continue;
        CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), cg);
        CGContextRelease(ctx);

        const int stripW = static_cast<int>(w / 2);
        std::vector<uint32_t> left(static_cast<size_t>(stripW) * 224u);
        std::vector<uint32_t> right(static_cast<size_t>(stripW) * 224u);
        for (size_t y = 0; y < 224; y++) {
            for (int x = 0; x < stripW; x++) {
                const size_t lo = (y * w + static_cast<size_t>(x)) * 4u;
                left[y * static_cast<size_t>(stripW) + static_cast<size_t>(x)] =
                    (uint32_t(rgba[lo]) << 16) | (uint32_t(rgba[lo + 1]) << 8) | uint32_t(rgba[lo + 2]);
                const size_t ro = (y * w + static_cast<size_t>(stripW + x)) * 4u;
                right[y * static_cast<size_t>(stripW) + static_cast<size_t>(x)] =
                    (uint32_t(rgba[ro]) << 16) | (uint32_t(rgba[ro + 1]) << 8) | uint32_t(rgba[ro + 2]);
            }
        }
        _engine->setLocationSideArt(static_cast<int>(locId), stripW, left.data(), right.data());
    }
    CGColorSpaceRelease(cs);
}

- (BOOL)startWithROMPath:(NSString *)romPath saveDirectory:(NSString *)saveDir {
    if (_running.load(std::memory_order_acquire)) return YES;
    std::ifstream f([romPath fileSystemRepresentation], std::ios::binary);
    std::vector<uint8_t> data((std::istreambuf_iterator<char>(f)), {});
    if (data.empty()) return NO;

    {
        std::lock_guard<std::mutex> g(_engineLock);
        _engine = std::make_unique<ctd::Engine>();
        if (!_engine->loadRom(data.data(), data.size(), [saveDir fileSystemRepresentation])) {
            _engine.reset();
            return NO;
        }
        _engine->setFastForwardToggle(_fastForward.load(std::memory_order_relaxed));
        _engine->setWidescreen(_topExtra.load(std::memory_order_relaxed));
        _engine->setHideBattleHud(_hideBattleHud.load(std::memory_order_relaxed));
        [self loadBundledSideArtLocked];
        _topW.store(_engine->topW(), std::memory_order_relaxed);
        _topH.store(_engine->topH(), std::memory_order_relaxed);
        std::lock_guard<std::mutex> s(_snapLock);
        _itemNames.assign(256, std::string());
        _itemIcons.assign(256, 0);
        for (int i = 1; i < 256; i++) {
            _itemNames[i] = _engine->itemName(i);
            _itemIcons[i] = _engine->itemIcon(i);
        }
        _techNames.assign(117, std::string());
        _techIcons.assign(117, 0);
        _techMp.assign(57, 0);
        for (int i = 1; i <= 116; i++) {
            _techNames[i] = _engine->techName(i);
            _techIcons[i] = _engine->techIcon(i);
            if (i <= 56) _techMp[i] = _engine->techMp(i);
        }
        _font = _engine->menuFont();
        _gameSnap = ctd::Snapshot();
    }

    _audioRing.clear();
    _paused.store(false, std::memory_order_release);
    _lastMotionMs.store(nowMs(), std::memory_order_relaxed);
    _running.store(true, std::memory_order_release);
    _emuThread = std::thread([self]() { [self emulationLoop]; });
    return YES;
}

- (void)stop {
    if (!_running.exchange(false, std::memory_order_acq_rel)) return;
    _vsCv.notify_all();
    if (_emuThread.joinable()) _emuThread.join();
    std::lock_guard<std::mutex> g(_engineLock);
    if (_engine) {
        _engine->suspend();
        _engine.reset();
    }
    _audioRing.clear();
}

- (void)setPaused:(BOOL)paused {
    _paused.store(paused, std::memory_order_release);
    std::lock_guard<std::mutex> g(_engineLock);
    if (_engine && paused) {
        [self clearNavLocked];
        _engine->releaseAll();
        _engine->suspend();
    }
    if (paused) _audioRing.clear();
}

- (void)suspend {
    std::lock_guard<std::mutex> g(_engineLock);
    if (_engine) _engine->suspend();
}

- (void)vsyncWithTimestampNanos:(int64_t)timestampNanos {
    {
        std::lock_guard<std::mutex> l(_vsLock);
        _vsTime = timestampNanos;
        _vsCount++;
    }
    _vsCv.notify_one();
}

- (void)syncButtonsLocked {
    if (!_engine) return;
    bool eff[12];
    for (int i = 0; i < 12; i++) eff[i] = _userHeld[i];
    if (_navHeld[0]) eff[ctd::kUp] = true;
    if (_navHeld[1]) eff[ctd::kDown] = true;
    if (_navHeld[2]) eff[ctd::kLeft] = true;
    if (_navHeld[3]) eff[ctd::kRight] = true;
    if (_navHeld[4]) eff[ctd::kB] = true;
    const bool moving = eff[ctd::kUp] || eff[ctd::kDown] || eff[ctd::kLeft] || eff[ctd::kRight];
    if (_autoRun.load(std::memory_order_relaxed) && moving && _engine->canAutoRunNow()) {
        eff[ctd::kB] = true;
    }
    for (int i = 0; i < 12; i++) {
        if (_sentHeld[i] != eff[i]) {
            _sentHeld[i] = eff[i];
            _engine->setButton(i, eff[i]);
        }
    }
}

- (void)setButton:(CTButton)button pressed:(BOOL)pressed {
    if (button < 0 || button >= 12) return;
    std::lock_guard<std::mutex> g(_engineLock);
    if (pressed && (button == CTButtonUp || button == CTButtonDown || button == CTButtonLeft || button == CTButtonRight)) {
        [self clearNavLocked];
    }
    _userHeld[static_cast<int>(button)] = pressed;
    [self syncButtonsLocked];
}

- (void)releaseAllButtons {
    std::lock_guard<std::mutex> g(_engineLock);
    for (int i = 0; i < 12; i++) { _userHeld[i] = false; _sentHeld[i] = false; }
    [self clearNavLocked];
    if (_engine) _engine->releaseAll();
}

- (void)applyNavLockedUp:(bool)up down:(bool)down left:(bool)left right:(bool)right sprint:(bool)sprint {
    _navHeld[0] = up;
    _navHeld[1] = down;
    _navHeld[2] = left;
    _navHeld[3] = right;
    _navHeld[4] = sprint;
    [self syncButtonsLocked];
}

- (void)clearNavLocked {
    _walkMode = 0;
    _stuckFrames = 0;
    _hasWalkTarget.store(false, std::memory_order_relaxed);
    [self applyNavLockedUp:false down:false left:false right:false sprint:false];
}

- (void)stepTouchNavLocked {
    if (!_engine || _walkMode == 0) return;

    if (!_engine->fieldIdleNow()) {
        if (_walkMode == 1) {
            [self clearNavLocked];
        } else {
            [self applyNavLockedUp:false down:false left:false right:false sprint:false];
        }
        return;
    }

    int wx = 0, wy = 0, sx = 128, sy = 112;
    _engine->playerPos(wx, wy, sx, sy);
    int tw = _engine->topW();
    int th = _engine->topH();

    float dx = 0.0f, dy = 0.0f;
    bool sprint = false;

    if (_walkMode == 1) {
        dx = static_cast<float>(_walkTargetWorldX - wx);
        dy = static_cast<float>(_walkTargetWorldY - wy);
        float dist = std::hypot(dx, dy);

        float bsx = static_cast<float>(sx) + dx;
        float bsy = static_cast<float>(sy) + dy;
        _walkTargetNormX.store(std::clamp(bsx / std::max(1, tw), 0.0f, 1.0f), std::memory_order_relaxed);
        _walkTargetNormY.store(std::clamp(bsy / std::max(1, th), 0.0f, 1.0f), std::memory_order_relaxed);
        _hasWalkTarget.store(true, std::memory_order_relaxed);

        if (dist <= 6.0f) {
            [self clearNavLocked];
            return;
        }
        _stuckFrames++;
        if (_stuckFrames >= 20) {
            if (std::abs(wx - _stuckRefX) + std::abs(wy - _stuckRefY) < 2) {
                [self clearNavLocked];
                return;
            }
            _stuckRefX = wx;
            _stuckRefY = wy;
            _stuckFrames = 0;
        }
        sprint = dist >= 56.0f;
    } else if (_walkMode == 2) {
        dx = _followScreenX - static_cast<float>(sx);
        dy = _followScreenY - static_cast<float>(sy);
        float dist = std::hypot(dx, dy);
        _hasWalkTarget.store(false, std::memory_order_relaxed);
        if (dist < 12.0f) {
            [self applyNavLockedUp:false down:false left:false right:false sprint:false];
            return;
        }
        sprint = dist >= 48.0f;
    }

    float ax = std::fabs(dx);
    float ay = std::fabs(dy);
    bool left = false, right = false, up = false, down = false;
    if (ax > 3.0f && ax > ay * 0.414f) {
        if (dx < 0) left = true; else right = true;
    }
    if (ay > 3.0f && ay > ax * 0.414f) {
        if (dy < 0) up = true; else down = true;
    }
    [self applyNavLockedUp:up down:down left:left right:right sprint:sprint];
}

- (BOOL)setWalkTargetNormX:(CGFloat)nx y:(CGFloat)ny {
    std::lock_guard<std::mutex> g(_engineLock);
    if (!_engine || !_engine->fieldIdleNow()) {
        [self clearNavLocked];
        return NO;
    }
    int tw = _engine->topW();
    int th = _engine->topH();
    float gx = static_cast<float>(std::clamp(nx, 0.0, 1.0)) * tw;
    float gy = static_cast<float>(std::clamp(ny, 0.0, 1.0)) * th;
    int wx = 0, wy = 0, sx = 128, sy = 112;
    _engine->playerPos(wx, wy, sx, sy);

    float dx = gx - static_cast<float>(sx);
    float dy = gy - static_cast<float>(sy);
    if (std::hypot(dx, dy) <= 18.0f) {
        [self clearNavLocked];
        return NO;
    }
    _walkTargetWorldX = wx + static_cast<int>(std::lround(dx));
    _walkTargetWorldY = wy + static_cast<int>(std::lround(dy));
    _stuckRefX = wx;
    _stuckRefY = wy;
    _stuckFrames = 0;
    _walkMode = 1;
    _walkTargetNormX.store(static_cast<float>(std::clamp(nx, 0.0, 1.0)), std::memory_order_relaxed);
    _walkTargetNormY.store(static_cast<float>(std::clamp(ny, 0.0, 1.0)), std::memory_order_relaxed);
    _hasWalkTarget.store(true, std::memory_order_relaxed);
    return YES;
}

- (void)setFollowFingerNormX:(CGFloat)nx y:(CGFloat)ny {
    std::lock_guard<std::mutex> g(_engineLock);
    if (!_engine) return;
    _followScreenX = static_cast<float>(std::clamp(nx, 0.0, 1.0)) * _engine->topW();
    _followScreenY = static_cast<float>(std::clamp(ny, 0.0, 1.0)) * _engine->topH();
    _walkMode = 2;
    _hasWalkTarget.store(false, std::memory_order_relaxed);
}

- (void)clearWalkTarget {
    std::lock_guard<std::mutex> g(_engineLock);
    [self clearNavLocked];
}

- (void)toggleFastForward {
    std::lock_guard<std::mutex> g(_engineLock);
    if (_engine) _fastForward.store(_engine->toggleFastForward(), std::memory_order_relaxed);
}

- (void)setFastForwardToggle:(BOOL)enabled {
    _fastForward.store(enabled, std::memory_order_relaxed);
    std::lock_guard<std::mutex> g(_engineLock);
    if (_engine) _engine->setFastForwardToggle(enabled);
}

- (void)setFastForwardHold:(BOOL)held {
    std::lock_guard<std::mutex> g(_engineLock);
    if (_engine) _engine->setFastForwardHold(held);
}

- (void)setFastForwardSpeed:(NSInteger)speed {
    std::lock_guard<std::mutex> g(_engineLock);
    if (_engine) _engine->setFastForwardSpeed(static_cast<int>(speed));
}

- (void)setAutoRun:(BOOL)enabled {
    _autoRun.store(enabled, std::memory_order_relaxed);
    std::lock_guard<std::mutex> g(_engineLock);
    [self syncButtonsLocked];
}

- (void)setTopExtraColumns:(NSInteger)extraColumns {
    int clamped = std::clamp(static_cast<int>(extraColumns), 0, 96);
    _topExtra.store(clamped, std::memory_order_relaxed);
    std::lock_guard<std::mutex> g(_engineLock);
    if (_engine) {
        _engine->setWidescreen(clamped);
        _topW.store(_engine->topW(), std::memory_order_relaxed);
    }
}

- (void)setHideBattleHud:(BOOL)hide {
    _hideBattleHud.store(hide, std::memory_order_relaxed);
    std::lock_guard<std::mutex> g(_engineLock);
    if (_engine) _engine->setHideBattleHud(hide);
}

- (void)setOverclock:(BOOL)enabled {
    std::lock_guard<std::mutex> g(_engineLock);
    if (_engine) _engine->setOverclock(enabled);
}

- (NSInteger)pullAudioFrames:(NSInteger)frameCount intoLeft:(float *)left right:(float *)right {
    if (frameCount <= 0) return 0;
    size_t want = static_cast<size_t>(frameCount);
    size_t got = _audioRing.pull(left, right, want);
    if (got > 0) {
        _lastL = left[got - 1];
        _lastR = right[got - 1];
    }
    if (got < want) {
        float l = _lastL, r = _lastR;   // gentle decay on underrun, no clicks
        for (size_t i = got; i < want; i++) {
            l *= 0.94f;
            r *= 0.94f;
            left[i] = l;
            right[i] = r;
        }
        _lastL = l;
        _lastR = r;
    }
    return static_cast<NSInteger>(got);
}

- (void)withTopFrame:(CTTopFrameBlock)block {
    std::lock_guard<std::mutex> l(_topLock);
    if (_topSnap.px.empty()) return;
    block(_topSnap.px.data(), nullptr, _topSnap.width, _topSnap.height, 0, 0,
          _topSnap.orbitX, _topSnap.orbitY, _topSnap.generation);
}

- (nullable NSData *)copyFontData {
    std::lock_guard<std::mutex> l(_snapLock);
    if (_font.empty()) return nil;
    return [NSData dataWithBytes:_font.data() length:_font.size()];
}

- (CTMemberInfo *)memberFrom:(const ctd::Member &)m {
    CTMemberInfo *o = [CTMemberInfo new];
    o.characterId = m.id;
    o.name = ns(m.name);
    o.hp = m.hp; o.maxHp = m.maxHp; o.mp = m.mp; o.maxMp = m.maxMp;
    o.level = m.level; o.exp = m.exp; o.expNext = m.expNext; o.tpNext = m.tpNext;
    o.power = m.power; o.stamina = m.stamina; o.speed = m.speed; o.magic = m.magic;
    o.hit = m.hit; o.evade = m.evade; o.magicDefense = m.mdef; o.attack = m.attack; o.defense = m.defense;
    auto item = [&](int id) { return (id > 0 && id < (int)_itemNames.size()) ? ns(_itemNames[id]) : @""; };
    auto icon = [&](int id) { return (id > 0 && id < (int)_itemIcons.size()) ? (NSInteger)_itemIcons[id] : (NSInteger)0; };
    o.weaponIcon = icon(m.weapon);
    o.armorIcon = icon(m.armor);
    o.helmetIcon = icon(m.helmet);
    o.accessoryIcon = icon(m.accessory);
    o.weapon = item(m.weapon);
    o.armor = item(m.armor);
    o.helmet = item(m.helmet);
    o.accessory = item(m.accessory);
    o.techsLearned = m.techsLearned;
    NSMutableArray<CTTechInfo *> *singles = [NSMutableArray arrayWithCapacity:8];
    if (m.id >= 0 && m.id < 7) {
        for (int k = 0; k < 8; k++) {
            int tid = m.id * 8 + k + 1;
            CTTechInfo *t = [CTTechInfo new];
            t.techId = tid;
            t.name = (tid < (int)_techNames.size()) ? ns(_techNames[tid]) : @"";
            t.icon = (tid < (int)_techIcons.size()) ? _techIcons[tid] : 0;
            t.mp = (tid < (int)_techMp.size()) ? _techMp[tid] : 0;
            t.learned = ((m.singleTechMask >> (7 - k)) & 1) != 0;
            t.memberIds = @[@(m.id)];
            [singles addObject:t];
        }
    }
    o.singleTechs = singles;
    o.atb = m.atb;
    return o;
}

- (nullable CTGameSnapshot *)copySnapshot {
    static const int kDualPairs[15][2] = {
        {0,1}, {0,2}, {0,3}, {0,4}, {0,5},
        {1,2}, {1,3}, {1,4}, {1,5},
        {2,3}, {2,5}, {3,4}, {3,5}, {4,5}, {2,4}
    };
    static const int kTripleTrios[15][3] = {
        {0,1,2}, {0,1,3}, {0,1,4}, {0,1,5}, {0,2,3},
        {0,2,4}, {0,2,5}, {0,3,4}, {0,3,5}, {0,4,5},
        {1,2,6}, {2,3,6}, {3,4,5}, {1,2,5}, {1,3,4}
    };

    std::lock_guard<std::mutex> l(_snapLock);
    const ctd::Snapshot &s = _gameSnap;
    CTGameSnapshot *o = [CTGameSnapshot new];
    o.inGame = s.inGame;
    o.fieldIdle = s.fieldIdle;
    o.scene = static_cast<CTScene>(s.scene);
    NSMutableArray *party = [NSMutableArray array];
    bool inParty[7] = {};
    for (int p : s.party) {
        if (p < 0 || p >= 7) continue;
        inParty[p] = true;
        [party addObject:[self memberFrom:s.chars[p]]];
    }
    NSMutableArray *reserve = [NSMutableArray array];
    for (int p : s.reserve) {
        if (p < 0 || p >= 7 || inParty[p]) continue;
        [reserve addObject:[self memberFrom:s.chars[p]]];
    }
    NSMutableArray *items = [NSMutableArray arrayWithCapacity:s.items.size()];
    for (const auto &it : s.items) {
        CTItemInfo *i = [CTItemInfo new];
        i.itemId = it.id;
        i.count = it.count;
        i.name = (it.id > 0 && it.id < (int)_itemNames.size()) ? ns(_itemNames[it.id]) : @"";
        i.icon = (it.id > 0 && it.id < (int)_itemIcons.size()) ? _itemIcons[it.id] : 0;
        [items addObject:i];
    }
    NSMutableArray<CTTechInfo *> *duals = [NSMutableArray arrayWithCapacity:45];
    for (int p = 0; p < 15; p++) {
        uint8_t mask = s.dualTechMasks[p];
        for (int k = 0; k < 3; k++) {
            int tid = 57 + p * 3 + k;
            CTTechInfo *t = [CTTechInfo new];
            t.techId = tid;
            t.name = (tid < (int)_techNames.size()) ? ns(_techNames[tid]) : @"";
            t.icon = (tid < (int)_techIcons.size()) ? _techIcons[tid] : 0;
            t.mp = 0;
            t.learned = ((mask >> (7 - k)) & 1) != 0;
            t.memberIds = @[@(kDualPairs[p][0]), @(kDualPairs[p][1])];
            [duals addObject:t];
        }
    }
    NSMutableArray<CTTechInfo *> *triples = [NSMutableArray arrayWithCapacity:15];
    for (int p = 0; p < 15; p++) {
        int tid = 102 + p;
        CTTechInfo *t = [CTTechInfo new];
        t.techId = tid;
        t.name = (tid < (int)_techNames.size()) ? ns(_techNames[tid]) : @"";
        t.icon = (tid < (int)_techIcons.size()) ? _techIcons[tid] : 0;
        t.mp = 0;
        t.learned = ((s.tripleTechMasks[p] >> 7) & 1) != 0;
        t.memberIds = @[@(kTripleTrios[p][0]), @(kTripleTrios[p][1]), @(kTripleTrios[p][2])];
        [triples addObject:t];
    }
    NSMutableArray *enemies = [NSMutableArray array];
    for (const auto &e : s.enemies) {
        CTEnemyInfo *en = [CTEnemyInfo new];
        en.slot = e.slot;
        en.hp = e.hp;
        en.maxHp = e.maxHp;
        en.name = [NSString stringWithUTF8String:e.name.c_str()] ?: @"";
        [enemies addObject:en];
    }
    o.party = party;
    o.reserve = reserve;
    o.items = items;
    o.dualTechs = duals;
    o.tripleTechs = triples;
    o.enemies = enemies;
    o.gold = s.gold;
    o.playSeconds = s.playSeconds;
    o.location = s.location;
    o.locationName = ns(s.locationName);
    o.frame = s.frame;
    return o;
}

- (CTHaptic)takeHaptic {
    return static_cast<CTHaptic>(_haptic.exchange(0, std::memory_order_acq_rel));
}

- (void)raiseHaptic:(CTHaptic)h {
    int cur = _haptic.load(std::memory_order_relaxed);
    while (h > cur && !_haptic.compare_exchange_weak(cur, (int)h, std::memory_order_acq_rel)) {}
}

- (BOOL)saveStateSlot:(NSInteger)slot {
    std::lock_guard<std::mutex> g(_engineLock);
    return _engine && _engine->saveState(static_cast<int>(slot));
}

- (BOOL)loadStateSlot:(NSInteger)slot {
    std::lock_guard<std::mutex> g(_engineLock);
    [self clearNavLocked];
    bool ok = _engine && _engine->loadState(static_cast<int>(slot));
    if (ok) _audioRing.clear();
    return ok;
}

- (BOOL)hasStateSlot:(NSInteger)slot {
    std::lock_guard<std::mutex> g(_engineLock);
    return _engine && _engine->hasState(static_cast<int>(slot));
}

- (BOOL)resumeAvailable {
    std::lock_guard<std::mutex> g(_engineLock);
    return _engine && _engine->resumeAvailable();
}

- (BOOL)resumeSuspended {
    std::lock_guard<std::mutex> g(_engineLock);
    bool ok = _engine && _engine->resume();
    if (ok) _audioRing.clear();
    return ok;
}

- (void)resetGame {
    std::lock_guard<std::mutex> g(_engineLock);
    [self clearNavLocked];
    if (_engine) _engine->reset();
    _audioRing.clear();
}

- (NSInteger)importSaveData:(NSData *)data {
    if (!data) return 3;
    std::lock_guard<std::mutex> g(_engineLock);
    if (!_engine) return 3;
    int code = _engine->importSave(static_cast<const uint8_t *>(data.bytes), static_cast<size_t>(data.length));
    _audioRing.clear();
    return code;
}

#pragma mark - Emulation Thread

- (void)noteMotionPixels:(const uint32_t *)px width:(int)w height:(int)h {
    constexpr int step = 8;
    size_t n = static_cast<size_t>((w + step - 1) / step) * ((h + step - 1) / step);
    if (_motionPrev.size() != n) {
        _motionPrev.assign(n, 0);
        _lastMotionMs.store(nowMs(), std::memory_order_relaxed);
    }
    size_t idx = 0, changed = 0;
    for (int y = 0; y < h; y += step) {
        for (int x = 0; x < w; x += step, idx++) {
            uint32_t c = px[static_cast<size_t>(y) * w + x];
            changed += (c != _motionPrev[idx]);
            _motionPrev[idx] = c;
        }
    }
    if (changed * 100 > n * 3) _lastMotionMs.store(nowMs(), std::memory_order_relaxed);
}

// Haptic cues from game state changes: a battle starting, a battle won, a party member
// falling, a level up.
- (void)trackEventsLocked:(const ctd::Snapshot &)s {
    if (!s.inGame) {
        _prevScene = static_cast<int>(s.scene);
        return;
    }
    int scene = static_cast<int>(s.scene);
    const int battle = static_cast<int>(ctd::Scene::Battle);
    if (scene == battle && _prevScene != battle) [self raiseHaptic:CTHapticEncounter];
    if (scene == battle && _prevEnemies > 0 && s.enemies.empty()) [self raiseHaptic:CTHapticWin];
    for (int p : s.party) {
        if (p < 0 || p >= 7) continue;
        const auto &m = s.chars[p];
        if (_prevLevel[p] > 0 && m.level > _prevLevel[p]) [self raiseHaptic:CTHapticLevelUp];
        if (scene == battle && _prevHp[p] > 0 && m.hp == 0) [self raiseHaptic:CTHapticMortal];
        else if (scene == battle && m.hp < _prevHp[p]) [self raiseHaptic:CTHapticHit];
    }
    for (int i = 0; i < 7; i++) {
        _prevLevel[i] = s.chars[i].level;
        _prevHp[i] = s.chars[i].hp;
    }
    _prevEnemies = scene == battle ? s.enemies.size() : 0;
    _prevScene = scene;
}

- (void)emulationLoop {
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);

    using clock = std::chrono::steady_clock;
    constexpr auto kFramePeriod = std::chrono::nanoseconds(1000000000LL / 60);
    std::vector<int16_t> samples((kFramesPerTick + 16) * 2);

    auto nextTick = clock::now();
    double frameMs = 4.0;
    double hiddenMs = 1.5;

    while (_running.load(std::memory_order_acquire)) {
        if (_paused.load(std::memory_order_acquire)) {
            std::this_thread::sleep_for(std::chrono::milliseconds(20));
            nextTick = clock::now();
            continue;
        }

        // Steady monotonic 60 Hz pacemaker decoupled from main-thread CADisplayLink:
        // stays rock-solid through ProMotion 120/80/60 Hz transitions, screen rotations,
        // and SwiftUI companion re-layouts without ever starving the audio ring buffer.
        auto now = clock::now();
        if (now < nextTick) {
            std::this_thread::sleep_until(nextTick);
            if (!_running.load(std::memory_order_acquire)) break;
        } else if (now - nextTick > kFramePeriod * 4) {
            nextTick = now;
        }
        nextTick += kFramePeriod;

        auto t0 = clock::now();
        auto elapsedMs = [&](clock::time_point a) {
            return std::chrono::duration<double, std::milli>(clock::now() - a).count();
        };

        // Target ~4 frames (67 ms) in the ring buffer to absorb Bluetooth/AirPods IO bursts.
        // Keep exact 0.0% pitch inside a generous +-600-frame deadband; outside it, nudge gently (+-0.25% max).
        int n = kFramesPerTick;
        int64_t fill = _audioRing.availableFrames();
        int64_t err = kFramesPerTick * 4 - fill;
        if (err > 600) {
            n += static_cast<int>(std::min<int64_t>(2, (err - 600) / 300 + 1));
        } else if (err < -600) {
            n -= static_cast<int>(std::min<int64_t>(2, (-err - 600) / 300 + 1));
        }

        {
            std::lock_guard<std::mutex> g(_engineLock);
            if (!_engine) continue;

            const bool ff = _engine->fastForward();
            if (ff) {
                const int speed = std::max(1, _engine->fastForwardSpeed());
                // Never starve audio during heavy FF scenes (e.g. Millennial Fair): if the ring
                // dips below 2 frames, run just 1 visible frame this tick to refill cleanly.
                const double kBudgetMs = 11.5;
                const double availHidden = (fill < kFramesPerTick * 2) ? 0.0 : std::max(0.0, kBudgetMs - frameMs);
                const int budgetExtra = static_cast<int>(availHidden / std::max(0.6, hiddenMs));
                const int plannedExtra = std::clamp(std::min(speed - 1, budgetExtra), 0, speed - 1);
                _engine->setApuClockScale(1.0 / static_cast<double>(1 + plannedExtra));
                for (int extra = 0; extra < plannedExtra && elapsedMs(t0) + hiddenMs + frameMs < kBudgetMs; extra++) {
                    auto h0 = clock::now();
                    [self stepTouchNavLocked];
                    [self syncButtonsLocked];
                    _engine->runFrame(false);
                    hiddenMs = hiddenMs * 0.8 + elapsedMs(h0) * 0.2;
                }
            } else {
                _engine->setApuClockScale(1.0);
            }

            auto f0 = clock::now();
            [self stepTouchNavLocked];
            [self syncButtonsLocked];
            _engine->runFrame(true);
            frameMs = frameMs * 0.8 + elapsedMs(f0) * 0.2;

            if (ff) {
                _engine->setApuClockScale(1.0);
            }

            _engine->audio(samples.data(), n);
            _audioRing.push(samples.data(), static_cast<size_t>(n));

            const int tw = _engine->topW();
            const int th = _engine->topH();
            _topW.store(tw, std::memory_order_relaxed);
            _topH.store(th, std::memory_order_relaxed);
            _fastForward.store(_engine->fastForwardToggled(), std::memory_order_relaxed);

            const ctd::Snapshot &gs = _engine->snapshot();
            _scene.store(static_cast<int>(gs.scene), std::memory_order_relaxed);
            _fieldIdle.store(gs.fieldIdle, std::memory_order_relaxed);
            [self trackEventsLocked:gs];
            if ((gs.frame & 3) == 0) {   // the companion polls at ~10 Hz; 15 Hz copies are plenty
                std::lock_guard<std::mutex> sl(_snapLock);
                _gameSnap = gs;
                _snapGen.fetch_add(1, std::memory_order_release);
            }

            int ox = 0, oy = 0;
            screenShift(ox, oy);
            {
                std::lock_guard<std::mutex> tl(_topLock);
                _topSnap.width = tw;
                _topSnap.height = th;
                _topSnap.orbitX = ox;
                _topSnap.orbitY = oy;
                _topSnap.px.assign(_engine->topPixels(), _engine->topPixels() + static_cast<size_t>(tw) * th);
                _topSnap.generation++;
                _topGen.store(_topSnap.generation, std::memory_order_release);
            }
            [self noteMotionPixels:_engine->topPixels() width:tw height:th];
        }
    }
}

@end
