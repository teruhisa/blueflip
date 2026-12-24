#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// Generates Resources/AppIcon.icns using the 01B-1 "Joined Heavy Chevron" Split-Kerf Rune design
// following macOS app icon grid proportions (824x824 squircle on a 1024x1024 canvas).

func drawIcon(size px: Int) -> CGImage {
    let width = px
    let height = px
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
    guard let ctx = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: bitmapInfo.rawValue
    ) else {
        fatalError("Failed to create CGContext")
    }

    let s = CGFloat(px)
    // Flip to top-left origin so SVG coordinates map 1:1.
    ctx.translateBy(x: 0, y: s)
    ctx.scaleBy(x: 1, y: -1)

    // macOS HIG icon inset (~9.8% margin, 824px squircle on 1024px canvas)
    let inset = s * 0.09765625
    let box = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = box.width * 0.225
    let squirclePath = CGPath(
        roundedRect: box,
        cornerWidth: cornerRadius,
        cornerHeight: cornerRadius,
        transform: nil
    )

    // Subtle macOS icon drop shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.018),
        blur: s * 0.032,
        color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.42)
    )
    ctx.addPath(squirclePath)
    ctx.setFillColor(CGColor(red: 0.043, green: 0.071, blue: 0.125, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle for all interior layers
    ctx.saveGState()
    ctx.addPath(squirclePath)
    ctx.clip()

    // 1. Obsidian-navy diagonal background gradient (#111A2E -> #070B14)
    let bgColors = [
        CGColor(red: 0.067, green: 0.102, blue: 0.180, alpha: 1),
        CGColor(red: 0.027, green: 0.043, blue: 0.078, alpha: 1),
    ] as CFArray
    if let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0, 1]) {
        ctx.drawLinearGradient(
            bgGrad,
            start: CGPoint(x: box.minX, y: box.minY),
            end: CGPoint(x: box.maxX, y: box.maxY),
            options: []
        )
    }

    // 2. Ambient radial cyan glow behind the left chevron
    let glowColors = [
        CGColor(red: 0.220, green: 0.741, blue: 0.973, alpha: 0.30),
        CGColor(red: 0.145, green: 0.388, blue: 0.922, alpha: 0.0),
    ] as CFArray
    if let glowGrad = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0, 1]) {
        let glowCenter = CGPoint(x: box.minX + box.width * 0.35, y: box.minY + box.height * 0.50)
        ctx.drawRadialGradient(
            glowGrad,
            startCenter: glowCenter,
            startRadius: 0,
            endCenter: glowCenter,
            endRadius: box.width * 0.58,
            options: []
        )
    }

    // Helper to map 128x128 design coordinates into the squircle box
    let u = box.width / 128.0
    func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: box.minX + x * u, y: box.minY + y * u)
    }

    // 3. Heavy left chevron (>) with cyan-to-cobalt gradient (#67E8F9 -> #3B82F6)
    let chevronPath = CGMutablePath()
    chevronPath.move(to: pt(22, 35))
    chevronPath.addLine(to: pt(51, 64))
    chevronPath.addLine(to: pt(22, 93))

    // Soft cyan glow under chevron
    ctx.saveGState()
    ctx.addPath(chevronPath)
    ctx.setLineWidth(15 * u)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.setShadow(
        offset: .zero,
        blur: 10 * u,
        color: CGColor(red: 0.220, green: 0.741, blue: 0.973, alpha: 0.38)
    )
    ctx.setStrokeColor(CGColor(red: 0.220, green: 0.741, blue: 0.973, alpha: 0.5))
    ctx.strokePath()
    ctx.restoreGState()

    // Gradient-filled chevron stroke
    ctx.saveGState()
    ctx.addPath(chevronPath)
    ctx.setLineWidth(15 * u)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    let chevColors = [
        CGColor(red: 0.404, green: 0.910, blue: 0.976, alpha: 1),
        CGColor(red: 0.231, green: 0.510, blue: 0.965, alpha: 1),
    ] as CFArray
    if let chevGrad = CGGradient(colorsSpace: colorSpace, colors: chevColors, locations: [0, 1]) {
        ctx.drawLinearGradient(
            chevGrad,
            start: pt(20, 30),
            end: pt(54, 96),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
    }
    ctx.restoreGState()

    // 4. Precision right bindrune separated by vertical kerf (#F1F5F9 -> #CBD5E1)
    let runePath = CGMutablePath()
    runePath.move(to: pt(73, 22))
    runePath.addLine(to: pt(73, 106))
    runePath.addLine(to: pt(102, 82))
    runePath.addLine(to: pt(73, 64))
    runePath.addLine(to: pt(102, 46))
    runePath.closeSubpath()

    ctx.saveGState()
    ctx.addPath(runePath)
    ctx.setLineWidth(7.5 * u)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    let runeColors = [
        CGColor(red: 0.969, green: 0.980, blue: 0.996, alpha: 1),
        CGColor(red: 0.820, green: 0.867, blue: 0.922, alpha: 1),
    ] as CFArray
    if let runeGrad = CGGradient(colorsSpace: colorSpace, colors: runeColors, locations: [0, 1]) {
        ctx.drawLinearGradient(
            runeGrad,
            start: pt(70, 20),
            end: pt(104, 108),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
    }
    ctx.restoreGState()

    // 5. Crisp machined inner rim highlight
    let rimInset = max(1, s * 0.002)
    let rimBox = box.insetBy(dx: rimInset, dy: rimInset)
    let rimPath = CGPath(
        roundedRect: rimBox,
        cornerWidth: max(0, cornerRadius - rimInset),
        cornerHeight: max(0, cornerRadius - rimInset),
        transform: nil
    )
    ctx.addPath(rimPath)
    ctx.setLineWidth(max(1, s * 0.003))
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.14))
    ctx.strokePath()

    ctx.restoreGState()

    return ctx.makeImage()!
}

func savePNG(_ image: CGImage, to url: URL) throws {
    let rep = NSBitmapImageRep(cgImage: image)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "GenerateIcon", code: 1)
    }
    try data.write(to: url)
}

let fm = FileManager.default
let root = URL(fileURLWithPath: CommandLine.arguments[0])
    .deletingLastPathComponent()
    .deletingLastPathComponent()
let resourcesDir = root.appendingPathComponent("Resources")
let iconsetDir = resourcesDir.appendingPathComponent("AppIcon.iconset")
let icnsPath = resourcesDir.appendingPathComponent("AppIcon.icns")

try? fm.removeItem(at: iconsetDir)
try fm.createDirectory(at: iconsetDir, withIntermediateDirectories: true)

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

for (filename, size) in specs {
    let img = drawIcon(size: size)
    try savePNG(img, to: iconsetDir.appendingPathComponent(filename))
}

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", iconsetDir.path, "-o", icnsPath.path]
try proc.run()
proc.waitUntilExit()
guard proc.terminationStatus == 0 else {
    fputs("iconutil failed with status \(proc.terminationStatus)\n", stderr)
    exit(proc.terminationStatus)
}

try? fm.removeItem(at: iconsetDir)
print("Generated \(icnsPath.path)")
