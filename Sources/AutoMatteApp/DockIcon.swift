import AppKit

/// A private icon (Resources/Icons, kept out of the repository) can have an "open" state: when the bundle carries
/// AppIconOpen_Light.png and AppIconOpen_Dark.png, the Dock shows them for as long as the app is open, and on quit
/// macOS goes back to the bundle icon by itself. Without them, nothing changes.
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
