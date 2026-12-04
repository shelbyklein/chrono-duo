// ChronoDuo core: runs the player's own Chrono Trigger (USA) SNES ROM on LakeSnes
// and reads the game's state for the companion screen. Shared by the iOS app and
// the headless test tool. No game content lives here: names, items and text are
// read from the ROM at runtime.
#pragma once
#include <cstddef>
#include <cstdint>
#include <string>
#include <unordered_map>
#include <vector>

struct Snes;

namespace ctd {

// SNES pad bit order (matches LakeSnes snes_setButtonState).
enum Button { kB, kY, kSelect, kStart, kUp, kDown, kLeft, kRight, kA, kX, kL, kR, kButtonCount };

enum class RomCheck { Ok, WrongSize, WrongGame };

struct Member {
  int id = -1;              // 0 Crono .. 6 Magus
  std::string name;
  int hp = 0, maxHp = 0, mp = 0, maxMp = 0;
  int level = 0, exp = 0, expNext = 0, tpNext = 0;
  int power = 0, stamina = 0, speed = 0, magic = 0, hit = 0, evade = 0, mdef = 0;
  int attack = 0, defense = 0;
  int weapon = 0, armor = 0, helmet = 0, accessory = 0;   // item ids
  int techsLearned = 0;
  uint8_t singleTechMask = 0;  // bit 7 = tech 1 .. bit 0 = tech 8
  // In battle only: 0..255 ATB fill (-1 unknown).
  int atb = -1;
};

struct Item { int id = 0; int count = 0; };

struct Enemy {
  int slot = 0;
  int hp = 0, maxHp = 0;
  std::string name;
};

enum class Scene { Boot, Title, Field, WorldMap, Battle, Menu, Other };

struct Snapshot {
  bool inGame = false;       // a save is loaded / new game started (party slot 1 set)
  bool fieldIdle = false;    // player can walk on field or overworld (not in battle/menu/title)
  Scene scene = Scene::Boot;
  int party[3] = {-1, -1, -1};
  int reserve[6] = {-1, -1, -1, -1, -1, -1};
  Member chars[7];
  uint8_t dualTechMasks[15] = {};
  uint8_t tripleTechMasks[15] = {};
  int gold = 0;
  int playSeconds = 0;
  int location = -1;
  std::string locationName;
  std::vector<Item> items;
  std::vector<Enemy> enemies;
  uint64_t frame = 0;
};

class Engine {
 public:
  Engine();
  ~Engine();
  Engine(const Engine&) = delete;
  Engine& operator=(const Engine&) = delete;

  // Accepts the unmodified Chrono Trigger (USA) ROM, with or without a 512-byte copier header.
  static RomCheck checkRom(const uint8_t* data, size_t size);
  // saveDir: where the battery save (chrono.srm), resume state and settings live.
  bool loadRom(const uint8_t* data, size_t size, const std::string& saveDir);
  bool loaded() const { return snes_ != nullptr; }

  void setButton(int button, bool pressed);
  void releaseAll();
  // Extra columns either side of the 256-pixel picture (0 = original 4:3).
  void setWidescreen(int extraColumns);
  int widescreen() const { return wideExtra_; }
  // Hide the redundant on-screen battle party/enemy status HUD (already on the companion),
  // while keeping Att./Tech/Item menus, Tech/Item lists, and bottom message banners visible.
  void setHideBattleHud(bool hide) { hideBattleHud_ = hide; }
  bool hideBattleHud() const { return hideBattleHud_; }
  // Optional location-keyed SNES-resolution (stripW x 224, 0x00RRGGBB) outpainted side strips
  // composited into clipped margins of narrow single-screen rooms with live SNES brightness/fades.
  void setLocationSideArt(int locationId, int stripW, const uint32_t* leftRgb, const uint32_t* rightRgb);
  void setOverclock(bool on);
  // Inverse APU clock scale (1.0 normally; 1.0 / framesPerTick during fast-forward)
  // so music plays at normal 1.0x pitch and tempo while the game fast-forwards.
  void setApuClockScale(double scale);

  void runFrame(bool shown = true);
  void audio(int16_t* interleavedStereo, int frames);   // samples for the frame just run

  const uint32_t* topPixels() const { return top_.data(); }   // 0x00RRGGBB
  int topW() const { return topW_; }
  int topH() const { return 224; }

  // Game state, refreshed after every runFrame.
  const Snapshot& snapshot() const { return snap_; }
  bool fieldIdleNow() const { return snap_.fieldIdle; }
  bool canAutoRunNow() const;
  void playerPos(int& worldX, int& worldY, int& screenX, int& screenY) const;
  std::string itemName(int id) const;
  std::string techName(int id) const;         // 1-based tech id 1..116
  std::string enemyName(int id) const;        // 0-based enemy species id 0..255
  int techIcon(int id) const;                 // 0x2F magic star if present, else 0
  int techMp(int id) const;                   // MP cost for single techs 1..56
  int itemIcon(int id) const;                 // the icon glyph code in front of the item's name (0 none)
  // The game's 8x8 menu font: 256 glyphs x 16 bytes (2bpp), indexed by text code.
  std::vector<uint8_t> menuFont() const;
  static const char* locationName(int id);

  // Fast-forward: the frontend runs extra frames per refresh while on.
  bool fastForward() const { return ffHold_ || ffToggle_; }
  bool fastForwardToggled() const { return ffToggle_; }
  void setFastForwardHold(bool on) { ffHold_ = on; }
  void setFastForwardToggle(bool on) { ffToggle_ = on; }
  bool toggleFastForward() { ffToggle_ = !ffToggle_; return ffToggle_; }
  int fastForwardSpeed() const { return ffSpeed_; }
  void setFastForwardSpeed(int s) { ffSpeed_ = s < 2 ? 2 : s > 8 ? 8 : s; }

  // Saves.
  void flush();                       // write the battery save if it changed
  void suspend();                     // flush + resume snapshot
  bool resumeAvailable() const;
  bool resume();                      // load the resume snapshot (deleted after use)
  bool saveState(int slot);
  bool loadState(int slot);
  bool hasState(int slot) const;
  // An .srm from a cartridge or emulator replaces ours (old one kept as .before-import).
  // 0 ok, 1 not a Chrono Trigger save, 2 write failed.
  int importSave(const uint8_t* data, size_t size);
  void reset();

  // Development access.
  Snes* snes() { return snes_; }
  const uint8_t* wram() const;
  uint8_t ram8(uint32_t adr) const;      // $7E0000-$7FFFFF or $0000-$1FFFF offset
  uint16_t ram16(uint32_t adr) const;

 private:
  struct WideLayer {
    enum Mode { Clip = 0, NativeWrap = 1, Overworld = 2, Interior = 3 };
    Mode mode = Clip;
    int worldX = 0, worldY = 0;      // world pixel coord of screen (0, 0) at frame start
    int latchedH = 0, latchedV = 0;  // PPU hScroll/vScroll at line 1
    int maskX = 0, maskY = 0;        // interior metatile bitmasks
    int rightEdgeMx = 0;             // rightmost non-empty metatile col for narrow rooms
  };
  struct SideArt {
    int stripW = 0;
    std::vector<uint32_t> left;      // stripW * 224 (0x00RRGGBB), col stripW-1 touches x=0
    std::vector<uint32_t> right;     // stripW * 224 (0x00RRGGBB), col 0 touches x=255
  };
  struct WideFrame {
    bool active = false;
    bool useCache = false;
    int prevLocation = -1;
    WideLayer layer[3];
  };
  struct FieldMapCache {
    int location = -1;
    int maskX[3] = {};
    int maskY[3] = {};
    int rightEdgeMx[3] = {};
    std::vector<uint8_t> map3000;    // 0x4000 bytes copied from WRAM $7E:3000..$6FFF
    std::vector<uint8_t> metaB000;   // 0x2000 bytes copied from WRAM $7E:B000..$CFFF
  };
  static void frameStartCallback(void* user);
  void onFrameStart();
  static int wideTileCallback(void* user, int layer, int screenX, int screenY);
  int wideTile(int layer, int screenX, int screenY) const;
  static bool battleBandCallback(void* user, int line, int* keepLeft, int* keepRight);
  bool battleBand(int line, int* keepLeft, int* keepRight) const;
  void readState();
  std::string decodeText(const uint8_t* p, int len) const;
  std::string statePath(int slot) const;

  Snes* snes_ = nullptr;
  std::vector<uint8_t> rom_;
  std::vector<uint32_t> top_;
  int wideExtra_ = 0;
  int topW_ = 256;
  bool hideBattleHud_ = true;
  WideFrame wideFrame_;
  FieldMapCache fieldCache_;
  std::unordered_map<int, SideArt> sideArt_;
  bool ffHold_ = false, ffToggle_ = false;
  int ffSpeed_ = 3;
  bool held_[kButtonCount] = {};
  Snapshot snap_;
  uint64_t frame_ = 0;
  std::string saveDir_, srmPath_;
  std::vector<uint8_t> lastSram_;
  int flushTimer_ = 0;
};

}  // namespace ctd
