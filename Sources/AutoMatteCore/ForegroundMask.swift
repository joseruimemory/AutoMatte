import CoreGraphics
import CoreVideo
import Foundation
import Vision

/// Something that says, for each pixel, how sure it is that the pixel belongs to the subject.
/// Injectable so that tests do not depend on what Vision makes of a synthetic picture.
public protocol ForegroundMaskProvider {
    /// A soft mask, 0...1, one value per pixel at the image's own size, or nil when no subject was found.
    func mask(for image: CGImage) throws -> [Float]?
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
