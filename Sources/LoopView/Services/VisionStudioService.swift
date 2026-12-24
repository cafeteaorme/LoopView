import AppKit
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

public enum VisionStudioError: LocalizedError, Sendable {
    case noSubjectDetected
    case subjectRenderFailed
    case noTextDetected
    case failedToLoadImage

    public var errorDescription: String? {
        switch self {
        case .noSubjectDetected:
            return "No foreground subject could be isolated in this image."
        case .subjectRenderFailed:
            return "Failed to render transparent subject cutout."
        case .noTextDetected:
            return "No readable text found in this image."
        case .failedToLoadImage:
            return "Unable to load source image for Vision processing."
        }
    }
}

/// Native macOS 14+ Apple Neural Engine Vision service:
/// - Subject Lift / Transparent PNG Cutout (`VNGenerateForegroundInstanceMaskRequest`)
/// - Multi-language Live Text OCR (`VNRecognizeTextRequest` for zh-Hans, zh-Hant, en, ja, ko, etc.)
/// Zero external models or downloads required.
public final class VisionStudioService: @unchecked Sendable {
    public static let shared = VisionStudioService()

    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    public init() {}

    // MARK: - Subject Lift (Apple Photos "Copy Subject" Cutout)

    /// Isolates the foreground subject(s) from `image` into a crisp transparent RGBA `CGImage`,
    /// tightly trimmed to the subject's non-transparent bounding box with a tiny 2px clean margin.
    public func extractSubject(from image: CGImage, trimTransparentMargins: Bool = true) async throws -> CGImage {
        try await Task.detached(priority: .userInitiated) { [ciContext] in
            let request = VNGenerateForegroundInstanceMaskRequest()
            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            try handler.perform([request])

            guard let observation = request.results?.first,
                  !observation.allInstances.isEmpty else {
                throw VisionStudioError.noSubjectDetected
            }

            let maskPixelBuffer = try observation.generateScaledMaskForImage(
                forInstances: observation.allInstances,
                from: handler
            )

            let sourceCI = CIImage(cgImage: image)
            let maskCI = CIImage(cvPixelBuffer: maskPixelBuffer)

            guard let blendFilter = CIFilter(name: "CIBlendWithMask") else {
                throw VisionStudioError.subjectRenderFailed
            }
            blendFilter.setValue(sourceCI, forKey: kCIInputImageKey)
            blendFilter.setValue(CIImage.empty(), forKey: kCIInputBackgroundImageKey)
            blendFilter.setValue(maskCI, forKey: kCIInputMaskImageKey)

            guard let outputCI = blendFilter.outputImage else {
                throw VisionStudioError.subjectRenderFailed
            }

            let extent = sourceCI.extent
            let colorSpace = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            guard let fullCutout = ciContext.createCGImage(
                outputCI,
                from: extent,
                format: .RGBA8,
                colorSpace: colorSpace
            ) else {
                throw VisionStudioError.subjectRenderFailed
            }

            if trimTransparentMargins, let trimmed = Self.trimTransparentBounds(of: fullCutout, padding: 2) {
                return trimmed
            }
            return fullCutout
        }.value
    }

    // MARK: - Live Text OCR (Multi-Language Accurate Text Extraction)

    /// Extracts readable text lines from `image` using Apple Vision `.accurate` recognition
    /// with automatic language detection (Chinese, English, Japanese, Korean, European languages).
    public func recognizeText(in image: CGImage) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.automaticallyDetectsLanguage = true
            request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US", "ja-JP", "ko-KR"]

            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            try handler.perform([request])

            guard let observations = request.results, !observations.isEmpty else {
                throw VisionStudioError.noTextDetected
            }

            // Sort top-to-bottom, then left-to-right for natural reading order
            let sorted = observations.sorted { a, b in
                let yDiff = abs(a.boundingBox.midY - b.boundingBox.midY)
                if yDiff > 0.025 {
                    return a.boundingBox.midY > b.boundingBox.midY
                }
                return a.boundingBox.minX < b.boundingBox.minX
            }

            let lines = sorted.compactMap { obs -> String? in
                let text = obs.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines)
                return (text?.isEmpty == false) ? text : nil
            }

            let joined = lines.joined(separator: "\n")
            guard !joined.isEmpty else {
                throw VisionStudioError.noTextDetected
            }
            return joined
        }.value
    }

    // MARK: - Clipboard Helper (Preserves Alpha Channel PNG)

    @MainActor
    public static func copyImageToPasteboard(_ image: CGImage) -> Bool {
        let pb = NSPasteboard.general
        pb.clearContents()

        let pngData = NSMutableData()
        var wrotePNG = false
        if let dest = CGImageDestinationCreateWithData(pngData as CFMutableData, UTType.png.identifier as CFString, 1, nil) {
            CGImageDestinationAddImage(dest, image, nil)
            wrotePNG = CGImageDestinationFinalize(dest)
        }

        let item = NSPasteboardItem()
        if wrotePNG {
            item.setData(pngData as Data, forType: .png)
        }
        let nsImage = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        if let tiff = nsImage.tiffRepresentation {
            item.setData(tiff, forType: .tiff)
        }
        return pb.writeObjects([item])
    }

    // MARK: - Alpha Bounds Trimmer

    private static func trimTransparentBounds(of image: CGImage, padding: Int) -> CGImage? {
        let w = image.width
        let h = image.height
        guard w > 4, h > 4 else { return image }

        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
        let ok = bytes.withUnsafeMutableBytes { ptr -> Bool in
            guard let base = ptr.baseAddress,
                  let ctx = CGContext(
                      data: base, width: w, height: h, bitsPerComponent: 8,
                      bytesPerRow: w * 4, space: cs, bitmapInfo: info.rawValue
                  ) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return image }

        var minX = w
        var minY = h
        var maxX = -1
        var maxY = -1
        for y in 0..<h {
            let row = y * w * 4
            for x in 0..<w {
                if bytes[row + x * 4 + 3] > 12 {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }

        let rx = max(minX - padding, 0)
        let ry = max(minY - padding, 0)
        let rw = min(maxX + padding + 1, w) - rx
        let rh = min(maxY + padding + 1, h) - ry
        guard rw > 0, rh > 0 else { return image }
        return image.cropping(to: CGRect(x: rx, y: ry, width: rw, height: rh))
    }
}
