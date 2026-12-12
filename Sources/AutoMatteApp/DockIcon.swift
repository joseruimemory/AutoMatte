import AppKit

/// Neon's icon has two states: the closed aperture (red) is the bundle icon, seen while the app is not running;
/// the open aperture (green) is shown in the Dock for as long as the app is open. On quit, macOS goes back to the
/// bundle icon by itself.
@MainActor
enum DockIcon {
    private static var appearanceWatch: NSKeyValueObservation?

    static func showOpen() {
        apply()
        appearanceWatch = NSApp.observe(\.effectiveAppearance, options: [.new]) { _, _ in
            Task { @MainActor in apply() }
        }
    }

    private static func apply() {
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let name = dark ? "AppIconOpen_Dark" : "AppIconOpen_Light"
        guard let url = Bundle.main.url(forResource: name, withExtension: "png"), let image = NSImage(contentsOf: url) else { return }
        NSApp.applicationIconImage = image
    }
}
