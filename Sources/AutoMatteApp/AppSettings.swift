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
    static let folder = "outputFolder"
    static let autoSave = "saveAutomatically"
    static let pageColor = "previewPageColor"
}

enum AppSettings {
    static let defaultFolder = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("AutoMatte", isDirectory: true)

    static func register() {
        let d = MatteOptions()
        UserDefaults.standard.register(defaults: [
            Keys.area: d.targetArea,
            Keys.size: d.canvasSize,
            Keys.layout: d.layout.rawValue,
            Keys.margin: d.minMargin,
            Keys.bgTolerance: Double(d.backgroundTolerance),
            Keys.shadowTolerance: Double(d.shadowTolerance),
            Keys.centroid: false,
            // PNG by default: the point of the app is a transparent background (Rui, 12-Dec-2026).
            Keys.formats: OutputFormat.png.rawValue,
            Keys.flatten: "FFFFFF",
            Keys.folder: defaultFolder.path,
            Keys.autoSave: true,
            Keys.pageColor: "DAE8F0",
        ])
    }

    static func reset() {
        for key in [Keys.area, Keys.size, Keys.layout, Keys.margin, Keys.bgTolerance, Keys.shadowTolerance, Keys.centroid,
                    Keys.formats, Keys.flatten, Keys.folder, Keys.autoSave, Keys.pageColor] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    static var options: MatteOptions {
        let u = UserDefaults.standard
        var o = MatteOptions()
        o.targetArea = u.double(forKey: Keys.area)
        o.canvasSize = u.integer(forKey: Keys.size)
        o.layout = MatteOptions.Layout(rawValue: u.string(forKey: Keys.layout) ?? "") ?? .trimmed
        o.minMargin = u.double(forKey: Keys.margin)
        o.backgroundTolerance = Float(u.double(forKey: Keys.bgTolerance))
        o.shadowTolerance = Float(u.double(forKey: Keys.shadowTolerance))
        o.centering = u.bool(forKey: Keys.centroid) ? .centroid : .boundingBox
        return o
    }

    static var formats: [OutputFormat] {
        let raw = (UserDefaults.standard.string(forKey: Keys.formats) ?? "").split(separator: ",").map(String.init)
        let chosen = OutputFormat.available.filter { raw.contains($0.rawValue) }
        return chosen.isEmpty ? [.png] : chosen
    }

    static var flatten: SIMD3<Float> { Hex.rgb(UserDefaults.standard.string(forKey: Keys.flatten)) ?? SIMD3(1, 1, 1) }

    static var folder: URL {
        URL(fileURLWithPath: UserDefaults.standard.string(forKey: Keys.folder) ?? defaultFolder.path, isDirectory: true)
    }

    static var autoSave: Bool { UserDefaults.standard.bool(forKey: Keys.autoSave) }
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
