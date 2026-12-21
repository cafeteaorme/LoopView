import AppKit
import CoreGraphics
import CoreML
import Foundation
import SwiftUI
import XCTest
@testable import LoopViewCore

final class LoopViewV19Tests: XCTestCase {

    // MARK: - 1. 200ms Studio Tooltip Shortcut Parsing & Default Delay

    func testStudioTooltipDefaultDelayAndShortcutParsing() {
        XCTAssertEqual(StudioTooltipManager.defaultDelaySeconds, 0.20, accuracy: 0.001)

        let p1 = StudioTooltipManager.parseTooltipText("打开精修工作台：8 项调色与魔法橡皮擦（⌘⇧R）")
        XCTAssertEqual(p1.body, "打开精修工作台：8 项调色与魔法橡皮擦")
        XCTAssertEqual(p1.shortcut, "⌘⇧R")

        let p2 = StudioTooltipManager.parseTooltipText("Mark as Approved / Keep (P)")
        XCTAssertEqual(p2.body, "Mark as Approved / Keep")
        XCTAssertEqual(p2.shortcut, "P")

        let p3 = StudioTooltipManager.parseTooltipText("Clear all active filters")
        XCTAssertEqual(p3.body, "Clear all active filters")
        XCTAssertNil(p3.shortcut)
    }

    // MARK: - 2. Smart Double-Click Routing (Browser Split -> Quick Preview <-> Full Workspace)

    func testSmartDoubleClickPreviewRouting() {
        // Browser split preview (not lightbox) + fitted -> enters Quick Preview
        XCTAssertEqual(
            SingleImageNSView.resolveDoubleClickAction(isPreviewLightbox: false, isZoomedIn: false),
            .enterQuickPreview
        )
        // Quick Preview (lightbox) + fitted -> expands into full Studio Workspace
        XCTAssertEqual(
            SingleImageNSView.resolveDoubleClickAction(isPreviewLightbox: true, isZoomedIn: false),
            .expandWorkspace
        )
        // Either view when zoomed in -> resets smoothly to Fit first
        XCTAssertEqual(
            SingleImageNSView.resolveDoubleClickAction(isPreviewLightbox: false, isZoomedIn: true),
            .resetToFit
        )
        XCTAssertEqual(
            SingleImageNSView.resolveDoubleClickAction(isPreviewLightbox: true, isZoomedIn: true),
            .resetToFit
        )
    }

    // MARK: - 3. Non-Square Aspect-Preserving & Display P3 Color-Matched Core ML Inpainting

    func testDisplayP3AndNonSquareInpaintingCoordinateAndColorAccuracy() throws {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let modelsDir = appSupport.appendingPathComponent("LoopView/Models", isDirectory: true)
        let compiledURL = modelsDir.appendingPathComponent(MagicEraserCatalog.defaultCompiledName, isDirectory: true)
        guard FileManager.default.fileExists(atPath: compiledURL.path) else {
            throw XCTSkip("Optional LaMa Core ML model not installed locally.")
        }

        // Non-square 1200x520 Display P3 image with red blemish near TOP-LEFT (x=200, y=100) to verify zero Y-flip and P3 color parity
        let w = 1200, h = 520
        let p3 = CGColorSpace(name: CGColorSpace.displayP3)!
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                let inTopLeftBlemish = (x >= 180 && x < 220 && y >= 80 && y < 120)
                let p = (y * w + x) * 4
                if inTopLeftBlemish {
                    bytes[p] = 235; bytes[p + 1] = 25; bytes[p + 2] = 25; bytes[p + 3] = 255
                } else {
                    bytes[p] = 65; bytes[p + 1] = 175; bytes[p + 2] = 135; bytes[p + 3] = 255
                }
            }
        }
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
        let p3Image = CGImage(
            width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: w * 4, space: p3, bitmapInfo: info, provider: provider,
            decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )!

        // Paint stroke strictly over top-left blemish (normalized x=200/1200, y=100/520)
        let engine = MagicEraserEngine()
        let stroke = EraserStroke(
            points: [CGPoint(x: 200.0 / 1200.0, y: 100.0 / 520.0)],
            brushWidthRatio: 0.06,
            isRemoveMask: false
        )
        let mask = try XCTUnwrap(engine.renderMask(strokes: [stroke], imageSize: CGSize(width: w, height: h)))
        let (outImg, _) = try engine.inpaint(image: p3Image, mask: mask, compiledModelURL: compiledURL)

        XCTAssertEqual(outImg.width, w)
        XCTAssertEqual(outImg.height, h)
        XCTAssertEqual(outImg.colorSpace?.name, CGColorSpace.displayP3)

        // Read back in Display P3 and verify (200, 100) was erased close to (65, 175, 135) with no P3 red shift!
        var outBytes = [UInt8](repeating: 0, count: w * h * 4)
        outBytes.withUnsafeMutableBytes { ptr in
            let ctx = CGContext(
                data: ptr.baseAddress, width: w, height: h, bitsPerComponent: 8,
                bytesPerRow: w * 4, space: p3, bitmapInfo: info.rawValue
            )!
            ctx.draw(outImg, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        let blemishCenter = (100 * w + 200) * 4
        XCTAssertLessThan(abs(Int(outBytes[blemishCenter]) - 65), 25, "P3 Red channel should match background without shift")
        XCTAssertLessThan(abs(Int(outBytes[blemishCenter + 1]) - 175), 25, "P3 Green channel should match background")
        XCTAssertLessThan(abs(Int(outBytes[blemishCenter + 2]) - 135), 25, "P3 Blue channel should match background")

        // Verify bottom-left (200, 420) stayed untouched (guards against any Y-axis flip!)
        let mirroredBottom = (420 * w + 200) * 4
        XCTAssertEqual(outBytes[mirroredBottom], 65)
        XCTAssertEqual(outBytes[mirroredBottom + 1], 175)
        XCTAssertEqual(outBytes[mirroredBottom + 2], 135)
    }

    // MARK: - 4. Pure-AppKit Tooltip Frame Anchoring & Edge Clamping (v1.9.1)

    func testStudioTooltipPanelFrameExactAnchoringAndClamping() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let tipSize = CGSize(width: 180, height: 28)

        // Centered cleanly directly below a mid-screen button
        let midAnchor = CGRect(x: 700, y: 500, width: 32, height: 28)
        let below = StudioTooltipManager.computePanelFrame(tipSize: tipSize, anchorScreenRect: midAnchor, screenVisibleFrame: screen)
        XCTAssertEqual(below.midX, midAnchor.midX, accuracy: 1.0)
        XCTAssertEqual(below.maxY, midAnchor.minY - 7, accuracy: 1.0)
        XCTAssertEqual(below.size, tipSize)

        // Near bottom edge -> flips cleanly ABOVE the anchor button
        let bottomAnchor = CGRect(x: 700, y: 12, width: 32, height: 28)
        let above = StudioTooltipManager.computePanelFrame(tipSize: tipSize, anchorScreenRect: bottomAnchor, screenVisibleFrame: screen)
        XCTAssertEqual(above.minY, bottomAnchor.maxY + 7, accuracy: 1.0)

        // Near right edge -> stays clamped inside screen visibleFrame with margin
        let rightAnchor = CGRect(x: 1400, y: 500, width: 28, height: 28)
        let clamped = StudioTooltipManager.computePanelFrame(tipSize: tipSize, anchorScreenRect: rightAnchor, screenVisibleFrame: screen)
        XCTAssertLessThanOrEqual(clamped.maxX, screen.maxX - 10)
        XCTAssertGreaterThanOrEqual(clamped.minX, screen.minX + 10)
    }

    // MARK: - 5. Constant Screen-Size Eraser Brush Gets Proportionally Finer When Zoomed In (v1.9.1)

    func testRetouchEraserBrushDoesNotGrowWithImageZoom() {
        let brushPt: CGFloat = 36
        let ratioAt1x = RetouchStageNSView.computeBrushWidthRatio(brushSizePoints: brushPt, drawnImageWidth: 800)
        let ratioAt4x = RetouchStageNSView.computeBrushWidthRatio(brushSizePoints: brushPt, drawnImageWidth: 3200)
        let ratioAt8x = RetouchStageNSView.computeBrushWidthRatio(brushSizePoints: brushPt, drawnImageWidth: 6400)

        // Zooming in 4x must make the brush stroke 4x FINER on the image (NOT 4x bigger!)
        XCTAssertEqual(ratioAt1x, 36.0 / 800.0, accuracy: 0.0001)
        XCTAssertEqual(ratioAt4x, ratioAt1x / 4.0, accuracy: 0.0001)
        XCTAssertEqual(ratioAt8x, ratioAt1x / 8.0, accuracy: 0.0001)
        XCTAssertLessThan(ratioAt4x, ratioAt1x)
        XCTAssertLessThan(ratioAt8x, ratioAt4x)
    }

    // MARK: - 6. Real NSWindow SwiftUI Tooltip Anchor Geometry Test (macOS 14+ clipsToBounds Guard, v1.9.2)

    @MainActor
    func testSwiftUITooltipAnchorsResolveExactButtonRectsNotWindowRect() throws {
        let testView = HStack(spacing: 12) {
            Button("A") {}
                .buttonStyle(.plain)
                .frame(width: 60, height: 28)
                .studioTooltip("Button A (A)")
            Button("B") {}
                .buttonStyle(.plain)
                .frame(width: 80, height: 28)
                .studioTooltip("Button B (B)")
            Button("C") {}
                .buttonStyle(.plain)
                .frame(width: 100, height: 28)
                .studioTooltip("Button C (C)")
        }
        .padding(20)
        .frame(width: 400, height: 200, alignment: .topLeading)

        let win = NSWindow(
            contentRect: CGRect(x: 300, y: 300, width: 400, height: 200),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        let hosting = NSHostingView(rootView: testView)
        win.contentView = hosting
        win.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()

        func collectAnchors(in view: NSView) -> [TooltipTrackingNSView] {
            var result: [TooltipTrackingNSView] = []
            if let anchor = view as? TooltipTrackingNSView {
                result.append(anchor)
            }
            for sub in view.subviews {
                result.append(contentsOf: collectAnchors(in: sub))
            }
            return result
        }

        let anchors = collectAnchors(in: hosting)
        XCTAssertEqual(anchors.count, 3)

        let byText = Dictionary(uniqueKeysWithValues: anchors.map { ($0.tooltipText, $0) })
        let a = try XCTUnwrap(byText["Button A (A)"])
        let b = try XCTUnwrap(byText["Button B (B)"])
        let c = try XCTUnwrap(byText["Button C (C)"])

        for anchor in [a, b, c] {
            XCTAssertTrue(anchor.clipsToBounds, "TooltipTrackingNSView MUST set clipsToBounds = true on macOS 14+")
        }

        let rectA = try XCTUnwrap(a.currentAnchorScreenRect())
        let rectB = try XCTUnwrap(b.currentAnchorScreenRect())
        let rectC = try XCTUnwrap(c.currentAnchorScreenRect())

        // Exact individual button widths (NOT window width 400!)
        XCTAssertEqual(rectA.width, 60, accuracy: 1.0)
        XCTAssertEqual(rectB.width, 80, accuracy: 1.0)
        XCTAssertEqual(rectC.width, 100, accuracy: 1.0)
        XCTAssertEqual(rectA.height, 28, accuracy: 1.0)

        // Strictly ordered left-to-right with 12pt spacing and zero overlap
        XCTAssertEqual(rectB.minX - rectA.maxX, 12, accuracy: 1.0)
        XCTAssertEqual(rectC.minX - rectB.maxX, 12, accuracy: 1.0)
        XCTAssertFalse(rectA.intersects(rectB))
        XCTAssertFalse(rectB.intersects(rectC))

        // Verify unified single-monitor hit-tester resolves A, gap(nil), B, C identically from any entry direction
        let mgr = StudioTooltipManager.shared
        mgr.register(anchor: a)
        mgr.register(anchor: b)
        mgr.register(anchor: c)
        XCTAssertEqual(mgr.resolveAnchor(at: CGPoint(x: rectA.midX, y: rectA.midY), in: win, requireVisibleWindow: false)?.tooltipText, "Button A (A)")
        XCTAssertNil(mgr.resolveAnchor(at: CGPoint(x: rectA.maxX + 6, y: rectA.midY), in: win, requireVisibleWindow: false))
        XCTAssertEqual(mgr.resolveAnchor(at: CGPoint(x: rectB.midX, y: rectB.midY), in: win, requireVisibleWindow: false)?.tooltipText, "Button B (B)")
        XCTAssertEqual(mgr.resolveAnchor(at: CGPoint(x: rectC.midX, y: rectC.midY), in: win, requireVisibleWindow: false)?.tooltipText, "Button C (C)")
    }
}
