import AppKit
import AutoMatteCore
import SwiftUI
import UniformTypeIdentifiers

@main
struct AutoMatteApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var store = Store.shared
    @State private var spaceMonitor: Any?

    init() {
        AppSettings.register()
    }

    var body: some Scene {
        Window("AutoMatte", id: "main") {
            MainView()
                .environmentObject(store)
                .onAppear {
                    delegate.styleMainWindow()
                    if spaceMonitor == nil {
                        spaceMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak store] event in
                            guard let store,
                                  event.keyCode == 49,
                                  event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
                                  !DesktopGun.shared.aiming,
                                  !(NSApp.keyWindow?.firstResponder is NSTextView),
                                  store.selected?.isDone == true else {
                                return event
                            }
                            store.togglePeekOriginal()
                            return nil
                        }
                    }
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
                Divider()
                Button("Save") { store.saveCurrent() }
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(!(store.selected?.isDone ?? false))
                Button("Save As…") { store.saveCurrentAs() }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                    .disabled(!(store.selected?.isDone ?? false))
                if store.items.count > 1 {
                    Button("Save All") { store.saveAll() }
                        .disabled(!store.hasUnsaved)
                }
                Divider()
                Button("Stop") { store.stop() }
                    .keyboardShortcut(".", modifiers: .command)
                    .disabled(!store.hasQueued)
                Button("Clear") { store.clear() }
                    .keyboardShortcut(.delete, modifiers: .command)
                    .disabled(store.items.isEmpty)
            }

            CommandGroup(replacing: .undoRedo) {
                Button(store.undoMenuTitle) {
                    if let tv = NSApp.keyWindow?.firstResponder as? NSTextView, tv.isEditable {
                        NSApp.sendAction(Selector(("undo:")), to: nil, from: nil)
                    } else if !DesktopGun.shared.aiming,
                              let win = NSApp.keyWindow,
                              win.attachedSheet == nil,
                              !(win is NSPanel),
                              (win.identifier?.rawValue.contains("main") == true || win.title == "AutoMatte"),
                              store.canUndoSelected {
                        store.undoSelected()
                    }
                }
                .keyboardShortcut("z", modifiers: .command)

                Button(store.redoMenuTitle) {
                    if let tv = NSApp.keyWindow?.firstResponder as? NSTextView, tv.isEditable {
                        NSApp.sendAction(Selector(("redo:")), to: nil, from: nil)
                    } else if !DesktopGun.shared.aiming,
                              let win = NSApp.keyWindow,
                              win.attachedSheet == nil,
                              !(win is NSPanel),
                              (win.identifier?.rawValue.contains("main") == true || win.title == "AutoMatte"),
                              store.canRedoSelected {
                        store.redoSelected()
                    }
                }
                .keyboardShortcut("z", modifiers: [.command, .shift])
            }

            CommandGroup(replacing: .pasteboard) {
                Button("Cut") {
                    NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: nil)
                }
                .keyboardShortcut("x", modifiers: .command)

                Button("Copy Image") {
                    if let tv = NSApp.keyWindow?.firstResponder as? NSTextView {
                        tv.copy(nil)
                    } else if store.selected?.isDone == true {
                        store.copyCurrentToClipboard()
                    }
                }
                .keyboardShortcut("c", modifiers: .command)

                Button("Paste Photo") {
                    if let tv = NSApp.keyWindow?.firstResponder as? NSTextView {
                        tv.paste(nil)
                    } else {
                        store.pasteFromClipboard()
                    }
                }
                .keyboardShortcut("v", modifiers: .command)

                Button("Select All") {
                    NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
                }
                .keyboardShortcut("a", modifiers: .command)
            }

            CommandMenu("Chamber") {
                Button(LocalizedStringKey(store.peekingOriginal ? "Show Cut-Out" : "Show Original")) {
                    store.togglePeekOriginal()
                }
                .disabled(!(store.selected?.isDone ?? false))
            }

            #if DEBUG
            CommandMenu("Dev") {
                Button(LocalizedStringKey(AMGridDebug.shared.isVisible ? "Hide Grid (DIN A6 · C1–C4)" : "Show Grid (DIN A6 · C1–C4)")) {
                    AMGridDebug.shared.isVisible.toggle()
                }
                .keyboardShortcut("g", modifiers: [.command, .option])
            }
            #endif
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
    @ObservedObject private var gun = DesktopGun.shared

    var body: some View {
        Button(LocalizedStringKey(gun.aiming ? "Put Down Ray Gun" : "Ray Gun in the Finder")) {
            DesktopGun.shared.toggle()
        }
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
            for win in NSApp.windows where !(win is NSPanel) && !(win is AimWindow) && win.canBecomeMain {
                let isMain = win.identifier?.rawValue.contains("main") == true || win.title == "AutoMatte"
                guard isMain else { continue }
                win.titlebarAppearsTransparent = true
                win.titleVisibility = .hidden
                win.styleMask.remove(.fullSizeContentView)
                win.backgroundColor = AMTheme.nsChassis
                win.isMovableByWindowBackground = true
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
