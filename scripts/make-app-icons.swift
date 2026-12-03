#!/usr/bin/env swift
// Renders the app icons into the asset catalog: production and staging, each in the light, dark and tinted
// appearances iOS asks for, plus the logo the welcome screen shows.
//
// The mark is a T-shirt with a check cut through it: your clothes, and an outfit picked for you. Staging has a β
// in place of the check, on blue. It is drawn here as vector paths; nothing is imported, and no SF Symbol is used
// (Apple's license keeps those out of app icons).
//
// Usage: swift scripts/make-app-icons.swift
import AppKit

let side: CGFloat = 1024
let catalog = "FitMe/Resources/Assets.xcassets"
let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

// MARK: Colors

struct Stop {
    let hex: UInt32
    let location: CGFloat
}

func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: alpha
    )
}

/// One appearance of the icon: the field behind the mark, a soft light on the field, and the mark's own fill.
struct Look {
    let field: [Stop]
    let glow: (hex: UInt32, alpha: CGFloat, center: CGPoint)?
    let mark: [Stop]
}

let cream = [Stop(hex: 0xFFFEFA, location: 0), Stop(hex: 0xFFF1DF, location: 1)]
let upperLeft = CGPoint(x: 240, y: 160)
let lowerMiddle = CGPoint(x: 512, y: 900)

/// Tinted icons are grayscale: iOS reads the brightness and supplies the color.
let tinted = Look(
    field: [Stop(hex: 0x313131, location: 0), Stop(hex: 0x141414, location: 1)],
    glow: nil,
    mark: [Stop(hex: 0xFFFFFF, location: 0), Stop(hex: 0xD6D6D6, location: 1)]
)

/// Production: a warm orange field, the app's terracotta turned up.
let production = (
    light: Look(
        field: [
            Stop(hex: 0xFFA354, location: 0), Stop(hex: 0xF4613D, location: 0.55), Stop(hex: 0xCE4738, location: 1),
        ],
        glow: (0xFFD9A0, 0.42, upperLeft),
        mark: cream
    ),
    dark: Look(
        field: [Stop(hex: 0x2D221D, location: 0), Stop(hex: 0x181210, location: 1)],
        glow: (0xF4613D, 0.2, lowerMiddle),
        mark: [
            Stop(hex: 0xFFC27A, location: 0), Stop(hex: 0xFF8A4A, location: 0.45), Stop(hex: 0xEE553B, location: 1),
        ]
    )
)

/// Staging: blue, so a test build is never mistaken for the real app on a home screen.
let staging = (
    light: Look(
        field: [
            Stop(hex: 0x6C9BCB, location: 0), Stop(hex: 0x3F6A99, location: 0.55), Stop(hex: 0x29456A, location: 1),
        ],
        glow: (0xBFDCF7, 0.36, upperLeft),
        mark: cream
    ),
    dark: Look(
        field: [Stop(hex: 0x1E262F, location: 0), Stop(hex: 0x10151A, location: 1)],
        glow: (0x3F6A99, 0.24, lowerMiddle),
        mark: [
            Stop(hex: 0xB8D6F3, location: 0), Stop(hex: 0x79A6D4, location: 0.45), Stop(hex: 0x4C79A8, location: 1),
        ]
    )
)

// MARK: The mark

/// A closed outline through `corners`, each rounded by its own radius. Coordinates have their origin at the top left.
func outline(_ corners: [(x: CGFloat, y: CGFloat, radius: CGFloat)]) -> CGPath {
    let path = CGMutablePath()
    guard let first = corners.first, let last = corners.last else { return path }
    path.move(to: CGPoint(x: (first.x + last.x) / 2, y: (first.y + last.y) / 2))
    for (index, corner) in corners.enumerated() {
        let next = corners[(index + 1) % corners.count]
        path.addArc(
            tangent1End: CGPoint(x: corner.x, y: corner.y),
            tangent2End: CGPoint(x: next.x, y: next.y),
            radius: corner.radius
        )
    }
    path.closeSubpath()
    return path
}

/// What is cut through the tee: a check on the real app, a β on the test build. The two icons then differ in shape
/// and not only in color, which a tinted home screen takes away.
enum Cut {
    case check, beta

    /// Centered on the chest, around (512, 523).
    var path: CGPath {
        switch self {
        case .check:
            let stroke = CGMutablePath()
            stroke.move(to: CGPoint(x: 410, y: 517))
            stroke.addLine(to: CGPoint(x: 482, y: 589))
            stroke.addLine(to: CGPoint(x: 614, y: 457))
            return stroke.copy(strokingWithWidth: 54, lineCap: .round, lineJoin: .round, miterLimit: 10)
        case .beta:
            let font = NSFont.systemFont(ofSize: 330, weight: .heavy) as CTFont
            var characters = Array("β".utf16)
            var glyphs = [CGGlyph](repeating: 0, count: characters.count)
            CTFontGetGlyphsForCharacters(font, &characters, &glyphs, characters.count)
            guard let glyph = CTFontCreatePathForGlyph(font, glyphs[0], nil) else { return CGMutablePath() }
            let box = glyph.boundingBoxOfPath
            // Glyph outlines have y up; flip the letter and center it.
            var placed = CGAffineTransform(translationX: 512 - box.midX, y: 530 + box.midY).scaledBy(x: 1, y: -1)
            return glyph.copy(using: &placed) ?? glyph
        }
    }
}

/// The mark on the 1024 grid: a short-sleeved tee, 632 wide, with a crew neck and `cut` taken out of it.
/// It sits 8 above center, where a solid shape with a heavy lower half looks centered.
func tee(cut: Cut) -> CGPath {
    let tee = outline([
        (356, 266, 24), (668, 266, 24), // shoulders
        (828, 392, 24), (742, 524, 18), (690, 490, 16), // right sleeve and underarm
        (690, 742, 24), (334, 742, 24), // hem
        (334, 490, 16), (282, 524, 18), (196, 392, 24), // left underarm and sleeve
    ])
    let collar = CGPath(ellipseIn: CGRect(x: 512 - 88, y: 266 - 86, width: 176, height: 172), transform: nil)
    return tee.subtracting(collar).subtracting(cut.path)
}

// MARK: Drawing

func gradient(_ stops: [Stop]) -> CGGradient {
    CGGradient(colorsSpace: sRGB, colors: stops.map { color($0.hex) } as CFArray, locations: stops.map(\.location))!
}

/// The icon as a square image with no alpha channel (the App Store rejects icons that have one) and no rounded
/// corners (iOS masks the square).
func icon(_ look: Look, cut: Cut = .check) -> CGImage {
    let context = CGContext(
        data: nil,
        width: Int(side),
        height: Int(side),
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: sRGB,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    )!
    // Origin at the top left, y down, like the grid the mark is drawn on.
    context.translateBy(x: 0, y: side)
    context.scaleBy(x: 1, y: -1)

    let diagonal: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    context.drawLinearGradient(
        gradient(look.field),
        start: CGPoint(x: 120, y: 0),
        end: CGPoint(x: 904, y: side),
        options: diagonal
    )
    if let glow = look.glow {
        let light = CGGradient(
            colorsSpace: sRGB,
            colors: [color(glow.hex, alpha: glow.alpha), color(glow.hex, alpha: 0)] as CFArray,
            locations: [0, 1]
        )!
        context.drawRadialGradient(
            light, startCenter: glow.center, startRadius: 0, endCenter: glow.center, endRadius: 640, options: []
        )
    }

    // No drop shadow under the mark: it turns the hem fuzzy at home-screen size, and iOS adds its own depth.
    context.addPath(tee(cut: cut))
    context.clip()
    context.drawLinearGradient(
        gradient(look.mark),
        start: CGPoint(x: 300, y: 266),
        end: CGPoint(x: 724, y: 742),
        options: diagonal
    )
    return context.makeImage()!
}

func scaled(_ image: CGImage, to pixels: Int) -> CGImage {
    let context = CGContext(
        data: nil,
        width: pixels,
        height: pixels,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: sRGB,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    )!
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
    return context.makeImage()!
}

func write(_ image: CGImage, to path: String) throws {
    guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
        throw CocoaError(.fileWriteUnknown)
    }
    try png.write(to: URL(fileURLWithPath: path))
}

// MARK: Output

for (name, looks, cut) in [("AppIcon", production, Cut.check), ("AppIcon-Staging", staging, Cut.beta)] {
    let folder = "\(catalog)/\(name).appiconset"
    try write(icon(looks.light, cut: cut), to: "\(folder)/icon-1024.png")
    try write(icon(looks.dark, cut: cut), to: "\(folder)/icon-1024-dark.png")
    try write(icon(tinted, cut: cut), to: "\(folder)/icon-1024-tinted.png")
}

/// The logo inside the app is the production icon, at 72 points.
let logo = icon(production.light)
for scale in 1 ... 3 {
    try write(scaled(logo, to: 72 * scale), to: "\(catalog)/Logo.imageset/logo@\(scale)x.png")
}

print("Icons written to \(catalog)")
