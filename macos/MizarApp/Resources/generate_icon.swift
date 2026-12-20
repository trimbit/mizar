#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count == 2 else {
    fputs("Usage: generate_icon.swift <output-iconset-dir>\n", stderr)
    exit(1)
}

let iconsetURL = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

func drawFourPointStar(in ctx: CGContext, center: CGPoint, outerRadius: CGFloat, innerRadius: CGFloat) {
    let path = CGMutablePath()
    let points = 8
    for i in 0..<points {
        let angle = CGFloat(i) * (.pi / 4.0) - (.pi / 2.0)
        let r = (i % 2 == 0) ? outerRadius : innerRadius
        let pt = CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)
        if i == 0 {
            path.move(to: pt)
        } else {
            path.addLine(to: pt)
        }
    }
    path.closeSubpath()
    ctx.addPath(path)
    ctx.fillPath()
}

func renderIcon(pixelSize: Int) -> Data? {
    let size = CGFloat(pixelSize)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }

    NSGraphicsContext.saveGraphicsState()
    guard let gctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.current = gctx
    let ctx = gctx.cgContext

    // macOS app icon squircle margins
    let inset = size * 0.08
    let rect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let cornerRadius = rect.width * 0.225
    let rounded = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    ctx.saveGState()
    ctx.addPath(rounded)
    ctx.clip()

    // Deep celestial indigo-to-cyan gradient backdrop
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bgColors = [
        CGColor(red: 0.06, green: 0.09, blue: 0.22, alpha: 1.0),
        CGColor(red: 0.10, green: 0.21, blue: 0.44, alpha: 1.0),
        CGColor(red: 0.08, green: 0.36, blue: 0.56, alpha: 1.0)
    ] as CFArray
    if let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.55, 1.0]) {
        ctx.drawLinearGradient(
            bgGrad,
            start: CGPoint(x: rect.minX, y: rect.maxY),
            end: CGPoint(x: rect.maxX, y: rect.minY),
            options: []
        )
    }

    // Soft stellar nebula glow behind Mizar primary star
    let primaryCenter = CGPoint(x: size * 0.44, y: size * 0.52)
    let glowColors = [
        CGColor(red: 0.45, green: 0.85, blue: 1.0, alpha: 0.48),
        CGColor(red: 0.20, green: 0.55, blue: 0.95, alpha: 0.16),
        CGColor(red: 0.10, green: 0.20, blue: 0.45, alpha: 0.0)
    ] as CFArray
    if let glow = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 0.45, 1.0]) {
        ctx.drawRadialGradient(
            glow,
            startCenter: primaryCenter,
            startRadius: 0,
            endCenter: primaryCenter,
            endRadius: size * 0.38,
            options: []
        )
    }

    // Subtle orbital arc linking Mizar & companion Alcor
    ctx.setStrokeColor(CGColor(red: 0.72, green: 0.92, blue: 1.0, alpha: 0.35))
    ctx.setLineWidth(max(1.5, size * 0.012))
    ctx.addArc(
        center: CGPoint(x: size * 0.53, y: size * 0.46),
        radius: size * 0.23,
        startAngle: 0.15 * .pi,
        endAngle: 1.15 * .pi,
        clockwise: false
    )
    ctx.strokePath()

    // Primary star (Mizar)
    ctx.setFillColor(CGColor(red: 0.96, green: 0.99, blue: 1.0, alpha: 1.0))
    drawFourPointStar(in: ctx, center: primaryCenter, outerRadius: size * 0.24, innerRadius: size * 0.055)

    // Companion star (Alcor - binary star motif)
    let companionCenter = CGPoint(x: size * 0.69, y: size * 0.66)
    ctx.setFillColor(CGColor(red: 0.68, green: 0.94, blue: 1.0, alpha: 0.96))
    drawFourPointStar(in: ctx, center: companionCenter, outerRadius: size * 0.105, innerRadius: size * 0.026)

    // Subtle rim highlight
    ctx.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.16))
    ctx.setLineWidth(max(1.0, size * 0.012))
    ctx.addPath(rounded)
    ctx.strokePath()

    ctx.restoreGState()
    NSGraphicsContext.restoreGraphicsState()

    return rep.representation(using: .png, properties: [:])
}

let entries: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (filename, px) in entries {
    guard let png = renderIcon(pixelSize: px) else {
        fputs("Failed to render \(filename)\n", stderr)
        exit(1)
    }
    try png.write(to: iconsetURL.appendingPathComponent(filename))
}
