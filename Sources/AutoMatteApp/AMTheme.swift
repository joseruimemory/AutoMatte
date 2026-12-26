import SwiftUI
import AppKit

/// Design System **Mate Mineral Neutro** + grelha canónica **DIN A6 (340 × 480 pt · C1–C4)** do Arsenal Ray Guns.
enum AMTheme {
    private static func adaptive(
        light: (CGFloat, CGFloat, CGFloat, CGFloat),
        dark: (CGFloat, CGFloat, CGFloat, CGFloat)
    ) -> Color {
        Color(nsColor: adaptiveNS(light: light, dark: dark))
    }

    private static func adaptiveNS(
        light: (CGFloat, CGFloat, CGFloat, CGFloat),
        dark: (CGFloat, CGFloat, CGFloat, CGFloat)
    ) -> NSColor {
        NSColor(name: nil) { appearance in
            let c = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: c.3)
        }
    }

    static var chassis: Color { adaptive(light: (0.910, 0.910, 0.898, 1), dark: (0.133, 0.133, 0.129, 1)) }
    static var chassisTop: Color { adaptive(light: (0.925, 0.925, 0.914, 1), dark: (0.149, 0.149, 0.145, 1)) }
    static var nsChassis: NSColor { adaptiveNS(light: (0.910, 0.910, 0.898, 1), dark: (0.133, 0.133, 0.129, 1)) }

    static var chamber: Color { adaptive(light: (0.937, 0.937, 0.929, 1), dark: (0.153, 0.153, 0.149, 1)) }
    static var chamberBottom: Color { adaptive(light: (0.922, 0.922, 0.910, 1), dark: (0.137, 0.137, 0.133, 1)) }
    static var card: Color { adaptive(light: (0.965, 0.965, 0.957, 1), dark: (0.184, 0.184, 0.176, 1)) }
    static var recess: Color { adaptive(light: (0.878, 0.878, 0.867, 1), dark: (0.114, 0.114, 0.110, 1)) }
    static var keycap: Color { adaptive(light: (0.925, 0.925, 0.914, 1), dark: (0.200, 0.200, 0.192, 1)) }
    static var keycapHover: Color { adaptive(light: (0.890, 0.890, 0.875, 1), dark: (0.235, 0.235, 0.224, 1)) }

    static var ink: Color { adaptive(light: (0.122, 0.125, 0.118, 1), dark: (0.925, 0.925, 0.910, 1)) }
    static var inkSoft: Color { adaptive(light: (0.282, 0.286, 0.271, 1), dark: (0.792, 0.792, 0.769, 1)) }
    static var inkMuted: Color { adaptive(light: (0.431, 0.435, 0.420, 1), dark: (0.588, 0.588, 0.565, 1)) }
    static var hairline: Color { adaptive(light: (0.122, 0.125, 0.118, 0.10), dark: (0.925, 0.925, 0.910, 0.09)) }
    static var hairlineStrong: Color { adaptive(light: (0.122, 0.125, 0.118, 0.19), dark: (0.925, 0.925, 0.910, 0.17)) }

    static var rayVermilion: Color { adaptive(light: (0.839, 0.267, 0.235, 1), dark: (0.894, 0.345, 0.314, 1)) }
    static var rayVermilionPressed: Color { adaptive(light: (0.720, 0.200, 0.175, 1), dark: (0.765, 0.255, 0.225, 1)) }
    static var rayAmber: Color { adaptive(light: (0.824, 0.620, 0.220, 1), dark: (0.886, 0.690, 0.290, 1)) }
    static var plasmaMint: Color { adaptive(light: (0.310, 0.635, 0.455, 1), dark: (0.447, 0.784, 0.600, 1)) }

    static var chassisGradient: LinearGradient {
        LinearGradient(colors: [chassisTop, chassis], startPoint: .top, endPoint: .bottom)
    }
    static var chamberGradient: LinearGradient {
        LinearGradient(colors: [chamber, chamberBottom], startPoint: .top, endPoint: .bottom)
    }

    // MARK: - Sistema de Grelha DIN A6 (340 × 480 pt · 4 colunas C1–C4 · múltiplos de 20 pt)
    static let gridUnit: CGFloat = 20
    static let colWidth: CGFloat = 60
    static let gutter: CGFloat = 20
    static let margin: CGFloat = 20
    static let columnCount: Int = 4
    static let contentWidth: CGFloat = 300
    static let twoColWidth: CGFloat = 140

    static let windowWidth: CGFloat = 340
    static let windowHeight: CGFloat = 480
}

@Observable
@MainActor
final class AMGridDebug {
    static let shared = AMGridDebug()
    var isVisible: Bool = false
}

/// Overlay de desenvolvimento (Menu Dev › Mostrar Grelha · ⌥⌘G).
struct AMDebugGridOverlay: View {
    private var debug = AMGridDebug.shared

    var body: some View {
        if debug.isVisible {
            GeometryReader { geo in
                let col = AMTheme.colWidth
                let gap = AMTheme.gutter
                let step = col + gap
                let pad = AMTheme.margin
                let rows = Int(geo.size.height / AMTheme.gridUnit)

                ZStack(alignment: .topLeading) {
                    ForEach(1..<rows, id: \.self) { r in
                        let y = CGFloat(r) * AMTheme.gridUnit
                        Rectangle()
                            .fill(Color.red.opacity(r % 2 == 0 ? 0.14 : 0.07))
                            .frame(width: geo.size.width, height: 0.5)
                            .offset(y: y)
                    }

                    ForEach(0..<AMTheme.columnCount, id: \.self) { i in
                        let x = pad + CGFloat(i) * step
                        let pos = Int(x + col)

                        Rectangle()
                            .fill(Color.blue.opacity(0.065))
                            .frame(width: col, height: geo.size.height)
                            .offset(x: x)

                        Rectangle()
                            .fill(Color.red.opacity(0.28))
                            .frame(width: 0.5, height: geo.size.height)
                            .offset(x: x)

                        Rectangle()
                            .fill(Color.red.opacity(0.16))
                            .frame(width: 0.5, height: geo.size.height)
                            .offset(x: x + col)

                        Text(verbatim: "C\(i + 1)·\(pos)")
                            .font(.system(size: 8, weight: .semibold, design: .monospaced))
                            .foregroundColor(Color.red.opacity(0.65))
                            .offset(x: x + 2, y: 2)
                    }

                    Text(verbatim: "DIN A6 · 340×480 · 4 cols (60/20)")
                        .font(.system(size: 8, weight: .semibold, design: .monospaced))
                        .foregroundColor(Color.red.opacity(0.75))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.65))
                        .offset(x: pad, y: geo.size.height - 16)
                }
            }
            .allowsHitTesting(false)
        }
    }
}

enum AMGrainCache {
    static let tile256: NSImage = {
        let size = 256
        var pixels = [UInt8](repeating: 128, count: size * size)
        var seed: UInt32 = 19740913
        @inline(__always) func nextRand() -> UInt32 {
            seed = seed &* 1664525 &+ 1013904223
            return seed >> 16
        }
        for i in 0..<pixels.count {
            let sum = Int(nextRand() & 0xFF) + Int(nextRand() & 0xFF) + Int(nextRand() & 0xFF)
            pixels[i] = UInt8(sum / 3)
        }
        let colorSpace = CGColorSpaceCreateDeviceGray()
        return pixels.withUnsafeMutableBytes { buf -> NSImage in
            guard let base = buf.baseAddress,
                  let ctx = CGContext(
                    data: base, width: size, height: size,
                    bitsPerComponent: 8, bytesPerRow: size,
                    space: colorSpace, bitmapInfo: CGImageAlphaInfo.none.rawValue
                  ),
                  let cg = ctx.makeImage() else {
                return NSImage(size: NSSize(width: size, height: size))
            }
            return NSImage(cgImage: cg, size: NSSize(width: size, height: size))
        }
    }()
}

struct AMMatteGrainOverlay: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Rectangle()
            .fill(ImagePaint(image: Image(nsImage: AMGrainCache.tile256), scale: 0.5))
            .opacity(colorScheme == .dark ? 0.028 : 0.022)
            .blendMode(colorScheme == .dark ? .screen : .multiply)
            .allowsHitTesting(false)
            .ignoresSafeArea()
    }
}

struct AMKeycapButtonStyle: ButtonStyle {
    var isActive: Bool = false
    var isCompact: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        BodyView(configuration: configuration, isActive: isActive, isCompact: isCompact)
    }

    private struct BodyView: View {
        let configuration: Configuration
        let isActive: Bool
        let isCompact: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovered = false

        var body: some View {
            let bg: Color = {
                if isActive { return AMTheme.ink }
                if configuration.isPressed { return AMTheme.recess }
                if isHovered && isEnabled { return AMTheme.keycapHover }
                return AMTheme.keycap
            }()
            let fg: Color = isActive ? AMTheme.card : (isHovered && isEnabled ? AMTheme.ink : AMTheme.inkSoft)

            configuration.label
                .font(.system(size: isCompact ? 10 : 11, weight: .medium))
                .foregroundColor(fg)
                .padding(.horizontal, isCompact ? 7 : 10)
                .frame(height: isCompact ? 24 : 28)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(bg))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(isActive ? AMTheme.ink : AMTheme.hairlineStrong, lineWidth: 1)
                )
                .opacity(isEnabled ? 1.0 : 0.42)
                .offset(y: configuration.isPressed ? 0.5 : 0)
                .onHover { isHovered = $0 }
        }
    }
}

struct AMZapTriggerButtonStyle: ButtonStyle {
    /// DESCARREGADA: the chamber is spent; the trigger still answers (dry fire) but no longer looks live.
    var isSpent: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        BodyView(configuration: configuration, isSpent: isSpent)
    }

    private struct BodyView: View {
        let configuration: Configuration
        let isSpent: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovered = false

        var body: some View {
            let isLive = isEnabled && !isSpent
            configuration.label
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .tracking(1.0)
                .foregroundColor(isLive ? Color(red: 0.965, green: 0.965, blue: 0.957) : AMTheme.inkMuted)
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(
                            !isLive
                                ? AMTheme.recess
                                : (configuration.isPressed ? AMTheme.rayVermilionPressed : AMTheme.rayVermilion)
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(
                            isLive ? Color.black.opacity(0.24) : AMTheme.hairlineStrong,
                            lineWidth: 1
                        )
                )
                .scaleEffect(configuration.isPressed ? 0.97 : (isHovered && isLive ? 1.015 : 1.0))
                .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
                .animation(.easeOut(duration: 0.12), value: isHovered)
                .onHover { isHovered = $0 }
        }
    }
}
