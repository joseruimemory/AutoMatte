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
                .onAppear {
                    delegate.styleMainWindow()
                }
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Ray Gun in the Finder") { DesktopGun.shared.toggle() }
                    .keyboardShortcut("z", modifiers: [.command, .option])
                Button("Open…") { store.openFilePicker() }
                    .keyboardShortcut("o")
                Button("Save All") { store.saveAll() }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                    .disabled(!store.hasUnsaved)
                Button("Stop") { store.stop() }
                    .keyboardShortcut(".", modifiers: .command)
                    .disabled(!store.hasQueued)
                Button("Clear") { store.clear() }
                    .keyboardShortcut(.delete, modifiers: .command)
            }

            CommandGroup(after: .pasteboard) {
                Button("Paste Photo") { store.pasteFromClipboard() }
                    .keyboardShortcut("v", modifiers: .command)
            }

            CommandMenu("Dev") {
                Button(LocalizedStringKey(AMGridDebug.shared.isVisible ? "Hide Grid (DIN A6 · C1–C4)" : "Show Grid (DIN A6 · C1–C4)")) {
                    AMGridDebug.shared.isVisible.toggle()
                }
                .keyboardShortcut("g", modifiers: [.command, .option])
            }
        }
        Settings {
            SettingsView()
        }
        // The ray gun for the Finder lives here, so that it is at hand with the window closed.
        MenuBarExtra("AutoMatte", systemImage: "scope") {
            GunMenu()
        }
    }
}

extension Store {
    static let shared = Store()
}

/// The menu bar menu: the ray gun for the Finder, the window, and the way out.
struct GunMenu: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Ray Gun in the Finder") { DesktopGun.shared.takeUp() }
            .keyboardShortcut("z", modifiers: [.command, .option])
        Divider()
        Button("Show AutoMatte") {
            NSApp.activate(ignoringOtherApps: true)
            openWindow(id: "main")
        }
        Button("Quit AutoMatte") { NSApp.terminate(nil) }
    }
}

/// Files and folders dropped on the Dock icon or opened with "Open With"; the Dock icon while the app is open.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            DockIcon.showOpen()
            DesktopGun.shared.registerHotKey()
            styleMainWindow()
        }
    }

    @MainActor
    func styleMainWindow() {
        DispatchQueue.main.async {
            for win in NSApp.windows where !(win is NSPanel) && !(win is AimWindow) {
                win.backgroundColor = AMTheme.nsChassis
                win.titlebarAppearsTransparent = true
            }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in Store.shared.add(urls) }
    }

    // The ray gun stays in the menu bar with the window closed; «Quit AutoMatte» there, or ⌘Q, ends the app.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        try? FileManager.default.removeItem(at: Store.workRoot)
    }
}
