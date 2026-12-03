import CoreGraphics
import Foundation
import Observation
import SwiftUI
import UIKit

/// Chrono Duo palette: the blue gradient menu windows with silver frames, gold highlights.
enum CTTheme {
    static let hexBg: UInt32 = 0x0a1236
    static let hexBg2: UInt32 = 0x0f1a48
    static let hexPanel: UInt32 = 0x1c3590
    static let hexPanelHi: UInt32 = 0x2a4cb8
    static let hexBorder: UInt32 = 0xe4e8f4
    static let hexText: UInt32 = 0xf6f7fb
    static let hexDim: UInt32 = 0x8492c4
    static let hexAccent: UInt32 = 0xf6cf5a
    static let hexBright: UInt32 = 0xfffbe6
    static let hexBarBg: UInt32 = 0x050a22

    static let bg = Color(red: 0x0a / 255.0, green: 0x12 / 255.0, blue: 0x36 / 255.0)
    static let bg2 = Color(red: 0x0f / 255.0, green: 0x1a / 255.0, blue: 0x48 / 255.0)
    static let panel = Color(red: 0x1c / 255.0, green: 0x35 / 255.0, blue: 0x90 / 255.0)
    static let panelHi = Color(red: 0x2a / 255.0, green: 0x4c / 255.0, blue: 0xb8 / 255.0)
    static let border = Color(red: 0xe4 / 255.0, green: 0xe8 / 255.0, blue: 0xf4 / 255.0)
    static let text = Color(red: 0xf6 / 255.0, green: 0xf7 / 255.0, blue: 0xfb / 255.0)
    static let dim = Color(red: 0x84 / 255.0, green: 0x92 / 255.0, blue: 0xc4 / 255.0)
    static let accent = Color(red: 0xf6 / 255.0, green: 0xcf / 255.0, blue: 0x5a / 255.0)
    static let bright = Color(red: 0xff / 255.0, green: 0xfb / 255.0, blue: 0xe6 / 255.0)
    static let barBg = Color(red: 0x05 / 255.0, green: 0x0a / 255.0, blue: 0x22 / 255.0)
}

/// Pixel font for the touch controls: a complete 5x7 face (a 16x16 1bpp font can be loaded instead).
@Observable
final class CTPixelFont {
    static let shared = CTPixelFont()

    private(set) var revision: Int = 0
    private(set) var loaded: Bool = false
    private var widths = [UInt8](repeating: 6, count: 96)
    private var glyphs = [UInt8](repeating: 0xFF, count: 96 * 32)

    private init() {}

    func load(from data: Data) {
        guard data.count >= 96 + 96 * 32 else { return }
        data.withUnsafeBytes { raw in
            guard let ptr = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            widths = Array(UnsafeBufferPointer(start: ptr, count: 96))
            glyphs = Array(UnsafeBufferPointer(start: ptr + 96, count: 96 * 32))
        }
        loaded = true
        revision += 1
    }

    /// Visual glyph height in pixels .
    var lineHeight: Int { loaded ? 14 : 7 }

    func measure(_ text: String, scale: Int = 1) -> Int {
        guard !text.isEmpty else { return 0 }
        let s = max(1, scale)
        if !loaded {
            return (text.count * 6 - 1) * s
        }
        var total = 0
        for byte in text.utf8 {
            let gi = (byte >= 0x20 && byte < 0x80) ? Int(byte - 0x20) : Int(UInt8(ascii: "?") - 0x20)
            total += (Int(widths[gi]) + 1) * s
        }
        return max(0, total - s)
    }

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
        if let sh = shadow {
            drawRaw(text, at: x0, y: y0 + s, color: sh, scale: s, into: &canvas)
            drawRaw(text, at: x0 + s, y: y0 + s, color: sh, scale: s, into: &canvas)
        }
        drawRaw(text, at: x0, y: y0, color: color, scale: s, into: &canvas)
    }

    private func drawRaw(_ text: String, at x0: Int, y y0: Int, color: UInt32, scale s: Int, into canvas: inout CTPixelCanvas) {
        if !loaded {
            drawFallback(text, at: x0, y: y0, color: color, scale: s, into: &canvas)
            return
        }
        var x = x0
        for byte in text.utf8 {
            let gi = (byte >= 0x20 && byte < 0x80) ? Int(byte - 0x20) : Int(UInt8(ascii: "?") - 0x20)
            let gw = Int(widths[gi])
            let base = gi * 32
            for gy in 0..<16 {
                let row = (UInt16(glyphs[base + gy]) << 8) | UInt16(glyphs[base + gy + 16])
                for gx in 0..<min(gw, 16) {
                    if (row & (0x8000 >> gx)) != 0 { continue } // ROM font bits are inverted
                    canvas.fill(x + gx * s, y0 + gy * s, s, s, color: color)
                }
            }
            x += (gw + 1) * s
        }
    }

    /// Minimal 5x7 pixel font fallback (only used if a view draws before a ROM loads).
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
        let r = min(5, min(w, h) / 3)
        roundFill(x, y, w, h, r: r, color: outer)
        if w > 2, h > 2 {
            roundFill(x + 1, y + 1, w - 2, h - 2, r: max(1, r - 1), color: border)
        }
        if doubleEdge, w > 6, h > 6 {
            roundFill(x + 2, y + 2, w - 4, h - 4, r: max(1, r - 2), color: outer)
            roundFill(x + 3, y + 3, w - 6, h - 6, r: max(1, r - 3), color: bg)
        } else if w > 4, h > 4 {
            roundFill(x + 2, y + 2, w - 4, h - 4, r: max(1, r - 2), color: bg)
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
