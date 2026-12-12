import AppKit
import AutoMatteCore
import SwiftUI
import UniformTypeIdentifiers

@main
struct AutoMatteApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var store = Store.shared

    init() {
        AppSettings.register()
    }

    var body: some Scene {
        Window("AutoMatte", id: "main") {
            MainView()
                .environmentObject(store)
        }
        .windowResizability(.contentMinSize)
        .defaultSize(width: 440, height: 540)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open…") { open() }.keyboardShortcut("o")
                Button("Save All") { store.saveAll() }.keyboardShortcut("s", modifiers: [.command, .shift])
                    .disabled(!store.hasUnsaved)
                Button("Stop") { store.stop() }.keyboardShortcut(".", modifiers: .command)
                    .disabled(!store.hasQueued)
                Button("Clear") { store.clear() }.keyboardShortcut(.delete, modifiers: .command)
            }
        }
        Settings {
            SettingsView()
        }
    }

    private func open() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.allowedContentTypes = [.image, .folder]
        if panel.runModal() == .OK { store.add(panel.urls) }
    }
}

extension Store {
    static let shared = Store()
}

/// Files and folders dropped on the Dock icon or opened with "Open With"; the Dock icon while the app is open.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated { DockIcon.showOpen() }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in Store.shared.add(urls) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        try? FileManager.default.removeItem(at: Store.workRoot)
    }
}
