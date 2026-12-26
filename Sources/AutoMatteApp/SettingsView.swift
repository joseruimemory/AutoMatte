import AppKit
import AutoMatteCore
import SwiftUI

struct SettingsView: View {
    @AppStorage(Keys.area) private var area = 0.42
    @AppStorage(Keys.size) private var size = 2048
    @AppStorage(Keys.layout) private var layout = MatteOptions.Layout.trimmed.rawValue
    @AppStorage(Keys.margin) private var margin = 0.04
    @AppStorage(Keys.bgTolerance) private var bgTolerance = 8.0
    @AppStorage(Keys.shadowTolerance) private var shadowTolerance = 45.0
    @AppStorage(Keys.centroid) private var centroid = false
    @AppStorage(Keys.formats) private var formats = "png"
    @AppStorage(Keys.flatten) private var flatten = "FFFFFF"
    @AppStorage(Keys.pageColor) private var pageColor = "DAE8F0"

    private var square: Bool { layout == MatteOptions.Layout.square.rawValue }

    var body: some View {
        Form {
            Section("Output") {
                ForEach(OutputFormat.available) { f in
                    Toggle(isOn: binding(for: f)) {
                        Text(label(f))
                    }
                }
                ColorPicker("JPEG background", selection: Binding(
                    get: { Hex.color(flatten) },
                    set: {
                        let next = Hex.string($0)
                        guard next != flatten else { return }
                        flatten = next
                        Store.shared.reencodeSelectedFormats()
                    }
                ), supportsOpacity: false)
            }
            Section("Size") {
                Picker("Shape", selection: $layout) {
                    Text("Cut to the object").tag(MatteOptions.Layout.trimmed.rawValue)
                    Text("Square canvas").tag(MatteOptions.Layout.square.rawValue)
                }
                Picker(selection: $size) {
                    ForEach([1024, 1600, 2048, 3000], id: \.self) { Text("\($0) px").tag($0) }
                } label: {
                    square ? Text("Canvas") : Text("Longest side, at most")
                }
                Group {
                LabeledContent("Object area") {
                    HStack {
                        Slider(value: $area, in: 0.2...0.7, step: 0.01)
                        Text("\(Int((area * 100).rounded())) %").monospacedDigit().frame(width: 44, alignment: .trailing)
                    }
                }
                LabeledContent("Minimum margin") {
                    HStack {
                        Slider(value: $margin, in: 0...0.15, step: 0.01)
                        Text("\(Int((margin * 100).rounded())) %").monospacedDigit().frame(width: 44, alignment: .trailing)
                    }
                }
                Picker("Centre on", selection: $centroid) {
                    Text("Bounding box").tag(false)
                    Text("Visual centre").tag(true)
                }
                }
                // Area, margin and centring only mean something on the square canvas.
                .disabled(!square)
            }
            Section("Cut-out") {
                LabeledContent("Background tolerance") {
                    HStack {
                        Slider(value: $bgTolerance, in: 2...30, step: 1)
                        Text(bgTolerance == 8.0 ? "Auto" : "\(Int(bgTolerance))").monospacedDigit().frame(width: 44, alignment: .trailing)
                    }
                }
                LabeledContent("Shadow tolerance") {
                    HStack {
                        Slider(value: $shadowTolerance, in: 0...80, step: 1)
                        Text("\(Int(shadowTolerance))").monospacedDigit().frame(width: 44, alignment: .trailing)
                    }
                }
            }
            Section("Preview") {
                ColorPicker("Page colour", selection: Binding(get: { Hex.color(pageColor) }, set: { pageColor = Hex.string($0) }),
                            supportsOpacity: false)
            }
            Section {
                Button("Restore defaults") {
                    AppSettings.reset(in: Store.shared.defaults)
                    Store.shared.reencodeSelectedFormats()
                    Store.shared.markNeedsZap()
                }
            } footer: {
                Text("Saves beside the original (⌥-click Save for Save As…).").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: area) { _, _ in Store.shared.markNeedsZap() }
        .onChange(of: size) { _, _ in Store.shared.markNeedsZap() }
        .onChange(of: layout) { _, _ in Store.shared.markNeedsZap() }
        .onChange(of: margin) { _, _ in Store.shared.markNeedsZap() }
        .onChange(of: bgTolerance) { _, _ in Store.shared.markNeedsZap() }
        .onChange(of: shadowTolerance) { _, _ in Store.shared.markNeedsZap() }
        .onChange(of: centroid) { _, _ in Store.shared.markNeedsZap() }
    }

    private func label(_ f: OutputFormat) -> LocalizedStringKey {
        switch f {
        case .png: return "PNG, transparent"
        case .jpeg: return "JPEG, on a solid background"
        case .avif: return "AVIF, transparent"
        }
    }

    private func binding(for f: OutputFormat) -> Binding<Bool> {
        Binding(
            get: { formats.split(separator: ",").contains(Substring(f.rawValue)) },
            set: { on in
                var set = Set(formats.split(separator: ",").map(String.init))
                if on { set.insert(f.rawValue) } else if set.count > 1 { set.remove(f.rawValue) }
                let next = OutputFormat.available.map(\.rawValue).filter(set.contains).joined(separator: ",")
                guard next != formats else { return }
                formats = next
                AMRaySoundEngine.shared.playClick()
                Store.shared.reencodeSelectedFormats()
            })
    }
}
