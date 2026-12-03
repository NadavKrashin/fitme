#!/usr/bin/env swift
// Renders the app icons into the asset catalog: production and staging, each in the light, dark and tinted
// appearances iOS asks for, plus the logo the welcome screen shows.
//
// The mark is a hanger whose hook closes into a ring, so it also reads as a head over shoulders: your clothes, and
// you. Staging's hanger is solid with a β cut through it, on blue. Everything is drawn here as vector paths;
// nothing is imported, and no SF Symbol is used (Apple's license keeps those out of app icons).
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

/// Which app the icon is for. The test build's hanger is solid with a β cut through it, so the two icons differ in
/// shape and not only in color, which a tinted home screen takes away.
enum Build {
    case production, staging
}

let lineWeight: CGFloat = 74

func stroked(_ line: CGPath) -> CGPath {
    line.copy(strokingWithWidth: lineWeight, lineCap: .round, lineJoin: .round, miterLimit: 10)
}

/// A bold β centered on `center`, `height` tall.
func beta(center: CGPoint, height: CGFloat) -> CGPath {
    let font = NSFont.systemFont(ofSize: 300, weight: .heavy) as CTFont
    var characters = Array("β".utf16)
    var glyphs = [CGGlyph](repeating: 0, count: characters.count)
    CTFontGetGlyphsForCharacters(font, &characters, &glyphs, characters.count)
    guard let glyph = CTFontCreatePathForGlyph(font, glyphs[0], nil) else { return CGMutablePath() }
    let box = glyph.boundingBoxOfPath
    let scale = height / box.height
    // Glyph outlines have y up; flip the letter, size it and center it.
    var placed = CGAffineTransform(translationX: center.x, y: center.y)
        .scaledBy(x: scale, y: -scale)
        .translatedBy(x: -box.midX, y: -box.midY)
    return glyph.copy(using: &placed) ?? glyph
}

/// The mark on the 1024 grid: a hanger whose hook closes into a ring, so it also reads as a head over shoulders.
/// Clothes, and you.
func hanger(for build: Build) -> CGPath {
    let apex = CGPoint(x: 512, y: 500)

    // The hook starts at the ring's lower left, goes over the top and comes down the neck to the shoulders. The gap
    // it leaves at the lower left is what keeps it a hook.
    let hook = CGMutablePath()
    let ring = CGPoint(x: apex.x, y: apex.y - 58 - 98)
    hook.addArc(center: ring, radius: 98, startAngle: 166 * .pi / 180, endAngle: 450 * .pi / 180, clockwise: false)
    hook.addLine(to: apex)

    // Shoulders and bar: a triangle with rounded ends.
    let body = outline([(apex.x, apex.y, 0), (116, 744, 46), (908, 744, 46)])

    switch build {
    case .production:
        return stroked(hook).union(stroked(body))
    case .staging:
        let letter = beta(center: CGPoint(x: apex.x, y: 668), height: 176)
        return stroked(hook).union(stroked(body)).union(body).subtracting(letter)
    }
}

// MARK: Drawing

func gradient(_ stops: [Stop]) -> CGGradient {
    CGGradient(colorsSpace: sRGB, colors: stops.map { color($0.hex) } as CFArray, locations: stops.map(\.location))!
}

/// The icon as a square image with no alpha channel (the App Store rejects icons that have one) and no rounded
/// corners (iOS masks the square).
func icon(_ look: Look, for build: Build = .production) -> CGImage {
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

    // No drop shadow under the mark: it turns edges fuzzy at home-screen size, and iOS adds its own depth.
    context.addPath(hanger(for: build))
    context.clip()
    context.drawLinearGradient(
        gradient(look.mark),
        start: CGPoint(x: 260, y: 200),
        end: CGPoint(x: 770, y: 780),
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

/// The share of pixels that differ between two icons.
func difference(_ first: CGImage, _ second: CGImage) -> Double {
    guard let one = first.dataProvider?.data as Data?, let other = second.dataProvider?.data as Data?,
          one.count == other.count
    else { return 1 }
    let pixels = stride(from: 0, to: one.count, by: 4)
    let changed = pixels.count { one[$0 ..< $0 + 3] != other[$0 ..< $0 + 3] }
    return Double(changed) / Double(pixels.underestimatedCount)
}

// MARK: Output

/// A tinted home screen takes the color away, so the two builds have to differ in shape. Staging's solid body covers
/// about 4% of the icon that production's open one leaves empty.
let apart = difference(icon(tinted, for: .production), icon(tinted, for: .staging))
guard apart > 0.02 else {
    FileHandle.standardError.write(Data("Staging and production look alike when tinted; nothing written.\n".utf8))
    exit(1)
}

for (name, looks, build) in [("AppIcon", production, Build.production), ("AppIcon-Staging", staging, Build.staging)] {
    let folder = "\(catalog)/\(name).appiconset"
    try write(icon(looks.light, for: build), to: "\(folder)/icon-1024.png")
    try write(icon(looks.dark, for: build), to: "\(folder)/icon-1024-dark.png")
    try write(icon(tinted, for: build), to: "\(folder)/icon-1024-tinted.png")
}

/// The logo inside the app is the production icon, at 72 points.
let logo = icon(production.light)
for scale in 1 ... 3 {
    try write(scaled(logo, to: 72 * scale), to: "\(catalog)/Logo.imageset/logo@\(scale)x.png")
}

print("Icons written to \(catalog)")
