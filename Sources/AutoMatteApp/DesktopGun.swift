import AppKit
import ApplicationServices
import Carbon.HIToolbox
import SwiftUI
import UniformTypeIdentifiers

/// The ray gun out of the window, as AppZapper's (Rui, 12-Dec-2026: «Uma pistola de raios que apontava para uma imagem
/// no desktop e retirava-lhe o fundo»): ⌥⌘Z, or the menu bar, puts the gun in the pointer over every screen; a click on
/// a picture on the Desktop or in a Finder window takes its background away, and the PNG lands beside it. Esc puts
/// the gun down. Knowing which file is under the gun takes the Accessibility permission, which macOS asks for once.
@MainActor
final class DesktopGun: ObservableObject {
    static let shared = DesktopGun()
    @Published private(set) var aiming = false
    private var windows: [NSWindow] = []
    private var hotKey: EventHotKeyRef?
    private var resign: NSObjectProtocol?

    /// ⌥⌘Z from anywhere: a Carbon hot key, which needs no permission.
    func registerHotKey() {
        guard hotKey == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            Task { @MainActor in DesktopGun.shared.toggle() }
            return noErr
        }, 1, &spec, nil, nil)
        let id = EventHotKeyID(signature: OSType(0x414D_5447), id: 1)   // 'AMTG'
        RegisterEventHotKey(UInt32(kVK_ANSI_Z), UInt32(cmdKey | optionKey), id, GetApplicationEventTarget(), 0, &hotKey)
    }

    func toggle() { aiming ? putDown() : takeUp() }

    func takeUp() {
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        guard AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary) else { return }   // macOS asks, once
        NSApp.activate(ignoringOtherApps: true)
        windows = NSScreen.screens.map { screen in
            let w = AimWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.level = .screenSaver
            w.isOpaque = false
            // Almost clear: a fully clear window lets the clicks through to the Finder.
            w.backgroundColor = NSColor.black.withAlphaComponent(0.01)
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            w.contentView = AimView(frame: NSRect(origin: .zero, size: screen.frame.size))
            w.makeKeyAndOrderFront(nil)
            return w
        }
        aiming = true
        // Away to another app (⌘Tab): the gun goes down, or the sight would stay over every screen.
        resign = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification,
                                                        object: nil, queue: .main) { _ in
            Task { @MainActor in DesktopGun.shared.putDown() }
        }
    }

    func putDown() {
        if let resign { NotificationCenter.default.removeObserver(resign) }
        resign = nil
        windows.forEach { $0.orderOut(nil) }
        windows = []
        aiming = false
    }

    /// The shot: the gun goes down first, so that the hit test sees the Finder and not the gun's own window.
    func fire(at point: NSPoint) {
        putDown()
        // Accessibility counts from the top left of the main screen; AppKit from the bottom left.
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let target = CGPoint(x: point.x, y: top - point.y)
        // AutoMatte's own window over the picture would take the shot: it steps aside first.
        let covered = NSApp.windows.contains { $0.isVisible && $0.frame.contains(point) }
        if covered { NSApp.hide(nil) }
        DispatchQueue.main.asyncAfter(deadline: .now() + (covered ? 0.3 : 0.08)) {
            guard let url = Self.picture(at: target) else {
                NSSound.beep()
                return
            }
            Flash.show(at: point)
            NSSound(named: "Pop")?.play()
            Store.shared.zap(url)
        }
    }

    // MARK: Which file is under the gun

    /// The picture file under a point of the screen, if it is the Finder's.
    static func picture(at point: CGPoint) -> URL? {
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &hit) == .success,
              var element = hit else { return nil }
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        guard NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.apple.finder" else { return nil }
        // The icon, its label or the group around them: whichever says which file it is.
        var title: String?
        for _ in 0..<4 {
            if let url = urlAttribute(element, kAXURLAttribute) ?? urlAttribute(element, kAXDocumentAttribute),
               url.isFileURL, isPicture(url) { return url }
            if title == nil {
                title = [string(element, kAXTitleAttribute), string(element, kAXValueAttribute)]
                    .compactMap { $0 }.first { !$0.isEmpty }
            }
            guard let parent = parentOf(element) else { break }
            element = parent
        }
        // Only a name: look for it in the folder of the Finder window it is in, or on the Desktop.
        guard let title, !title.isEmpty else { return nil }
        let folder = folderOfWindow(around: hit!) ?? FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let match = names.first { $0 == title } ?? names.first { FileManager.default.displayName(atPath: folder.appendingPathComponent($0).path) == title }
        guard let match else { return nil }
        let url = folder.appendingPathComponent(match)
        return isPicture(url) ? url : nil
    }

    private static func isPicture(_ url: URL) -> Bool {
        UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) ?? false
    }

    private static func folderOfWindow(around element: AXUIElement) -> URL? {
        var e: AXUIElement? = element
        for _ in 0..<12 {
            guard let current = e else { return nil }
            if string(current, kAXRoleAttribute) == (kAXWindowRole as String) {
                return urlAttribute(current, kAXDocumentAttribute)
            }
            e = parentOf(current)
        }
        return nil
    }

    private static func parentOf(_ element: AXUIElement) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXParentAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private static func urlAttribute(_ element: AXUIElement, _ attribute: String) -> URL? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success, let value else { return nil }
        if CFGetTypeID(value) == CFURLGetTypeID() { return (value as! CFURL) as URL }
        if let s = value as? String { return s.hasPrefix("file:") ? URL(string: s) : (s.hasPrefix("/") ? URL(fileURLWithPath: s) : nil) }
        return nil
    }
}

/// A borderless window that can take the keyboard (for Esc).
private final class AimWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

/// The sight over the whole screen.
private final class AimView: NSView {
    static let cursor: NSCursor = {
        let size = NSSize(width: 34, height: 34)
        let image = NSImage(size: size, flipped: false) { rect in
            let config = NSImage.SymbolConfiguration(pointSize: 26, weight: .semibold)
                .applying(.init(paletteColors: [.systemRed]))
            NSImage(systemSymbolName: "scope", accessibilityDescription: nil)?
                .withSymbolConfiguration(config)?
                .draw(in: rect.insetBy(dx: 2, dy: 2))
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: 17, y: 17))
    }()

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: Self.cursor) }
    override func viewDidMoveToWindow() { window?.makeFirstResponder(self) }
    override func mouseDown(with event: NSEvent) { DesktopGun.shared.fire(at: NSEvent.mouseLocation) }
    override func rightMouseDown(with event: NSEvent) { DesktopGun.shared.putDown() }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == UInt16(kVK_Escape) { DesktopGun.shared.putDown() } else { super.keyDown(with: event) }
    }
}

/// The ray hitting the picture: a ring that opens and fades where the shot landed.
private enum Flash {
    static func show(at point: NSPoint) {
        let side: CGFloat = 140
        let w = NSWindow(contentRect: NSRect(x: point.x - side / 2, y: point.y - side / 2, width: side, height: side),
                         styleMask: .borderless, backing: .buffered, defer: false)
        w.level = .screenSaver
        w.isOpaque = false
        w.backgroundColor = .clear
        w.ignoresMouseEvents = true
        w.contentView = NSHostingView(rootView: Ring())
        w.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { w.orderOut(nil) }
    }

    struct Ring: View {
        @State private var open = false
        var body: some View {
            Circle()
                .strokeBorder(Color.red, lineWidth: open ? 1 : 10)
                .scaleEffect(open ? 1 : 0.15)
                .opacity(open ? 0 : 1)
                .onAppear { withAnimation(.easeOut(duration: 0.45)) { open = true } }
        }
    }
}
