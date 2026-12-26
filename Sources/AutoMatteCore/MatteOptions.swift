import Foundation

/// Everything that tunes the matte and the normalisation. The defaults are the ones the four reference
/// samples were checked with.
public struct MatteOptions: Codable, Equatable {
    public enum Centering: String, Codable, CaseIterable {
        /// The centre of the object's bounding box goes to the centre of the canvas.
        case boundingBox
        /// The alpha-weighted centroid goes to the centre of the canvas.
        case centroid
    }

    public enum Layout: String, Codable, CaseIterable {
        /// The object alone, cut to its edges, with the photo's own pixels: never enlarged, only made smaller
        /// when its longest side passes `canvasSize` (Rui, 12-Dec-2026: «deve retirar o espaço em volta da imagem»).
        case trimmed
        /// A square canvas of `canvasSize`, the object scaled to `targetArea` and centred (equal-area normalisation).
        case square
    }

    /// Share of the canvas the object's alpha should cover (equal-area normalisation).
    public var targetArea: Double = 0.42
    /// Side of the square canvas, in pixels; for a trimmed image, the longest side it may have.
    public var canvasSize: Int = 2048
    public var layout: Layout = .trimmed
    /// Minimum free margin on every side, as a share of the canvas side.
    public var minMargin: Double = 0.04
    /// ΔE (CIE76) below which a pixel reached from the border counts as background.
    public var backgroundTolerance: Float = 8
    /// How much darker than the background (in L*) a neutral pixel may be and still count as cast shadow. 45, as in
    /// Raybox since 19-Dec-2026 (was 60): a grey part of the object darker than that is never taken for a shadow.
    public var shadowTolerance: Float = MatteOptions.defaultShadowTolerance
    /// Neutral means a chroma (C*ab), and a colour shift from the background, below this. Saturated colours are never
    /// treated as shadow. 10, as in Raybox since 19-Dec-2026 (was 14).
    public var shadowMaxChroma: Float = 10
    /// A cast shadow is smooth: printed art is grainy. A neutral pixel with this much grain or more (how far L* is
    /// from the median of its neighbours, averaged over 5 × 5) is art, not shadow (195012: shadow 0–0.5, art 1.5–3.6).
    public var shadowMaxRoughness: Float = 1
    /// The outer ring counts as a uniform background when this share of it is within `ringTolerance` of one colour.
    public var uniformShare: Float = 0.95
    /// ΔE used when classifying the outer ring.
    public var ringTolerance: Float = 3
    public var centering: Centering = .boundingBox
    /// Raybox's «AI subject» mode: the subject mask alone, even on a plain background (no colour flood, no shadow
    /// rule, no faces). Without a subject the cut fails instead of falling back to the colour.
    public var visionOnly: Bool = false

    /// The default shadow tolerance: above it, the shadow's soft-contact and step guards relax step by step, so a
    /// hard studio shadow can still be taken away on demand (Raybox, 19-Dec-2026).
    public static let defaultShadowTolerance: Float = 45

    public init() {}

    /// Fails with a readable message when a value is out of range.
    public func validated() throws -> MatteOptions {
        func check(_ ok: Bool, _ message: String) throws {
            if !ok { throw OptionsError(message: message) }
        }
        try check(targetArea > 0.01 && targetArea < 0.95, "area must be between 0.01 and 0.95")
        try check(canvasSize >= 64 && canvasSize <= 8192, "size must be between 64 and 8192")
        try check(minMargin >= 0 && minMargin < 0.45, "margin must be between 0 and 0.45")
        try check(backgroundTolerance > 0 && backgroundTolerance < 60, "background tolerance must be between 0 and 60")
        try check(shadowTolerance >= 0 && shadowTolerance < 100, "shadow tolerance must be between 0 and 100")
        try check(shadowMaxRoughness > 0, "shadow roughness must be above 0")
        return self
    }
}

public struct OptionsError: Error, CustomStringConvertible {
    public let message: String
    public var description: String { message }
}
