import AppKit
import AutoMatteCore
import SwiftUI

/// The user's choices, kept in UserDefaults.
enum Keys {
    static let area = "targetArea"
    static let size = "canvasSize"
    static let layout = "layout"
    static let margin = "minMargin"
    static let bgTolerance = "backgroundTolerance"
    static let shadowTolerance = "shadowTolerance"
    static let centroid = "centerOnCentroid"
    static let formats = "outputFormats"
    static let flatten = "jpegBackground"
    static let pageColor = "previewPageColor"
    /// Raybox's «AI subject» engine: the subject mask alone.
    static let visionOnly = "visionSubjectOnly"
}

/// The tuning and output choices, read from and written to the defaults the store is given (the app's own, or a
/// suite of the tests' own): never a fixed domain.
enum AppSettings {
    static func register(in d: UserDefaults = .standard) {
        let o = MatteOptions()
        d.register(defaults: [
            Keys.area: o.targetArea,
            Keys.size: o.canvasSize,
            Keys.layout: o.layout.rawValue,
            Keys.margin: o.minMargin,
            Keys.bgTolerance: Double(o.backgroundTolerance),
            Keys.shadowTolerance: Double(o.shadowTolerance),
            Keys.centroid: false,
            // PNG by default: the point of the app is a transparent background (Rui, 12-Dec-2026).
            Keys.formats: OutputFormat.png.rawValue,
            Keys.flatten: "FFFFFF",
            Keys.pageColor: "DAE8F0",
            Keys.visionOnly: false,
        ])
    }

    static func reset(in d: UserDefaults = .standard) {
        for key in [Keys.area, Keys.size, Keys.layout, Keys.margin, Keys.bgTolerance, Keys.shadowTolerance, Keys.centroid,
                    Keys.formats, Keys.flatten, Keys.pageColor, Keys.visionOnly] {
            d.removeObject(forKey: key)
        }
    }

    static func options(in u: UserDefaults) -> MatteOptions {
        var o = MatteOptions()
        o.targetArea = u.double(forKey: Keys.area)
        o.canvasSize = u.integer(forKey: Keys.size)
        o.layout = MatteOptions.Layout(rawValue: u.string(forKey: Keys.layout) ?? "") ?? .trimmed
        o.minMargin = u.double(forKey: Keys.margin)
        o.backgroundTolerance = Float(u.double(forKey: Keys.bgTolerance))
        o.shadowTolerance = Float(u.double(forKey: Keys.shadowTolerance))
        o.centering = u.bool(forKey: Keys.centroid) ? .centroid : .boundingBox
        o.visionOnly = u.bool(forKey: Keys.visionOnly)
        return o
    }

    static func formats(in u: UserDefaults) -> [OutputFormat] {
        let raw = (u.string(forKey: Keys.formats) ?? "").split(separator: ",").map(String.init)
        let chosen = OutputFormat.available.filter { raw.contains($0.rawValue) }
        return chosen.isEmpty ? [.png] : chosen
    }

    static func flatten(in u: UserDefaults) -> SIMD3<Float> { Hex.rgb(u.string(forKey: Keys.flatten)) ?? SIMD3(1, 1, 1) }
}

enum Hex {
    static func rgb(_ s: String?) -> SIMD3<Float>? {
        guard let s else { return nil }
        let hex = s.hasPrefix("#") ? String(s.dropFirst()) : s
        guard hex.count == 6, let v = UInt32(hex, radix: 16) else { return nil }
        return SIMD3(Float((v >> 16) & 0xFF) / 255, Float((v >> 8) & 0xFF) / 255, Float(v & 0xFF) / 255)
    }

    static func color(_ s: String) -> Color {
        let c = rgb(s) ?? SIMD3(1, 1, 1)
        return Color(.sRGB, red: Double(c.x), green: Double(c.y), blue: Double(c.z))
    }

    static func string(_ color: Color) -> String {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? .white
        return String(format: "%02X%02X%02X", Int((ns.redComponent * 255).rounded()),
                      Int((ns.greenComponent * 255).rounded()), Int((ns.blueComponent * 255).rounded()))
    }
}
