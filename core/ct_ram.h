// Chrono Trigger (USA) SNES memory map used by the companion screen.
// WRAM offsets are relative to $7E0000 (index into Snes::ram).
//
// "verified" = checked headlessly against the upstream SNES save fixtures
// (tools/headless). "infoscope" = taken from the Infoscope / HP & ATB Viewer
// speedrun Lua scripts (bs1.wikidot.com/lua); not yet checked in our runner.
#pragma once
#include <cstdint>

namespace ctd::ram {

constexpr uint32_t kItemIds = 0x2400;      // 256 item ids                      (verified)
constexpr uint32_t kItemCounts = 0x2500;   // 256 counts                        (verified)
constexpr uint32_t kChars = 0x2600;        // 7 x 0x50 character records        (verified)
constexpr uint32_t kCharStride = 0x50;
constexpr uint32_t kParty = 0x2980;        // 3 active members, >= 0x80 empty   (verified)
constexpr uint32_t kReserve = 0x2983;      // 6 reserve members                 (verified)
constexpr uint32_t kNames = 0x2C23;        // 8 x 6-byte names (+ Epoch)        (verified)
constexpr uint32_t kGold = 0x2C53;         // 24-bit                            (verified)
constexpr uint32_t kLocation = 0x0100;     // 16-bit location id                (verified)
constexpr uint32_t kGameMode = 0x0103;     // 0x03 field, 0x04 field menu, 0x2E world, 0x30 world menu (verified)
constexpr uint32_t kPlayTime = 0x0400;     // frames, sec, min1, min10, hr1, hr10 (verified)

constexpr uint32_t kTechCounts = 0x2830;     // 7 bytes: learned single-tech count per char (verified)
constexpr uint32_t kTechSingleMask = 0x2837; // 7 bytes: bit 7 = tech 1 .. bit 0 = tech 8   (verified)
constexpr uint32_t kTechDualMask = 0x283E;   // 15 bytes: 3 dual techs per char pair        (verified)
constexpr uint32_t kTechTripleMask = 0x284D; // 15 bytes: bit 7 set if triple tech learned  (verified)

constexpr uint32_t kFieldLeadX = 0x0A02;   // 16-bit lead char world X on interior maps   (verified)
constexpr uint32_t kFieldLeadY = 0x0A82;   // 16-bit lead char world Y on interior maps   (verified)
constexpr uint32_t kWorldLeadX = 0x0E04;   // 16-bit lead char world X on overworld maps  (verified)
constexpr uint32_t kWorldLeadY = 0x0E08;   // 16-bit lead char world Y on overworld maps  (verified)
constexpr uint32_t kWorldCamX = 0x0020;    // 16-bit camera X on overworld maps           (verified)
constexpr uint32_t kWorldCamY = 0x0026;    // 16-bit camera Y on overworld maps           (verified)

constexpr uint32_t kBattleFlag = 0x0117;   // bit 0 set in battle               (verified)
constexpr uint32_t kBattleStats = 0x5E30;  // 11 x 0x80: 0-2 party, 3-10 enemies; +0 HP, +2 max HP (verified)
constexpr uint32_t kBattleStride = 0x80;
constexpr uint32_t kBattleEnemyIds = 0xAF02; // 8 bytes: enemy species id for slots 3..10, 0xFF empty (verified)
constexpr uint32_t kAtb = 0xAFAB;          // 11 bytes, counts down to 0 (ready); < 100 while active (verified)

// ROM (headerless file offsets).
constexpr uint32_t kRomItemNames = 0x0C0B5E;   // 11 bytes each: icon + 10 chars (verified)
constexpr uint32_t kRomTechNames = 0x0C15CF;   // 116 x 11 bytes, 1-based tech ids 1..116 (verified)
constexpr uint32_t kRomTechMp = 0x0C253C;      // 56 single-tech MP costs (verified)
constexpr uint32_t kRomEnemyNames = 0x0C6500;  // 256 x 11 bytes, 0-based enemy ids (verified)
constexpr uint32_t kRomFont8 = 0x3F8C60;       // 8x8 2bpp menu font, 256 glyphs indexed by text code (verified)

}  // namespace ctd::ram
