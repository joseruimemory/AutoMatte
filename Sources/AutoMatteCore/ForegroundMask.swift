import CoreGraphics
import CoreVideo
import Foundation
import Vision

/// Something that says, for each pixel, how sure it is that the pixel belongs to the subject.
/// Injectable so that tests do not depend on what Vision makes of a synthetic picture.
public protocol ForegroundMaskProvider {
    /// A soft mask, 0...1, one value per pixel at the image's own size, or nil when no subject was found.
    func mask(for image: CGImage) throws -> [Float]?
    /// A coarser mask of the whole object, 0 or 1 per pixel, for when the subject mask picked something inside the
    /// product (a figure in the cover art) instead of the product itself. Nil when there is none.
    func objectMask(for image: CGImage) throws -> [Float]?
    /// The flat faces found in the photo (a box's front, its spine), as quadrilaterals in pixels, top-left origin.
    func faces(for image: CGImage) throws -> [[CGPoint]]
}

public extension ForegroundMaskProvider {
    func objectMask(for image: CGImage) throws -> [Float]? { nil }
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

    /// Objectness saliency: where the objects are, on a coarse grid (68 × 68), with the holes filled (a sky in the
    /// middle of a box's front is still the box) and scaled to the image. It finds a box as a box when the subject
    /// lifting picks a figure in its cover art (Rui, 12-Dec-2026, 199200: Superman instead of the DC box set).
    public func objectMask(for image: CGImage) throws -> [Float]? {
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        let request = VNGenerateObjectnessBasedSaliencyImageRequest()
        try handler.perform([request])
        guard let observation = request.results?.first else { return nil }
        let pb = observation.pixelBuffer
        let gw = CVPixelBufferGetWidth(pb), gh = CVPixelBufferGetHeight(pb)
        guard gw > 1, gh > 1, let heat = Self.read(pb, width: gw, height: gh) else { return nil }
        // Inside: above half. Holes: the outside pixels the border cannot reach.
        var inside = heat.map { $0 >= 0.5 }
        guard inside.contains(true) else { return nil }
        var reached = [Bool](repeating: false, count: gw * gh)
        var stack: [Int] = []
        for x in 0..<gw { stack.append(x); stack.append((gh - 1) * gw + x) }
        for y in 0..<gh { stack.append(y * gw); stack.append(y * gw + gw - 1) }
        while let i = stack.popLast() {
            guard !reached[i], !inside[i] else { continue }
            reached[i] = true
            let x = i % gw
            if x > 0 { stack.append(i - 1) }
            if x < gw - 1 { stack.append(i + 1) }
            if i >= gw { stack.append(i - gw) }
            if i + gw < gw * gh { stack.append(i + gw) }
        }
        for i in 0..<(gw * gh) where !reached[i] { inside[i] = true }
        // Nearest cell at the image's size (the saliency grid's origin is the top left, as the image's).
        let w = image.width, h = image.height
        var out = [Float](repeating: 0, count: w * h)
        for y in 0..<h {
            let gy = min(gh - 1, y * gh / h)
            for x in 0..<w where inside[gy * gw + min(gw - 1, x * gw / w)] { out[y * w + x] = 1 }
        }
        return out
    }

    /// Rectangle detection: a box set's faces are quadrilaterals with clean edges, found with full confidence even
    /// where the cover art runs white into the white background (199200: clouds at the front's edge).
    public func faces(for image: CGImage) throws -> [[CGPoint]] {
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        let request = VNDetectRectanglesRequest()
        request.maximumObservations = 8
        request.minimumSize = 0.1
        request.minimumAspectRatio = 0.2
        request.quadratureTolerance = 30
        request.minimumConfidence = 0.9
        try handler.perform([request])
        let w = CGFloat(image.width), h = CGFloat(image.height)
        // Vision counts y from the bottom.
        func px(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * w, y: (1 - p.y) * h) }
        return (request.results ?? []).map { [px($0.topLeft), px($0.topRight), px($0.bottomRight), px($0.bottomLeft)] }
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
