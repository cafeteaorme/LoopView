import AppKit
import CoreGraphics
import Foundation

/// Shared AppKit drawing utilities for Canvas, Compare, and Single Image viewports.
@MainActor
internal enum CanvasDrawingHelpers {
    /// Returns true if the effective appearance of the view is dark.
    static func isDarkAppearance(for view: NSView) -> Bool {
        let best = view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua])
        return best != .aqua
    }

    /// Studio canvas backdrop fill color adapting cleanly to Dark Studio / Light appearance.
    static func studioBackgroundColor(isDark: Bool) -> NSColor {
        if isDark {
            return NSColor(calibratedRed: 0.082, green: 0.086, blue: 0.098, alpha: 1.0)
        } else {
            return NSColor(calibratedRed: 0.935, green: 0.941, blue: 0.953, alpha: 1.0)
        }
    }

    /// Draws a `CGImage` right-side up in a flipped (`isFlipped == true`) `NSView` context.
    static func drawFlippedCGImage(
        _ image: CGImage,
        in rect: CGRect,
        context ctx: CGContext,
        rotationDegrees: Double = 0,
        flipHorizontal: Bool = false,
        flipVertical: Bool = false,
        opacity: Double = 1.0,
        interpolation: CGInterpolationQuality = .high
    ) {
        ctx.saveGState()
        ctx.setAlpha(CGFloat(min(max(opacity, 0.05), 1.0)))
        ctx.interpolationQuality = interpolation

        let cx = rect.midX
        let cy = rect.midY
        ctx.translateBy(x: cx, y: cy)
        if rotationDegrees != 0 {
            ctx.rotate(by: CGFloat(rotationDegrees * .pi / 180.0))
        }
        // In a flipped NSView, CGContext.draw renders vertically inverted unless we apply scaleY = -1.
        let sx: CGFloat = flipHorizontal ? -1.0 : 1.0
        let sy: CGFloat = flipVertical ? 1.0 : -1.0
        ctx.scaleBy(x: sx, y: sy)

        let localRect = CGRect(
            x: -rect.width * 0.5,
            y: -rect.height * 0.5,
            width: rect.width,
            height: rect.height
        )
        ctx.draw(image, in: localRect)
        ctx.restoreGState()
    }

    /// Draws a centered studio empty-state graphic (SF Symbol + title + optional subtitle) in flipped coordinates.
    static func drawEmptyState(
        in rect: CGRect,
        symbolName: String,
        title: String,
        subtitle: String?,
        isDark: Bool
    ) {
        let primaryColor = isDark
            ? NSColor(calibratedWhite: 0.88, alpha: 0.85)
            : NSColor(calibratedWhite: 0.16, alpha: 0.85)
        let secondaryColor = isDark
            ? NSColor(calibratedWhite: 0.62, alpha: 0.78)
            : NSColor(calibratedWhite: 0.42, alpha: 0.85)
        let symbolColor = isDark
            ? NSColor(calibratedRed: 0.45, green: 0.72, blue: 0.98, alpha: 0.55)
            : NSColor(calibratedRed: 0.22, green: 0.48, blue: 0.86, alpha: 0.65)

        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 16, weight: .semibold),
            .foregroundColor: primaryColor
        ]
        let subtitleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12.5, weight: .regular),
            .foregroundColor: secondaryColor
        ]

        let titleSize = (title as NSString).size(withAttributes: titleAttrs)
        let subtitleSize: CGSize = subtitle.map { ($0 as NSString).size(withAttributes: subtitleAttrs) } ?? .zero
        let iconSize: CGFloat = 40
        let spacing1: CGFloat = 12
        let spacing2: CGFloat = subtitle != nil ? 6 : 0
        let totalHeight = iconSize + spacing1 + titleSize.height + spacing2 + subtitleSize.height

        let startY = rect.midY - totalHeight * 0.5

        if let sym = NSImage(systemSymbolName: symbolName, accessibilityDescription: title)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 32, weight: .light)) {
            let tinted = tintedImage(sym, color: symbolColor)
            let symSize = tinted.size
            let drawRect = CGRect(
                x: rect.midX - symSize.width * 0.5,
                y: startY + (iconSize - symSize.height) * 0.5,
                width: symSize.width,
                height: symSize.height
            )
            tinted.draw(in: drawRect)
        }

        let titleOrigin = CGPoint(
            x: rect.midX - titleSize.width * 0.5,
            y: startY + iconSize + spacing1
        )
        (title as NSString).draw(at: titleOrigin, withAttributes: titleAttrs)

        if let subtitle, !subtitle.isEmpty {
            let subOrigin = CGPoint(
                x: rect.midX - subtitleSize.width * 0.5,
                y: titleOrigin.y + titleSize.height + spacing2
            )
            (subtitle as NSString).draw(at: subOrigin, withAttributes: subtitleAttrs)
        }
    }

    /// Draws a translucent studio badge pill (used for L/R compare headers, rotation angles, zoom indicators).
    static func drawStudioBadge(
        text: String,
        at origin: CGPoint,
        accentColor: NSColor? = nil,
        isDark: Bool = true
    ) {
        let font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .semibold)
        let textColor = isDark
            ? NSColor(calibratedWhite: 0.95, alpha: 0.95)
            : NSColor(calibratedWhite: 0.12, alpha: 0.95)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: textColor
        ]
        let textSize = (text as NSString).size(withAttributes: attrs)
        let dotSpace: CGFloat = accentColor != nil ? 14 : 0
        let padX: CGFloat = 10
        let padY: CGFloat = 5
        let pillRect = CGRect(
            x: origin.x,
            y: origin.y,
            width: textSize.width + padX * 2 + dotSpace,
            height: textSize.height + padY * 2
        )

        let path = NSBezierPath(roundedRect: pillRect, xRadius: pillRect.height * 0.5, yRadius: pillRect.height * 0.5)
        let bg = isDark
            ? NSColor(calibratedRed: 0.08, green: 0.09, blue: 0.12, alpha: 0.84)
            : NSColor(calibratedRed: 0.98, green: 0.98, blue: 0.99, alpha: 0.9)
        bg.setFill()
        path.fill()

        let stroke = isDark
            ? NSColor(calibratedWhite: 1.0, alpha: 0.16)
            : NSColor(calibratedWhite: 0.0, alpha: 0.14)
        stroke.setStroke()
        path.lineWidth = 1.0
        path.stroke()

        if let accentColor {
            let dotRect = CGRect(
                x: pillRect.minX + padX,
                y: pillRect.midY - 3.5,
                width: 7,
                height: 7
            )
            accentColor.setFill()
            NSBezierPath(ovalIn: dotRect).fill()
        }

        let textPoint = CGPoint(
            x: pillRect.minX + padX + dotSpace,
            y: pillRect.minY + padY
        )
        (text as NSString).draw(at: textPoint, withAttributes: attrs)
    }

    /// Draws a precision eyedropper crosshair and floating swatch + hex readout pill near the cursor.
    static func drawEyedropperHUD(
        at cursorPoint: CGPoint,
        in bounds: CGRect,
        pickedColor: PickedColor?
    ) {
        // Precision crosshair reticle
        let reticleRadius: CGFloat = 10
        let ringRect = CGRect(
            x: cursorPoint.x - reticleRadius,
            y: cursorPoint.y - reticleRadius,
            width: reticleRadius * 2,
            height: reticleRadius * 2
        )
        let ringPath = NSBezierPath(ovalIn: ringRect)
        NSColor.black.withAlphaComponent(0.75).setStroke()
        ringPath.lineWidth = 2.4
        ringPath.stroke()

        let innerColor = pickedColor?.nsColor ?? NSColor.white
        innerColor.setStroke()
        ringPath.lineWidth = 1.3
        ringPath.stroke()

        guard let color = pickedColor else { return }

        let hexText = color.hexString
        let rgbText = "\(color.r), \(color.g), \(color.b)"
        let hexAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 11.5, weight: .bold),
            .foregroundColor: NSColor.white
        ]
        let rgbAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 10.0, weight: .regular),
            .foregroundColor: NSColor(calibratedWhite: 0.76, alpha: 1.0)
        ]

        let hexSize = (hexText as NSString).size(withAttributes: hexAttrs)
        let rgbSize = (rgbText as NSString).size(withAttributes: rgbAttrs)
        let swatchSize: CGFloat = 22
        let pad: CGFloat = 8
        let gap: CGFloat = 8
        let boxW = pad + swatchSize + gap + max(hexSize.width, rgbSize.width) + pad
        let boxH = max(swatchSize, hexSize.height + rgbSize.height) + pad * 2

        var boxX = cursorPoint.x + 18
        var boxY = cursorPoint.y + 18
        if boxX + boxW > bounds.maxX - 8 {
            boxX = cursorPoint.x - boxW - 18
        }
        if boxY + boxH > bounds.maxY - 8 {
            boxY = cursorPoint.y - boxH - 18
        }

        let boxRect = CGRect(x: boxX, y: boxY, width: boxW, height: boxH)
        let pill = NSBezierPath(roundedRect: boxRect, xRadius: 8, yRadius: 8)
        NSColor(calibratedRed: 0.08, green: 0.09, blue: 0.12, alpha: 0.92).setFill()
        pill.fill()
        NSColor(calibratedWhite: 1.0, alpha: 0.18).setStroke()
        pill.lineWidth = 1.0
        pill.stroke()

        let swatchRect = CGRect(
            x: boxRect.minX + pad,
            y: boxRect.midY - swatchSize * 0.5,
            width: swatchSize,
            height: swatchSize
        )
        let swatchPath = NSBezierPath(roundedRect: swatchRect, xRadius: 5, yRadius: 5)
        color.nsColor.setFill()
        swatchPath.fill()
        NSColor(calibratedWhite: 1.0, alpha: 0.35).setStroke()
        swatchPath.lineWidth = 1.0
        swatchPath.stroke()

        let textX = swatchRect.maxX + gap
        let hexY = boxRect.minY + pad - 1
        (hexText as NSString).draw(at: CGPoint(x: textX, y: hexY), withAttributes: hexAttrs)
        (rgbText as NSString).draw(at: CGPoint(x: textX, y: hexY + hexSize.height), withAttributes: rgbAttrs)
    }

    /// Produces a tinted copy of a template SF Symbol image for crisp CoreGraphics drawing.
    static func tintedImage(_ image: NSImage, color: NSColor) -> NSImage {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return image }
        let out = NSImage(size: size)
        out.lockFocus()
        color.set()
        let rect = CGRect(origin: .zero, size: size)
        image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0)
        rect.fill(using: .sourceAtop)
        out.unlockFocus()
        out.isTemplate = false
        return out
    }

    // MARK: - Rotation Magnetic Snap & Formatting

    /// Normalizes any angle in degrees into `[0, 360)`.
    static func normalizedAngle360(_ degrees: Double) -> Double {
        let mod = degrees.truncatingRemainder(dividingBy: 360.0)
        return mod < 0 ? mod + 360.0 : mod
    }

    /// Computes shortest signed angular difference in degrees from `from` to `to` within `[-180, 180]`.
    static func shortestAngleDelta(from: Double, to: Double) -> Double {
        var delta = (to - from).truncatingRemainder(dividingBy: 360.0)
        if delta > 180.0 { delta -= 360.0 }
        if delta < -180.0 { delta += 360.0 }
        return delta
    }

    /// Applies ±threshold° magnetic snap to `0°, 90°, 180°, 270°` unless `bypass` is true.
    static func magneticSnapRotation(
        _ rawDegrees: Double,
        threshold: Double = 3.0,
        bypass: Bool = false
    ) -> (degrees: Double, snappedCardinal: Int?) {
        let norm = normalizedAngle360(rawDegrees)
        guard !bypass else { return (norm, nil) }
        for cardinal in [0, 90, 180, 270] {
            let diff = shortestAngleDelta(from: Double(cardinal), to: norm)
            if abs(diff) <= threshold {
                return (Double(cardinal), cardinal)
            }
        }
        return (norm, nil)
    }

    /// Formats a clean rotation degree HUD string (e.g. `90°` when snapped, `14.5°` otherwise).
    static func formatRotationBadge(_ degrees: Double, isSnapped: Bool) -> String {
        let norm = normalizedAngle360(degrees)
        let display = norm >= 359.95 ? 0.0 : norm
        if isSnapped || abs(display - display.rounded()) < 0.05 {
            return String(format: "%.0f\u{00B0}", display.rounded())
        }
        return String(format: "%.1f\u{00B0}", display)
    }

    // MARK: - Zero-Blur GPU-Friendly Studio Framing & Loading Spinner

    /// Draws a lightweight, zero-Gaussian-blur studio matte & 2-pass bevel behind an image frame.
    static func drawStudioFrameBackdrop(
        in rect: CGRect,
        context ctx: CGContext,
        isDark: Bool,
        rotationDegrees: Double = 0,
        alpha: CGFloat = 1.0
    ) {
        ctx.saveGState()
        ctx.setAlpha(min(max(alpha, 0.0), 1.0))
        ctx.translateBy(x: rect.midX, y: rect.midY)
        if rotationDegrees != 0 {
            ctx.rotate(by: CGFloat(rotationDegrees * .pi / 180.0))
        }
        let localRect = CGRect(
            x: -rect.width * 0.5,
            y: -rect.height * 0.5,
            width: rect.width,
            height: rect.height
        )

        // Subtle outer soft rim (zero CPU Gaussian blur)
        let outerRim = localRect.insetBy(dx: -2.0, dy: -2.0).offsetBy(dx: 0, dy: 2.0)
        ctx.setFillColor(NSColor.black.withAlphaComponent(isDark ? 0.28 : 0.10).cgColor)
        ctx.fill(outerRim)

        // Inner matte placeholder fill
        let fill = isDark
            ? NSColor(calibratedRed: 0.13, green: 0.14, blue: 0.17, alpha: 1.0).cgColor
            : NSColor(calibratedRed: 0.88, green: 0.89, blue: 0.92, alpha: 1.0).cgColor
        ctx.setFillColor(fill)
        ctx.fill(localRect)

        // Crisp 1pt studio hairline border
        ctx.setStrokeColor(
            isDark
                ? NSColor(calibratedWhite: 1.0, alpha: 0.10).cgColor
                : NSColor(calibratedWhite: 0.0, alpha: 0.12).cgColor
        )
        ctx.setLineWidth(1.0)
        ctx.stroke(localRect.insetBy(dx: -0.5, dy: -0.5))
        ctx.restoreGState()
    }

    /// Draws a clean, non-blocking studio loading arc centered in `rect`.
    static func drawLoadingSpinner(
        in rect: CGRect,
        phase: CGFloat,
        isDark: Bool
    ) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let radius: CGFloat = 14
        let center = CGPoint(x: rect.midX, y: rect.midY)

        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineWidth(2.6)

        // Subtle circular track
        ctx.setStrokeColor(
            isDark
                ? NSColor(calibratedWhite: 1.0, alpha: 0.12).cgColor
                : NSColor(calibratedWhite: 0.0, alpha: 0.12).cgColor
        )
        ctx.addArc(center: center, radius: radius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
        ctx.strokePath()

        // Luminous rotating arc
        let startAngle = phase * .pi * 2.0
        let endAngle = startAngle + .pi * 1.25
        ctx.setStrokeColor(
            isDark
                ? NSColor(calibratedRed: 0.32, green: 0.78, blue: 0.98, alpha: 0.92).cgColor
                : NSColor(calibratedRed: 0.14, green: 0.50, blue: 0.88, alpha: 0.92).cgColor
        )
        ctx.addArc(center: center, radius: radius, startAngle: startAngle, endAngle: endAngle, clockwise: false)
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// Renders a crisp rounded drag preview image (with stacked card feel + count badge when `count > 1`).
    static func makeDragPreviewImage(from image: CGImage?, count: Int) -> NSImage {
        let size = NSSize(width: 96, height: 96)
        let out = NSImage(size: size)
        out.lockFocus()
        guard let ctx = NSGraphicsContext.current?.cgContext else {
            out.unlockFocus()
            return out
        }

        // Stacked back card when dragging multiple selected items (centered symmetrically in 96x96)
        if count > 1 {
            let backRect = CGRect(x: 16, y: 16, width: 68, height: 68)
            let backPath = NSBezierPath(roundedRect: backRect, xRadius: 10, yRadius: 10)
            NSColor(calibratedRed: 0.16, green: 0.18, blue: 0.24, alpha: 0.85).setFill()
            backPath.fill()
            NSColor.white.withAlphaComponent(0.22).setStroke()
            backPath.lineWidth = 1.0
            backPath.stroke()
        }

        let cardRect = CGRect(x: 12, y: 12, width: 72, height: 72)
        let cardPath = NSBezierPath(roundedRect: cardRect, xRadius: 10, yRadius: 10)
        NSColor(calibratedRed: 0.11, green: 0.12, blue: 0.16, alpha: 0.95).setFill()
        cardPath.fill()

        if let image {
            ctx.saveGState()
            cardPath.addClip()
            let imgW = max(CGFloat(image.width), 1)
            let imgH = max(CGFloat(image.height), 1)
            let scale = max(cardRect.width / imgW, cardRect.height / imgH)
            let drawW = imgW * scale
            let drawH = imgH * scale
            let drawRect = CGRect(
                x: cardRect.midX - drawW * 0.5,
                y: cardRect.midY - drawH * 0.5,
                width: drawW,
                height: drawH
            )
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: drawRect)
            ctx.restoreGState()
        }

        NSColor.white.withAlphaComponent(0.32).setStroke()
        cardPath.lineWidth = 1.4
        cardPath.stroke()

        // Multi-item count pill badge (top-right in standard unflipped NSImage coordinates)
        if count > 1 {
            let text = "\(count)"
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedSystemFont(ofSize: 11.5, weight: .bold),
                .foregroundColor: NSColor.white
            ]
            let textSize = (text as NSString).size(withAttributes: attrs)
            let badgeW = max(textSize.width + 12, 22)
            let badgeH: CGFloat = 20
            let badgeRect = CGRect(x: size.width - badgeW - 4, y: size.height - badgeH - 4, width: badgeW, height: badgeH)
            let badgePath = NSBezierPath(roundedRect: badgeRect, xRadius: badgeH * 0.5, yRadius: badgeH * 0.5)
            NSColor(calibratedRed: 0.14, green: 0.62, blue: 0.96, alpha: 0.96).setFill()
            badgePath.fill()
            NSColor.white.withAlphaComponent(0.85).setStroke()
            badgePath.lineWidth = 1.2
            badgePath.stroke()
            (text as NSString).draw(
                at: CGPoint(x: badgeRect.midX - textSize.width * 0.5, y: badgeRect.midY - textSize.height * 0.5),
                withAttributes: attrs
            )
        }

        out.unlockFocus()
        return out
    }
}
