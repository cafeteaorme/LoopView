#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// High-craft native macOS studio app icon generator for LooooooPictures.
// Renders a dark obsidian/indigo squircle with overlapping aperture/photo frames
// in luminous cyan and violet (zero text, zero emoji).

let fileManager = FileManager.default
let scriptURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
let repoRoot = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let distDir = repoRoot.appendingPathComponent("dist", isDirectory: true)
let iconsetDir = distDir.appendingPathComponent("AppIcon.iconset", isDirectory: true)
let icnsURL = distDir.appendingPathComponent("AppIcon.icns")
let previewURL = distDir.appendingPathComponent("AppIcon-preview.png")

try fileManager.createDirectory(at: distDir, withIntermediateDirectories: true)
if fileManager.fileExists(atPath: iconsetDir.path) {
    try fileManager.removeItem(at: iconsetDir)
}
try fileManager.createDirectory(at: iconsetDir, withIntermediateDirectories: true)

func makeContinuousRoundedRectPath(in rect: CGRect, cornerRadius r: CGFloat) -> CGPath {
    // Smooth superellipse-inspired macOS squircle approximation using cubic Beziers.
    let path = CGMutablePath()
    let minX = rect.minX
    let maxX = rect.maxX
    let minY = rect.minY
    let maxY = rect.maxY
    let c = min(r, min(rect.width, rect.height) * 0.45)
    let k: CGFloat = 0.24 // tighter continuous curve handle

    path.move(to: CGPoint(x: minX + c, y: maxY))
    path.addLine(to: CGPoint(x: maxX - c, y: maxY))
    path.addCurve(
        to: CGPoint(x: maxX, y: maxY - c),
        control1: CGPoint(x: maxX - c * k, y: maxY),
        control2: CGPoint(x: maxX, y: maxY - c * k)
    )
    path.addLine(to: CGPoint(x: maxX, y: minY + c))
    path.addCurve(
        to: CGPoint(x: maxX - c, y: minY),
        control1: CGPoint(x: maxX, y: minY + c * k),
        control2: CGPoint(x: maxX - c * k, y: minY)
    )
    path.addLine(to: CGPoint(x: minX + c, y: minY))
    path.addCurve(
        to: CGPoint(x: minX, y: minY + c),
        control1: CGPoint(x: minX + c * k, y: minY),
        control2: CGPoint(x: minX, y: minY + c * k)
    )
    path.addLine(to: CGPoint(x: minX, y: maxY - c))
    path.addCurve(
        to: CGPoint(x: minX + c, y: maxY),
        control1: CGPoint(x: minX, y: maxY - c * k),
        control2: CGPoint(x: minX + c * k, y: maxY)
    )
    path.closeSubpath()
    return path
}

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
    CGColor(colorSpace: CGColorSpaceCreateDeviceRGB(), components: [r, g, b, a])!
}

func drawIcon(pixelSize: Int) -> CGImage {
    let s = CGFloat(pixelSize)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
    guard let ctx = CGContext(
        data: nil,
        width: pixelSize,
        height: pixelSize,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: bitmapInfo
    ) else {
        fatalError("Failed to create CGContext for size \(pixelSize)")
    }

    ctx.interpolationQuality = .high
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.clear(CGRect(x: 0, y: 0, width: s, height: s))

    // macOS standard icon inset (approx 9.5% margin for optical grid & drop shadow)
    let inset = s * 0.095
    let cardRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = cardRect.width * 0.225
    let squircle = makeContinuousRoundedRectPath(in: cardRect, cornerRadius: cornerRadius)

    // 1. Ambient outer shadow beneath squircle
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.022),
        blur: s * 0.042,
        color: color(0.01, 0.01, 0.04, 0.58)
    )
    ctx.addPath(squircle)
    ctx.setFillColor(color(0.05, 0.06, 0.11, 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // 2. Clip to squircle & paint obsidian/indigo base gradient
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()

    let bgColors = [
        color(0.055, 0.067, 0.125, 1.0), // deep obsidian navy top-left
        color(0.086, 0.094, 0.188, 1.0), // studio midnight indigo center
        color(0.122, 0.082, 0.235, 1.0)  // rich dark violet bottom-right
    ] as CFArray
    if let bgGradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.55, 1.0]) {
        ctx.drawLinearGradient(
            bgGradient,
            start: CGPoint(x: cardRect.minX, y: cardRect.maxY),
            end: CGPoint(x: cardRect.maxX, y: cardRect.minY),
            options: []
        )
    }

    // Luminous radial glow accents (cyan upper-left, violet lower-right)
    let cyanGlowColors = [
        color(0.14, 0.82, 0.96, 0.26),
        color(0.14, 0.82, 0.96, 0.0)
    ] as CFArray
    if let cyanGlow = CGGradient(colorsSpace: colorSpace, colors: cyanGlowColors, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(
            cyanGlow,
            startCenter: CGPoint(x: cardRect.minX + cardRect.width * 0.26, y: cardRect.maxY - cardRect.height * 0.22),
            startRadius: 0,
            endCenter: CGPoint(x: cardRect.minX + cardRect.width * 0.26, y: cardRect.maxY - cardRect.height * 0.22),
            endRadius: cardRect.width * 0.62,
            options: []
        )
    }

    let violetGlowColors = [
        color(0.62, 0.34, 0.98, 0.30),
        color(0.62, 0.34, 0.98, 0.0)
    ] as CFArray
    if let violetGlow = CGGradient(colorsSpace: colorSpace, colors: violetGlowColors, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(
            violetGlow,
            startCenter: CGPoint(x: cardRect.maxX - cardRect.width * 0.22, y: cardRect.minY + cardRect.height * 0.22),
            startRadius: 0,
            endCenter: CGPoint(x: cardRect.maxX - cardRect.width * 0.22, y: cardRect.minY + cardRect.height * 0.22),
            endRadius: cardRect.width * 0.64,
            options: []
        )
    }

    // Subtle studio dot-grid texture inside canvas (only crisp at >= 64px)
    if pixelSize >= 64 {
        let gridSpacing = cardRect.width / 10.0
        let dotRadius = max(0.6, s * 0.0028)
        ctx.setFillColor(color(0.75, 0.86, 1.0, 0.09))
        var gx = cardRect.minX + gridSpacing
        while gx < cardRect.maxX - gridSpacing * 0.4 {
            var gy = cardRect.minY + gridSpacing
            while gy < cardRect.maxY - gridSpacing * 0.4 {
                ctx.fillEllipse(in: CGRect(x: gx - dotRadius, y: gy - dotRadius, width: dotRadius * 2, height: dotRadius * 2))
                gy += gridSpacing
            }
            gx += gridSpacing
        }
    }

    // 3. Back overlapping studio photo frame (tilted -10 deg, violet edge)
    let center = CGPoint(x: cardRect.midX, y: cardRect.midY)
    func drawPhotoFrame(
        offset: CGPoint,
        size: CGSize,
        angleDeg: CGFloat,
        fillTop: CGColor,
        fillBottom: CGColor,
        strokeStart: CGColor,
        strokeEnd: CGColor,
        strokeWidth: CGFloat,
        accentCircle: Bool
    ) {
        ctx.saveGState()
        ctx.translateBy(x: center.x + offset.x, y: center.y + offset.y)
        ctx.rotate(by: angleDeg * .pi / 180.0)

        let frameRect = CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
        let framePath = CGPath(roundedRect: frameRect, cornerWidth: size.width * 0.14, cornerHeight: size.width * 0.14, transform: nil)

        // Drop shadow
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -s * 0.018),
            blur: s * 0.036,
            color: color(0.01, 0.01, 0.05, 0.55)
        )
        ctx.addPath(framePath)
        ctx.setFillColor(fillBottom)
        ctx.fillPath()
        ctx.restoreGState()

        // Fill body
        ctx.saveGState()
        ctx.addPath(framePath)
        ctx.clip()
        if let g = CGGradient(colorsSpace: colorSpace, colors: [fillTop, fillBottom] as CFArray, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(
                g,
                start: CGPoint(x: frameRect.minX, y: frameRect.maxY),
                end: CGPoint(x: frameRect.maxX, y: frameRect.minY),
                options: []
            )
        }

        // Inner glossy top highlight band
        let sheenRect = CGRect(x: frameRect.minX, y: frameRect.midY, width: frameRect.width, height: frameRect.height * 0.5)
        if let sheen = CGGradient(
            colorsSpace: colorSpace,
            colors: [color(1, 1, 1, 0.12), color(1, 1, 1, 0.0)] as CFArray,
            locations: [0.0, 1.0]
        ) {
            ctx.drawLinearGradient(
                sheen,
                start: CGPoint(x: sheenRect.midX, y: sheenRect.maxY),
                end: CGPoint(x: sheenRect.midX, y: sheenRect.minY),
                options: []
            )
        }

        if accentCircle {
            // Subtle stylized horizon wave inside front frame
            let wavePath = CGMutablePath()
            wavePath.move(to: CGPoint(x: frameRect.minX, y: frameRect.minY))
            wavePath.addLine(to: CGPoint(x: frameRect.minX, y: frameRect.minY + frameRect.height * 0.34))
            wavePath.addCurve(
                to: CGPoint(x: frameRect.maxX, y: frameRect.minY + frameRect.height * 0.44),
                control1: CGPoint(x: frameRect.minX + frameRect.width * 0.32, y: frameRect.minY + frameRect.height * 0.58),
                control2: CGPoint(x: frameRect.minX + frameRect.width * 0.65, y: frameRect.minY + frameRect.height * 0.18)
            )
            wavePath.addLine(to: CGPoint(x: frameRect.maxX, y: frameRect.minY))
            wavePath.closeSubpath()

            ctx.saveGState()
            ctx.addPath(wavePath)
            ctx.clip()
            if let wg = CGGradient(
                colorsSpace: colorSpace,
                colors: [color(0.18, 0.84, 0.98, 0.32), color(0.55, 0.36, 0.98, 0.44)] as CFArray,
                locations: [0.0, 1.0]
            ) {
                ctx.drawLinearGradient(
                    wg,
                    start: CGPoint(x: frameRect.minX, y: frameRect.maxY),
                    end: CGPoint(x: frameRect.maxX, y: frameRect.minY),
                    options: []
                )
            }
            ctx.restoreGState()
        }
        ctx.restoreGState()

        // Luminous gradient border stroke
        ctx.saveGState()
        ctx.addPath(framePath)
        ctx.setLineWidth(strokeWidth)
        ctx.replacePathWithStrokedPath()
        ctx.clip()
        if let sg = CGGradient(colorsSpace: colorSpace, colors: [strokeStart, strokeEnd] as CFArray, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(
                sg,
                start: CGPoint(x: frameRect.minX, y: frameRect.maxY),
                end: CGPoint(x: frameRect.maxX, y: frameRect.minY),
                options: []
            )
        }
        ctx.restoreGState()

        ctx.restoreGState()
    }

    // Back-left violet frame (tilted +9 deg)
    drawPhotoFrame(
        offset: CGPoint(x: -cardRect.width * 0.085, y: cardRect.height * 0.055),
        size: CGSize(width: cardRect.width * 0.50, height: cardRect.height * 0.42),
        angleDeg: 11.0,
        fillTop: color(0.20, 0.15, 0.36, 0.92),
        fillBottom: color(0.11, 0.09, 0.22, 0.95),
        strokeStart: color(0.75, 0.52, 1.0, 0.95),
        strokeEnd: color(0.45, 0.30, 0.95, 0.55),
        strokeWidth: max(1.2, s * 0.012),
        accentCircle: false
    )

    // Mid-right cyan-indigo frame (tilted -8 deg)
    drawPhotoFrame(
        offset: CGPoint(x: cardRect.width * 0.095, y: -cardRect.height * 0.055),
        size: CGSize(width: cardRect.width * 0.52, height: cardRect.height * 0.44),
        angleDeg: -8.5,
        fillTop: color(0.11, 0.22, 0.34, 0.92),
        fillBottom: color(0.08, 0.11, 0.22, 0.96),
        strokeStart: color(0.22, 0.90, 0.98, 0.95),
        strokeEnd: color(0.42, 0.50, 1.0, 0.65),
        strokeWidth: max(1.2, s * 0.013),
        accentCircle: false
    )

    // Primary front studio canvas frame (level, luminous cyan -> violet rim)
    drawPhotoFrame(
        offset: CGPoint(x: 0, y: 0),
        size: CGSize(width: cardRect.width * 0.56, height: cardRect.height * 0.48),
        angleDeg: 0.0,
        fillTop: color(0.12, 0.17, 0.29, 0.94),
        fillBottom: color(0.08, 0.09, 0.17, 0.97),
        strokeStart: color(0.28, 0.92, 1.0, 1.0),
        strokeEnd: color(0.76, 0.48, 1.0, 1.0),
        strokeWidth: max(1.5, s * 0.016),
        accentCircle: true
    )

    // 4. Stylized 6-blade luminous aperture ring centered on the primary frame
    let apertureRadius = cardRect.width * 0.155
    let ringWidth = max(1.3, s * 0.015)

    // Soft halo behind aperture
    ctx.saveGState()
    if let halo = CGGradient(
        colorsSpace: colorSpace,
        colors: [color(0.24, 0.88, 1.0, 0.34), color(0.65, 0.40, 1.0, 0.0)] as CFArray,
        locations: [0.0, 1.0]
    ) {
        ctx.drawRadialGradient(
            halo,
            startCenter: center,
            startRadius: apertureRadius * 0.3,
            endCenter: center,
            endRadius: apertureRadius * 1.9,
            options: []
        )
    }
    ctx.restoreGState()

    // Outer aperture ring with cyan-to-violet gradient stroke
    ctx.saveGState()
    let outerRingRect = CGRect(
        x: center.x - apertureRadius,
        y: center.y - apertureRadius,
        width: apertureRadius * 2,
        height: apertureRadius * 2
    )
    ctx.addEllipse(in: outerRingRect)
    ctx.setLineWidth(ringWidth)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    if let rg = CGGradient(
        colorsSpace: colorSpace,
        colors: [color(0.32, 0.95, 1.0, 1.0), color(0.76, 0.50, 1.0, 1.0)] as CFArray,
        locations: [0.0, 1.0]
    ) {
        ctx.drawLinearGradient(
            rg,
            start: CGPoint(x: outerRingRect.minX, y: outerRingRect.maxY),
            end: CGPoint(x: outerRingRect.maxX, y: outerRingRect.minY),
            options: []
        )
    }
    ctx.restoreGState()

    // 6 geometric aperture blades inside ring
    let innerHexRadius = apertureRadius * 0.42
    ctx.saveGState()
    ctx.addEllipse(in: outerRingRect.insetBy(dx: ringWidth * 0.45, dy: ringWidth * 0.45))
    ctx.clip()
    ctx.setLineCap(.round)
    ctx.setLineWidth(max(1.0, s * 0.011))

    for i in 0..<6 {
        let theta = CGFloat(i) * (.pi / 3.0) + (.pi / 6.0)
        let start = CGPoint(
            x: center.x + cos(theta) * innerHexRadius,
            y: center.y + sin(theta) * innerHexRadius
        )
        let tangentAngle = theta + (.pi / 2.25)
        let end = CGPoint(
            x: start.x + cos(tangentAngle) * apertureRadius * 1.15,
            y: start.y + sin(tangentAngle) * apertureRadius * 1.15
        )
        let t = CGFloat(i) / 5.0
        let bladeColor = color(
            0.28 + 0.48 * t,
            0.94 - 0.42 * t,
            1.0,
            0.92
        )
        ctx.setStrokeColor(bladeColor)
        ctx.move(to: start)
        ctx.addLine(to: end)
        ctx.strokePath()
    }
    ctx.restoreGState()

    // Crisp luminous core pupil dot
    let coreRadius = apertureRadius * 0.24
    let coreRect = CGRect(x: center.x - coreRadius, y: center.y - coreRadius, width: coreRadius * 2, height: coreRadius * 2)
    ctx.setFillColor(color(0.92, 0.98, 1.0, 0.96))
    ctx.fillEllipse(in: coreRect)

    // 5. Studio viewfinder corner ticks on outer squircle corners (crisp at >= 32px)
    if pixelSize >= 32 {
        let margin = cardRect.width * 0.115
        let tickLen = cardRect.width * 0.075
        let tickW = max(1.0, s * 0.010)
        ctx.setLineWidth(tickW)
        ctx.setLineCap(.round)
        ctx.setStrokeColor(color(0.72, 0.92, 1.0, 0.48))

        let corners: [(CGPoint, CGFloat, CGFloat)] = [
            (CGPoint(x: cardRect.minX + margin, y: cardRect.maxY - margin), 1, -1),
            (CGPoint(x: cardRect.maxX - margin, y: cardRect.maxY - margin), -1, -1),
            (CGPoint(x: cardRect.minX + margin, y: cardRect.minY + margin), 1, 1),
            (CGPoint(x: cardRect.maxX - margin, y: cardRect.minY + margin), -1, 1)
        ]
        for (pt, dx, dy) in corners {
            ctx.move(to: CGPoint(x: pt.x, y: pt.y + dy * tickLen))
            ctx.addLine(to: pt)
            ctx.addLine(to: CGPoint(x: pt.x + dx * tickLen, y: pt.y))
            ctx.strokePath()
        }
    }

    // 6. Subtle inner specular rim on squircle
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.setLineWidth(max(1.0, s * 0.012))
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    if let rimGrad = CGGradient(
        colorsSpace: colorSpace,
        colors: [color(0.75, 0.94, 1.0, 0.36), color(0.65, 0.46, 1.0, 0.14), color(1, 1, 1, 0.04)] as CFArray,
        locations: [0.0, 0.5, 1.0]
    ) {
        ctx.drawLinearGradient(
            rimGrad,
            start: CGPoint(x: cardRect.minX, y: cardRect.maxY),
            end: CGPoint(x: cardRect.maxX, y: cardRect.minY),
            options: []
        )
    }
    ctx.restoreGState()

    ctx.restoreGState() // End squircle clip

    guard let image = ctx.makeImage() else {
        fatalError("Failed to make CGImage for size \(pixelSize)")
    }
    return image
}

func savePNG(_ image: CGImage, to url: URL) throws {
    let rep = NSBitmapImageRep(cgImage: image)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "GenerateIcon", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
    }
    try data.write(to: url)
}

let iconSpecs: [(name: String, pixels: Int)] = [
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

for spec in iconSpecs {
    let img = drawIcon(pixelSize: spec.pixels)
    let outURL = iconsetDir.appendingPathComponent(spec.name)
    try savePNG(img, to: outURL)
    if spec.pixels == 1024 {
        try savePNG(img, to: previewURL)
    }
}

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconsetDir.path, "-o", icnsURL.path]
try process.run()
process.waitUntilExit()

guard process.terminationStatus == 0 else {
    fputs("iconutil failed with exit code \(process.terminationStatus)\n", stderr)
    exit(1)
}

try? fileManager.removeItem(at: iconsetDir)
print("Generated \(icnsURL.path) successfully.")
