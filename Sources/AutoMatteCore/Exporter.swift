import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum OutputFormat: String, Codable, CaseIterable, Identifiable {
    /// RGBA, 8-bit, sRGB, transparent background.
    case png
    /// Flattened onto a solid colour; for pipelines that only take JPEG.
    case jpeg
    /// AVIF with alpha.
    case avif

    public var id: String { rawValue }
    public var fileExtension: String { self == .jpeg ? "jpg" : rawValue }
    /// `nil` when this system does not know the type: never a PNG written under another name.
    var type: UTType? { switch self { case .png: .png; case .jpeg: .jpeg; case .avif: UTType("public.avif") } }
    public var keepsTransparency: Bool { self != .jpeg }

    /// Formats this Mac can actually write (AVIF depends on the OS).
    public static var available: [OutputFormat] {
        let ids = CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []
        return allCases.filter { f in f.type.map { ids.contains($0.identifier) } ?? false }
    }
}

public enum Exporter {
    /// Writes the canvas. JPEG is flattened onto `flatten` (sRGB, 0...1); the other formats keep the alpha.
    public static func write(_ image: RasterImage, as format: OutputFormat, to url: URL,
                             flatten: SIMD3<Float> = SIMD3(1, 1, 1), quality: Double = 0.9) throws {
        let cg: CGImage?
        if format.keepsTransparency {
            cg = image.makeCGImage()
        } else {
            cg = flattened(image, onto: flatten)
        }
        guard let cg, let type = format.type,
              let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
            throw RasterError.cannotWrite(url, format.rawValue)
        }
        var props: [CFString: Any] = [:]
        if format != .png { props[kCGImageDestinationLossyCompressionQuality] = quality }
        CGImageDestinationAddImage(dest, cg, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw RasterError.cannotWrite(url, format.rawValue) }
    }

    static func flattened(_ image: RasterImage, onto c: SIMD3<Float>) -> CGImage? {
        var px = image.pixels
        for i in 0..<image.count {
            let a: Float = px[i * 4 + 3]
            for k in 0..<3 {
                let fg: Float = px[i * 4 + k] * a
                let bg: Float = c[k] * (1 - a)
                px[i * 4 + k] = fg + bg
            }
            px[i * 4 + 3] = 1
        }
        return RasterImage(width: image.width, height: image.height, pixels: px).makeCGImage()
    }
}

/// How the output file is named.
public enum OutputNaming {
    /// A shop SKU is six digits at the start of the name: `205065.jpg.avif` → `205065`.
    public static func sku(in filename: String) -> String? {
        let digits = filename.prefix { $0.isASCII && $0.isNumber }
        guard digits.count == 6 else { return nil }
        let rest = filename.dropFirst(6)
        return rest.isEmpty || rest.first == "." || rest.first == "_" || rest.first == "-" || rest.first == " " ? String(digits) : nil
    }

    /// The name without its image extension(s), preserving dots in the stem (e.g. `foto.v2.final.png` → `foto.v2.final`,
    /// `81Hf37YX6ML._SL1500_.jpg.avif` → `81Hf37YX6ML._SL1500_`).
    public static func baseName(of filename: String) -> String {
        var url = URL(fileURLWithPath: filename)
        let first = url.deletingPathExtension().lastPathComponent
        guard !first.isEmpty, first != filename else { return filename }
        url = url.deletingPathExtension()
        while !url.pathExtension.isEmpty,
              UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true {
            let next = url.deletingPathExtension()
            if next.lastPathComponent.isEmpty || next.lastPathComponent == url.lastPathComponent { break }
            url = next
        }
        let stem = url.lastPathComponent
        return stem.isEmpty ? filename : stem
    }

    /// What a typed SKU may hold in a file name: letters, digits, `-` and `_`. No `/`, `:` or `..`.
    public static func sanitized(_ typed: String?) -> String {
        String((typed ?? "").unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) && $0.isASCII || $0 == "-" || $0 == "_" }
            .map(Character.init))
    }

    /// The SKU typed by the user wins, then a SKU at the start of the name, then the base name.
    public static func outputName(for input: URL, sku typed: String? = nil, format: OutputFormat) -> String {
        let name = input.lastPathComponent
        let clean = sanitized(typed)
        let stem = !clean.isEmpty ? clean : (sku(in: name) ?? baseName(of: name))
        return stem + "." + format.fileExtension
    }
}
