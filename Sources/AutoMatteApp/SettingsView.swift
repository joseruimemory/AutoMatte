import AppKit
import AutoMatteCore
import SwiftUI

struct SettingsView: View {
    @AppStorage(Keys.area) private var area = 0.42
    @AppStorage(Keys.size) private var size = 2048
    @AppStorage(Keys.margin) private var margin = 0.04
    @AppStorage(Keys.bgTolerance) private var bgTolerance = 8.0
    @AppStorage(Keys.shadowTolerance) private var shadowTolerance = 40.0
    @AppStorage(Keys.centroid) private var centroid = false
    @AppStorage(Keys.formats) private var formats = "jpeg"
    @AppStorage(Keys.flatten) private var flatten = "FFFFFF"
    @AppStorage(Keys.folder) private var folder = AppSettings.defaultFolder.path
    @AppStorage(Keys.autoSave) private var autoSave = true
    @AppStorage(Keys.pageColor) private var pageColor = "DAE8F0"

    var body: some View {
        Form {
            Section("Output") {
                ForEach(OutputFormat.available) { f in
                    Toggle(isOn: binding(for: f)) {
                        Text(label(f))
                    }
                }
                ColorPicker("JPEG background", selection: Binding(get: { Hex.color(flatten) }, set: { flatten = Hex.string($0) }),
                            supportsOpacity: false)
                LabeledContent("Folder") {
                    HStack {
                        Text((folder as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle)
                        Button("Choose…") { chooseFolder() }
                    }
                }
                Toggle("Save automatically when the file name starts with a SKU", isOn: $autoSave)
            }
            Section("Size") {
                LabeledContent("Object area") {
                    HStack {
                        Slider(value: $area, in: 0.2...0.7, step: 0.01)
                        Text("\(Int((area * 100).rounded())) %").monospacedDigit().frame(width: 44, alignment: .trailing)
                    }
                }
                Picker("Canvas", selection: $size) {
                    ForEach([1024, 1600, 2048, 3000], id: \.self) { Text("\($0) px").tag($0) }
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
            Section("Cut-out") {
                LabeledContent("Background tolerance") {
                    HStack {
                        Slider(value: $bgTolerance, in: 2...30, step: 1)
                        Text("\(Int(bgTolerance))").monospacedDigit().frame(width: 44, alignment: .trailing)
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
                Button("Restore defaults") { AppSettings.reset() }
            } footer: {
                Text("Changes apply to the next image you drop.").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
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
                formats = OutputFormat.allCases.map(\.rawValue).filter(set.contains).joined(separator: ",")
            })
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath: folder)
        if panel.runModal() == .OK, let url = panel.url { folder = url.path }
    }
}
