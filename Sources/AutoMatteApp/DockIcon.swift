import AppKit

/// The Dock icon opens its aperture (green) while pictures are being cut out, and closes (red) when the queue is done.
@MainActor
enum DockIcon {
    static func show(working: Bool) {
        guard working else {
            NSApp.applicationIconImage = nil  // back to the bundle icon
            return
        }
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let name = dark ? "AppIconOpen_Dark" : "AppIconOpen_Light"
        guard let url = Bundle.main.url(forResource: name, withExtension: "png"), let image = NSImage(contentsOf: url) else { return }
        NSApp.applicationIconImage = image
    }
}
