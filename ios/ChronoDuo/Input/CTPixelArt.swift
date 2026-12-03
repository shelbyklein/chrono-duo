import CoreGraphics
import Foundation
import Observation
import SwiftUI
import UIKit

/// Chrono Duo palette, sampled from the game's grey menu windows.
enum CTTheme {
    static let hexBg: UInt32 = 0x182028
    static let hexBg2: UInt32 = 0x212929
    static let hexPanel: UInt32 = 0x5a636b
    static let hexPanelHi: UInt32 = 0x7b848c
    static let hexBorder: UInt32 = 0xadb5b5
    static let hexText: UInt32 = 0xf8f8f8
    static let hexDim: UInt32 = 0x889090
    static let hexAccent: UInt32 = 0xf8d860
    static let hexBright: UInt32 = 0xffffff
    static let hexBarBg: UInt32 = 0x081010

    static let bg = Color(red: 0x18 / 255.0, green: 0x20 / 255.0, blue: 0x28 / 255.0)
    static let bg2 = Color(red: 0x21 / 255.0, green: 0x29 / 255.0, blue: 0x29 / 255.0)
    static let panel = Color(red: 0x5a / 255.0, green: 0x63 / 255.0, blue: 0x6b / 255.0)
    static let panelHi = Color(red: 0x7b / 255.0, green: 0x84 / 255.0, blue: 0x8c / 255.0)
    static let border = Color(red: 0xad / 255.0, green: 0xb5 / 255.0, blue: 0xb5 / 255.0)
    static let text = Color(red: 0xf8 / 255.0, green: 0xf8 / 255.0, blue: 0xf8 / 255.0)
    static let dim = Color(red: 0x88 / 255.0, green: 0x90 / 255.0, blue: 0x90 / 255.0)
    static let accent = Color(red: 0xf8 / 255.0, green: 0xd8 / 255.0, blue: 0x60 / 255.0)
    static let bright = Color(red: 0xff / 255.0, green: 0xff / 255.0, blue: 0xff / 255.0)
    static let barBg = Color(red: 0x08 / 255.0, green: 0x10 / 255.0, blue: 0x10 / 255.0)

    // Menu window chrome (sampled from the game's default grey window style).
    static let frameDark: UInt32 = 0x4a4242
    static let frameMid: UInt32 = 0x8c8c94
    static let frameLight: UInt32 = 0xadb5b5
    static let frameHi: UInt32 = 0xe8eef0
    static let stoneLight: [UInt32] = [0x636b73, 0x6b737b, 0x737b84, 0x5a636b, 0x7b848c, 0x525a63]
    static let stoneDark: [UInt32] = [0x293131, 0x292931, 0x313139, 0x212929, 0x313939, 0x212129]
    static let stoneTan: [UInt32] = [0xbdb5a5, 0xa59c94, 0xbdb5a5, 0xcec6ad, 0x948c8c, 0xa59c94]
    // Text palettes (shadow, mid, body), from the game's BG3 palettes.
    static let textWhite: (UInt32, UInt32, UInt32) = (0x182028, 0x889090, 0xf8f8f8)
    static let textGrey: (UInt32, UInt32, UInt32) = (0x181818, 0x303030, 0xa8a8a8)
    static let textRed: (UInt32, UInt32, UInt32) = (0x380000, 0x902020, 0xf86060)
    static let textGold: (UInt32, UInt32, UInt32) = (0x302008, 0x907030, 0xf8d860)
}

/// The game's own 8x8 menu font, read from the ROM at runtime (falls back to a 5x7 face
/// until a ROM is running). Glyphs carry their own shading: 3 body, 2 mid, 1 shadow.
@Observable
final class CTPixelFont {
    static let shared = CTPixelFont()

    private(set) var revision: Int = 0
    private(set) var loaded: Bool = false
    private var glyphs = [UInt8](repeating: 0, count: 4096)

    private init() {}

    func load(from data: Data) {
        guard data.count >= 4096 else { return }
        glyphs = [UInt8](data.prefix(4096))
        loaded = true
        revision += 1
    }

    var lineHeight: Int { loaded ? 8 : 7 }

    /// Text code for a character (the game's encoding). Characters in U+E000...U+E0FF map
    /// straight to codes, for the item icons.
    static func code(for ch: Character) -> Int? {
        guard let u = ch.unicodeScalars.first?.value else { return nil }
        switch u {
        case 0xE000...0xE0FF: return Int(u - 0xE000)
        case 65...90: return 0xA0 + Int(u - 65)
        case 97...122: return 0xBA + Int(u - 97)
        case 48...57: return 0xD4 + Int(u - 48)
        default: break
        }
        switch ch {
        case "!": return 0xDE
        case "?": return 0xDF
        case "/": return 0xE0
        case "\"": return 0xE1
        case ":": return 0xE3
        case "&": return 0xE4
        case "(": return 0xE5
        case ")": return 0xE6
        case "'": return 0xE7
        case ".": return 0xE8
        case ",": return 0xE9
        case "=": return 0xEA
        case "-": return 0xEB
        case "+": return 0xEC
        case "%": return 0xED
        case "#": return 0xEE
        case " ": return 0xFF
        default: return nil
        }
    }

    static func icon(_ code: Int) -> String {
        code > 0 ? String(Character(UnicodeScalar(0xE000 + UInt32(code))!)) : ""
    }

    func measure(_ text: String, scale: Int = 1) -> Int {
        let s = max(1, scale)
        if loaded { return text.count * 8 * s }
        return max(0, (text.count * 6 - 1) * s)
    }

    /// Draws in the game's style: body color, a darker mid tone and a shadow.
    func drawGame(_ text: String, at x0: Int, y y0: Int,
                  palette: (UInt32, UInt32, UInt32) = CTTheme.textWhite,
                  scale: Int = 1, into canvas: inout CTPixelCanvas) {
        let s = max(1, scale)
        guard loaded else {
            drawFallback(text, at: x0, y: y0 + s, color: palette.0, scale: s, into: &canvas)
            drawFallback(text, at: x0, y: y0, color: palette.2, scale: s, into: &canvas)
            return
        }
        let colors = [0, CTPixelCanvas.pack(palette.0), CTPixelCanvas.pack(palette.1), CTPixelCanvas.pack(palette.2)]
        var x = x0
        for ch in text {
            if let c = Self.code(for: ch), c != 0xFF, c != 0xEF {
                let base = c * 16
                for gy in 0..<8 {
                    let lo = glyphs[base + gy * 2], hi = glyphs[base + gy * 2 + 1]
                    for gx in 0..<8 {
                        let bit = 7 - gx
                        let v = Int((lo >> bit) & 1) | (Int((hi >> bit) & 1) << 1)
                        if v == 0 { continue }
                        if s == 1 {
                            canvas.put(x + gx, y0 + gy, packed: colors[v])
                        } else {
                            for dy in 0..<s { for dx in 0..<s { canvas.put(x + gx * s + dx, y0 + gy * s + dy, packed: colors[v]) } }
                        }
                    }
                }
            }
            x += 8 * s
        }
    }

    /// Single-color drawing (used by the touch controls); the game font keeps its shading.
    func draw(
        _ text: String,
        at x0: Int,
        y y0: Int,
        color: UInt32,
        shadow: UInt32? = CTTheme.hexBarBg,
        scale: Int = 1,
        into canvas: inout CTPixelCanvas
    ) {
        let s = max(1, scale)
        if loaded {
            let mid = Self.blend(color, shadow ?? CTTheme.textWhite.0, 0.45)
            drawGame(text, at: x0, y: y0, palette: (shadow ?? CTTheme.textWhite.0, mid, color), scale: s, into: &canvas)
            return
        }
        if let sh = shadow {
            drawFallback(text, at: x0, y: y0 + s, color: sh, scale: s, into: &canvas)
            drawFallback(text, at: x0 + s, y: y0 + s, color: sh, scale: s, into: &canvas)
        }
        drawFallback(text, at: x0, y: y0, color: color, scale: s, into: &canvas)
    }

    static func blend(_ a: UInt32, _ b: UInt32, _ t: Double) -> UInt32 {
        func ch(_ v: UInt32, _ sh: UInt32) -> Double { Double((v >> sh) & 0xff) }
        func mix(_ sh: UInt32) -> UInt32 { UInt32(ch(a, sh) * (1 - t) + ch(b, sh) * t) << sh }
        return mix(16) | mix(8) | mix(0)
    }

    private func drawFallback(_ text: String, at x0: Int, y y0: Int, color: UInt32, scale s: Int, into canvas: inout CTPixelCanvas) {
        var x = x0
        for ch in text.uppercased() {
            if let rows = Self.fallback5x7[ch] {
                for (ry, bits) in rows.enumerated() {
                    for rx in 0..<5 where (bits & (1 << (4 - rx))) != 0 {
                        canvas.fill(x + rx * s, y0 + ry * s, s, s, color: color)
                    }
                }
            }
            x += 6 * s
        }
    }

    private static let fallback5x7: [Character: [UInt8]] = [
        "A": [0x0E,0x11,0x11,0x1F,0x11,0x11,0x11], "B": [0x1E,0x11,0x11,0x1E,0x11,0x11,0x1E], "C": [0x0E,0x11,0x10,0x10,0x10,0x11,0x0E],
        "D": [0x1C,0x12,0x11,0x11,0x11,0x12,0x1C], "E": [0x1F,0x10,0x10,0x1E,0x10,0x10,0x1F], "F": [0x1F,0x10,0x10,0x1E,0x10,0x10,0x10],
        "G": [0x0E,0x11,0x10,0x17,0x11,0x11,0x0F], "H": [0x11,0x11,0x11,0x1F,0x11,0x11,0x11], "I": [0x0E,0x04,0x04,0x04,0x04,0x04,0x0E],
        "J": [0x07,0x02,0x02,0x02,0x02,0x12,0x0C], "K": [0x11,0x12,0x14,0x18,0x14,0x12,0x11], "L": [0x10,0x10,0x10,0x10,0x10,0x10,0x1F],
        "M": [0x11,0x1B,0x15,0x15,0x11,0x11,0x11], "N": [0x11,0x11,0x19,0x15,0x13,0x11,0x11], "O": [0x0E,0x11,0x11,0x11,0x11,0x11,0x0E],
        "P": [0x1E,0x11,0x11,0x1E,0x10,0x10,0x10], "Q": [0x0E,0x11,0x11,0x11,0x15,0x12,0x0D], "R": [0x1E,0x11,0x11,0x1E,0x14,0x12,0x11],
        "S": [0x0F,0x10,0x10,0x0E,0x01,0x01,0x1E], "T": [0x1F,0x04,0x04,0x04,0x04,0x04,0x04], "U": [0x11,0x11,0x11,0x11,0x11,0x11,0x0E],
        "V": [0x11,0x11,0x11,0x11,0x11,0x0A,0x04], "W": [0x11,0x11,0x11,0x15,0x15,0x15,0x0A], "X": [0x11,0x11,0x0A,0x04,0x0A,0x11,0x11],
        "Y": [0x11,0x11,0x11,0x0A,0x04,0x04,0x04], "Z": [0x1F,0x01,0x02,0x04,0x08,0x10,0x1F], "0": [0x0E,0x11,0x13,0x15,0x19,0x11,0x0E],
        "1": [0x04,0x0C,0x04,0x04,0x04,0x04,0x0E], "2": [0x0E,0x11,0x01,0x02,0x04,0x08,0x1F], "3": [0x1F,0x02,0x04,0x02,0x01,0x11,0x0E],
        "4": [0x02,0x06,0x0A,0x12,0x1F,0x02,0x02], "5": [0x1F,0x10,0x1E,0x01,0x01,0x11,0x0E], "6": [0x06,0x08,0x10,0x1E,0x11,0x11,0x0E],
        "7": [0x1F,0x01,0x02,0x04,0x08,0x08,0x08], "8": [0x0E,0x11,0x11,0x0E,0x11,0x11,0x0E], "9": [0x0E,0x11,0x11,0x0F,0x01,0x02,0x0C],
        "/": [0x01,0x02,0x02,0x04,0x08,0x08,0x10], " ": [0x00,0x00,0x00,0x00,0x00,0x00,0x00], ".": [0x00,0x00,0x00,0x00,0x00,0x0C,0x0C],
        ",": [0x00,0x00,0x00,0x00,0x0C,0x04,0x08], "-": [0x00,0x00,0x00,0x1F,0x00,0x00,0x00], "+": [0x00,0x04,0x04,0x1F,0x04,0x04,0x00],
        "!": [0x04,0x04,0x04,0x04,0x04,0x00,0x04], "?": [0x0E,0x11,0x01,0x02,0x04,0x00,0x04], ":": [0x00,0x0C,0x0C,0x00,0x0C,0x0C,0x00],
        "×": [0x00,0x11,0x0A,0x04,0x0A,0x11,0x00], "'": [0x04,0x04,0x08,0x00,0x00,0x00,0x00], "&": [0x0C,0x12,0x14,0x08,0x15,0x12,0x0D],
        "%": [0x18,0x19,0x02,0x04,0x08,0x13,0x03], "(": [0x02,0x04,0x08,0x08,0x08,0x04,0x02], ")": [0x08,0x04,0x02,0x02,0x02,0x04,0x08],
    ]
}

/// Hand-crafted 1-bit pixel-art icons matching Chrono Duo's crisp pixel grid (zero smooth vectors).
enum CTPixelIcon {
    case menu
    case run
    case bike
    case ff
    case swap
    case companion
    case game
    case more
    case close

    var bitmap: [String] {
        switch self {
        case .menu:
            return [
                "#########",
                ".........",
                "#########",
                ".........",
                "#########",
                ".........",
                "#########",
            ]
        case .run:
            return [
                ".....##..",
                ".....##..",
                "...####..",
                "..#.##.#.",
                "....##...",
                "...####..",
                "..##..##.",
                ".##....#.",
                ".........",
            ]
        case .bike:
            return [
                "......##...",
                "..###..#...",
                "...#..###..",
                ".####.#..#.",
                "#...###..##",
                "#.#..#..#.#",
                ".###.....##",
            ]
        case .ff:
            return [
                "#....#...",
                "##...##..",
                "###..###.",
                "####.####",
                "###..###.",
                "##...##..",
                "#....#...",
            ]
        case .swap:
            return [
                "..#......",
                ".###.....",
                "#####..#.",
                "..#....#.",
                "..#....#.",
                "..#...###",
                ".....#####",
                "......###",
                ".......#.",
            ]
        case .companion:
            return [
                "####.####",
                "#..#.#..#",
                "#..#.#..#",
                "####.####",
                ".........",
                "####.####",
                "#..#.#..#",
                "#..#.#..#",
                "####.####",
            ]
        case .game:
            return [
                ".#########.",
                "###..#..###",
                "#.#.....#.#",
                "###.#.#.###",
                "###########",
                "##.......##",
                "#.........#",
            ]
        case .more:
            return [
                "##..##..##",
                "##..##..##",
            ]
        case .close:
            return [
                "#.....#",
                ".#...#.",
                "..#.#..",
                "...#...",
                "..#.#..",
                ".#...#.",
                "#.....#",
            ]
        }
    }

    var width: Int { bitmap.first?.count ?? 0 }
    var height: Int { bitmap.count }
}

/// Fast integer-grid RGBA pixel buffer for authentic un-antialiased Chrono Duo UI widgets.
struct CTPixelCanvas {
    let width: Int
    let height: Int
    var pixels: [UInt32]

    init(width: Int, height: Int, clearColor: UInt32? = nil, clearAlpha: UInt8 = 255) {
        let w = max(1, width)
        let h = max(1, height)
        self.width = w
        self.height = h
        if let c = clearColor {
            self.pixels = [UInt32](repeating: Self.pack(c, alpha: clearAlpha), count: w * h)
        } else {
            self.pixels = [UInt32](repeating: 0, count: w * h)
        }
    }

    @inline(__always)
    static func pack(_ rgb: UInt32, alpha: UInt8 = 255) -> UInt32 {
        let a = UInt32(alpha)
        let r = (((rgb >> 16) & 0xff) * a + 127) / 255
        let g = (((rgb >> 8) & 0xff) * a + 127) / 255
        let b = ((rgb & 0xff) * a + 127) / 255
        return r | (g << 8) | (b << 16) | (a << 24)
    }

    @inline(__always)
    mutating func put(_ x: Int, _ y: Int, packed: UInt32) {
        guard x >= 0, y >= 0, x < width, y < height else { return }
        pixels[y * width + x] = packed
    }

    @inline(__always)
    mutating func put(_ x: Int, _ y: Int, color: UInt32, alpha: UInt8 = 255) {
        put(x, y, packed: Self.pack(color, alpha: alpha))
    }

    mutating func fill(_ x: Int, _ y: Int, _ w: Int, _ h: Int, color: UInt32, alpha: UInt8 = 255) {
        let x0 = max(0, x)
        let y0 = max(0, y)
        let x1 = min(width, x + w)
        let y1 = min(height, y + h)
        guard x1 > x0, y1 > y0 else { return }
        let p = Self.pack(color, alpha: alpha)
        for yy in y0..<y1 {
            let row = yy * width
            for xx in x0..<x1 {
                pixels[row + xx] = p
            }
        }
    }

    mutating func checker(_ a: UInt32, _ b: UInt32, cell: Int) {
        let c = max(1, cell)
        let pa = Self.pack(a)
        let pb = Self.pack(b)
        for y in 0..<height {
            let row = y * width
            let ry = (y / c) & 1
            for x in 0..<width {
                let rx = (x / c) & 1
                pixels[row + x] = ((rx ^ ry) == 0) ? pa : pb
            }
        }
    }

    /// Exact port of `ebt::Canvas::roundFill` from `src/engine/canvas.cpp` — genuine stepped pixel corners.
    mutating func roundFill(_ x: Int, _ y: Int, _ w: Int, _ h: Int, r rawR: Int, color: UInt32, alpha: UInt8 = 255) {
        let r = min(rawR, min(w / 2, h / 2))
        if r <= 0 {
            fill(x, y, w, h, color: color, alpha: alpha)
            return
        }
        for i in 0..<r {
            let d = Double(r - i) - 0.5
            let inset = r - Int(Foundation.lround(sqrt(Double(r * r) - d * d)))
            fill(x + inset, y + i, w - 2 * inset, 1, color: color, alpha: alpha)
            fill(x + inset, y + h - 1 - i, w - 2 * inset, 1, color: color, alpha: alpha)
        }
        fill(x, y + r, w, h - 2 * r, color: color, alpha: alpha)
    }

    /// Authentic Chrono Duo stepped-pixel RPG window panel (dark outer rim + cream/gold pixel border + dark inner edge + purple fill).
    /// Touch-control panel drawn as one of the game's menu windows.
    mutating func panel(
        _ x: Int,
        _ y: Int,
        _ w: Int,
        _ h: Int,
        bg: UInt32,
        border: UInt32,
        outer: UInt32 = CTTheme.hexBarBg,
        doubleEdge: Bool = true
    ) {
        let lit = bg == CTTheme.hexPanelHi || bg == CTTheme.hexPanel
        gameWindow(x, y, w, h, lit: lit, pressed: bg == CTTheme.hexPanelHi, accent: border == CTTheme.hexAccent)
    }

    /// The game's grey menu window: silver bevel frame around a stone-textured fill.
    /// `lit` is the focused window (light stone); others are dark.
    mutating func gameWindow(_ x: Int, _ y: Int, _ w: Int, _ h: Int, lit: Bool, pressed: Bool = false, accent: Bool = false) {
        guard w > 6, h > 6 else { return }
        stone(x + 3, y + 3, w - 6, h - 6, palette: lit ? CTTheme.stoneLight : CTTheme.stoneDark, brighten: pressed)
        let hi = accent ? CTTheme.hexAccent : CTTheme.frameHi
        let light = accent ? CTTheme.hexAccent : CTTheme.frameLight
        // outer dark line
        fill(x, y, w, 1, color: CTTheme.frameDark); fill(x, y + h - 1, w, 1, color: CTTheme.frameDark)
        fill(x, y, 1, h, color: CTTheme.frameDark); fill(x + w - 1, y, 1, h, color: CTTheme.frameDark)
        // silver body (highlight on top/left, mid on bottom/right)
        fill(x + 1, y + 1, w - 2, 1, color: hi); fill(x + 1, y + 1, 1, h - 2, color: light)
        fill(x + 1, y + h - 2, w - 2, 1, color: CTTheme.frameMid); fill(x + w - 2, y + 1, 1, h - 2, color: CTTheme.frameMid)
        // inner dark line
        fill(x + 2, y + 2, w - 4, 1, color: CTTheme.frameDark); fill(x + 2, y + h - 3, w - 4, 1, color: CTTheme.frameDark)
        fill(x + 2, y + 2, 1, h - 4, color: CTTheme.frameDark); fill(x + w - 3, y + 2, 1, h - 4, color: CTTheme.frameDark)
    }

    /// Mottled stone texture like the game's window and menu backgrounds (deterministic per pixel).
    mutating func stone(_ x: Int, _ y: Int, _ w: Int, _ h: Int, palette: [UInt32], brighten: Bool = false) {
        let packed = palette.map { CTPixelCanvas.pack(brighten ? CTPixelFont.blend($0, 0xffffff, 0.18) : $0) }
        let x0 = max(0, x), y0 = max(0, y), x1 = min(width, x + w), y1 = min(height, y + h)
        guard x0 < x1, y0 < y1 else { return }
        for py in y0..<y1 {
            for px in x0..<x1 {
                // Diagonal streaks: hash cells skewed along x+y, mostly the first two tones.
                var hsh = UInt32(truncatingIfNeeded: ((px + py / 2) / 3) &* 73856093) ^ UInt32(truncatingIfNeeded: (py / 2) &* 19349663)
                hsh = (hsh ^ (hsh >> 13)) &* 0x5bd1e995
                hsh ^= hsh >> 15
                let r = Int(hsh % 100)
                let i = r < 34 ? 0 : r < 62 ? 1 : r < 80 ? 2 : r < 90 ? 3 : r < 96 ? 4 : 5
                pixels[py * width + px] = packed[min(i, packed.count - 1)]
            }
        }
    }

    /// Copies another canvas in at (dx, dy), clipped to the given rectangle of this canvas.
    mutating func blit(_ src: CTPixelCanvas, dx: Int, dy: Int, clip: (x: Int, y: Int, w: Int, h: Int)) {
        let cx0 = max(0, clip.x), cy0 = max(0, clip.y)
        let cx1 = min(width, clip.x + clip.w), cy1 = min(height, clip.y + clip.h)
        guard cx0 < cx1, cy0 < cy1 else { return }
        for y in cy0..<cy1 {
            let sy = y - dy
            guard sy >= 0, sy < src.height else { continue }
            for x in cx0..<cx1 {
                let sx = x - dx
                guard sx >= 0, sx < src.width else { continue }
                let v = src.pixels[sy * src.width + sx]
                if v >> 24 != 0 { pixels[y * width + x] = v }
            }
        }
    }

    mutating func fillCircle(cx: Int, cy: Int, r: Int, color: UInt32, alpha: UInt8 = 255) {
        guard r > 0 else { return }
        let r2 = r * r
        let p = Self.pack(color, alpha: alpha)
        for dy in -r...r {
            let yy = cy + dy
            if yy < 0 || yy >= height { continue }
            let row = yy * width
            for dx in -r...r {
                if dx * dx + dy * dy <= r2 {
                    let xx = cx + dx
                    if xx >= 0 && xx < width {
                        pixels[row + xx] = p
                    }
                }
            }
        }
    }

    mutating func strokeCircle(cx: Int, cy: Int, r: Int, thickness: Int = 1, color: UInt32, alpha: UInt8 = 255) {
        guard r > 0 else { return }
        let outer2 = r * r
        let innerR = max(0, r - max(1, thickness))
        let inner2 = innerR * innerR
        let p = Self.pack(color, alpha: alpha)
        for dy in -r...r {
            let yy = cy + dy
            if yy < 0 || yy >= height { continue }
            let row = yy * width
            for dx in -r...r {
                let d2 = dx * dx + dy * dy
                if d2 <= outer2 && d2 >= inner2 {
                    let xx = cx + dx
                    if xx >= 0 && xx < width {
                        pixels[row + xx] = p
                    }
                }
            }
        }
    }

    mutating func drawLine(x0: Int, y0: Int, x1: Int, y1: Int, thickness: Int = 1, color: UInt32, alpha: UInt8 = 255) {
        var x = x0
        var y = y0
        let dx = abs(x1 - x0)
        let dy = -abs(y1 - y0)
        let sx = x0 < x1 ? 1 : -1
        let sy = y0 < y1 ? 1 : -1
        var err = dx + dy
        let half = max(0, thickness / 2)
        while true {
            if thickness <= 1 {
                put(x, y, color: color, alpha: alpha)
            } else {
                fill(x - half, y - half, thickness, thickness, color: color, alpha: alpha)
            }
            if x == x1 && y == y1 { break }
            let e2 = 2 * err
            if e2 >= dy { err += dy; x += sx }
            if e2 <= dx { err += dx; y += sy }
        }
    }

    mutating func drawIcon(_ icon: CTPixelIcon, x: Int, y: Int, color: UInt32, shadow: UInt32? = CTTheme.hexBarBg, scale: Int = 1) {
        let s = max(1, scale)
        let rows = icon.bitmap
        if let sh = shadow {
            for (ry, line) in rows.enumerated() {
                for (rx, ch) in line.enumerated() where ch == "#" {
                    fill(x + rx * s, y + (ry + 1) * s, s, s, color: sh)
                    fill(x + (rx + 1) * s, y + (ry + 1) * s, s, s, color: sh)
                }
            }
        }
        for (ry, line) in rows.enumerated() {
            for (rx, ch) in line.enumerated() where ch == "#" {
                fill(x + rx * s, y + ry * s, s, s, color: color)
            }
        }
    }

    func makeCGImage() -> CGImage? {
        let data = pixels.withUnsafeBytes { Data($0) }
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }
}

/// SwiftUI view that renders a pixel-buffer `CGImage` strictly nearest-neighbor (zero blur).
struct CTPixelSurface: View {
    let pixelSize: CGFloat
    let fontRevision: Int
    let render: (inout CTPixelCanvas) -> Void

    var body: some View {
        let _ = fontRevision // subscribe to ROM font load
        GeometryReader { geo in
            let pw = max(4, Int((geo.size.width / max(1, pixelSize)).rounded()))
            let ph = max(4, Int((geo.size.height / max(1, pixelSize)).rounded()))
            if let cg = makeImage(w: pw, h: ph) {
                Image(decorative: cg, scale: 1.0, orientation: .up)
                    .interpolation(.none)
                    .antialiased(false)
                    .resizable()
                    .frame(width: geo.size.width, height: geo.size.height)
            }
        }
    }

    private func makeImage(w: Int, h: Int) -> CGImage? {
        var canvas = CTPixelCanvas(width: w, height: h)
        render(&canvas)
        return canvas.makeCGImage()
    }
}
