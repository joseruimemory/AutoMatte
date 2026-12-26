import CoreGraphics
import CoreVideo
import Foundation
import Vision

/// Something that says, for each pixel, how sure it is that the pixel belongs to the subject.
/// Injectable so that tests do not depend on what Vision makes of a synthetic picture.
public protocol ForegroundMaskProvider {
    /// A soft mask, 0...1, one value per pixel at the image's own size, or nil when no subject was found.
    func mask(for image: CGImage) throws -> [Float]?
    /// The flat faces found in the photo (a box's front, its spine), as quadrilaterals in pixels, top-left origin.
    func faces(for image: CGImage) throws -> [[CGPoint]]
}

public extension ForegroundMaskProvider {
    func faces(for image: CGImage) throws -> [[CGPoint]] { [] }
}

/// Apple's on-device subject lifting (the engine behind "Lift Subject from Background"), all instances merged.
public struct VisionMaskProvider: ForegroundMaskProvider {
    public init() {}

    public func mask(for image: CGImage) throws -> [Float]? {
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        let request = VNGenerateForegroundInstanceMaskRequest()
        try handler.perform([request])
        guard let observation = request.results?.first, !observation.allInstances.isEmpty else { return nil }
        let buffer = try observation.generateScaledMaskForImage(forInstances: observation.allInstances, from: handler)
        return Self.read(buffer, width: image.width, height: image.height)
    }

    /// Rectangle detection: a box set's faces are quadrilaterals with clean edges, found with high confidence even
    /// where the cover art runs white into the white background (199200: clouds at the front's edge).
    public func faces(for image: CGImage) throws -> [[CGPoint]] {
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        let request = Self.rectanglesRequest()
        try handler.perform([request])
        let w = CGFloat(image.width), h = CGFloat(image.height)
        // Vision counts y from the bottom.
        func px(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * w, y: (1 - p.y) * h) }
        return (request.results ?? []).map { [px($0.topLeft), px($0.topRight), px($0.bottomRight), px($0.bottomLeft)] }
    }

    /// The rectangle request behind `faces(for:)`, tuned as in Raybox since 19-Dec-2026 (thinner spines, more
    /// perspective, a little less confidence: 0.18, 40°, 0.75, where it was 0.2, 30°, 0.9). The face rules in
    /// `Matte` decide what a found rectangle may restore.
    static func rectanglesRequest() -> VNDetectRectanglesRequest {
        let request = VNDetectRectanglesRequest()
        request.maximumObservations = 8
        request.minimumSize = 0.1
        request.minimumAspectRatio = 0.18
        request.quadratureTolerance = 40
        request.minimumConfidence = 0.75
        return request
    }

    static func read(_ pb: CVPixelBuffer, width: Int, height: Int) -> [Float]? {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pb),
              CVPixelBufferGetWidth(pb) == width, CVPixelBufferGetHeight(pb) == height else { return nil }
        let rowBytes = CVPixelBufferGetBytesPerRow(pb)
        var out = [Float](repeating: 0, count: width * height)
        switch CVPixelBufferGetPixelFormatType(pb) {
        case kCVPixelFormatType_OneComponent32Float:
            for y in 0..<height {
                let row = (base + y * rowBytes).assumingMemoryBound(to: Float.self)
                for x in 0..<width { out[y * width + x] = row[x] }
            }
        case kCVPixelFormatType_OneComponent8:
            for y in 0..<height {
                let row = (base + y * rowBytes).assumingMemoryBound(to: UInt8.self)
                for x in 0..<width { out[y * width + x] = Float(row[x]) / 255 }
            }
        default:
            return nil
        }
        return out
    }
}
