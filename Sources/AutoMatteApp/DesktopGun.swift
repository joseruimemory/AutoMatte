import AppKit
import ApplicationServices
import Carbon.HIToolbox
import SwiftUI
import UniformTypeIdentifiers
import os

/// The ray gun out of the window, as AppZapper's (Rui, 12-Dec-2026: «Uma pistola de raios que apontava para uma imagem
/// no desktop e retirava-lhe o fundo»): ⌥⌘Z, or the menu bar, puts the gun in the pointer over every screen; a click on
/// a picture on the Desktop or in a Finder window takes its background away, and the PNG lands beside it. Esc puts
/// the gun down. Knowing which file is under the gun takes the Accessibility permission, which macOS asks for once.
@MainActor
final class DesktopGun: ObservableObject {
    static let shared = DesktopGun()
    @Published private(set) var aiming = false
    private var windows: [AimWindow] = []
    private var hotKey: EventHotKeyRef?
    private var keyMonitors: [Any] = []
    /// A shot being worked out: the gun is out of the way of the hit test until it comes back.
    private var firing = false
    /// Each take-up and put-down is a new gun: a shot from the old one does not touch the new one.
    private var generation = 0
    private var alertOpen = false
    private var askedSystem = false
    static let log = Logger(subsystem: "io.github.joseruimemory.AutoMatte", category: "pistola")

    /// ⌥⌘Z from anywhere: a Carbon hot key, which needs no permission.
    func registerHotKey() {
        guard hotKey == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            Task { @MainActor in DesktopGun.shared.toggle() }
            return noErr
        }, 1, &spec, nil, nil)
        let id = EventHotKeyID(signature: OSType(0x414D_5447), id: 1)   // 'AMTG'
        let status = RegisterEventHotKey(UInt32(kVK_ANSI_Z), UInt32(cmdKey | optionKey), id, GetApplicationEventTarget(), 0, &hotKey)
        Self.log.notice("atalho ⌥⌘Z registado: \(status == noErr ? "sim" : "não, erro \(status)", privacy: .public)")
    }

    func toggle() { aiming ? putDown() : takeUp() }

    func takeUp() {
        guard !aiming else { return }
        // Without the permission the gun cannot tell which file is under it: say so, and open the page that gives it.
        guard AXIsProcessTrusted() else {
            Self.log.error("pistola: sem a autorização de Acessibilidade")
            // The first time, macOS's own request (it also puts AutoMatte in the list); after that, ours, which says
            // what is missing and opens the page.
            if !askedSystem {
                askedSystem = true
                let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
                return
            }
            guard !alertOpen else { return }
            alertOpen = true
            defer { alertOpen = false }
            NSApp.activate()
            let alert = NSAlert()
            alert.messageText = NSLocalizedString("The ray gun needs Accessibility", comment: "")
            alert.informativeText = NSLocalizedString("To know which picture is under the gun, AutoMatte needs the Accessibility permission. Turn AutoMatte on in System Settings › Privacy & Security › Accessibility, then press ⌥⌘Z again.", comment: "")
            alert.addButton(withTitle: NSLocalizedString("Open System Settings", comment: ""))
            alert.addButton(withTitle: NSLocalizedString("Cancel", comment: ""))
            if alert.runModal() == .alertFirstButtonReturn,
               let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
            return
        }
        NSApp.activate()
        generation += 1
        windows = NSScreen.screens.map { screen in
            let w = AimWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.level = .screenSaver
            w.isOpaque = false
            // Almost clear: a fully clear window lets the clicks through to the Finder.
            w.backgroundColor = NSColor.black.withAlphaComponent(0.01)
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            w.acceptsMouseMovedEvents = true
            w.isReleasedWhenClosed = false
            w.contentView = AimView(frame: NSRect(origin: .zero, size: screen.frame.size))
            w.orderFrontRegardless()
            return w
        }
        windows.first(where: { $0.frame.contains(NSEvent.mouseLocation) })?.makeKey()
        // Esc puts it down, whichever app has the keyboard (a global monitor, which the Accessibility permission allows).
        let esc: (NSEvent) -> Void = { e in
            if e.keyCode == UInt16(kVK_Escape) { Task { @MainActor in DesktopGun.shared.putDown() } }
        }
        keyMonitors = [NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: esc) as Any,
                       NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in esc(e); return e } as Any]
        aiming = true
        Self.log.notice("pistola armada em \(self.windows.count) ecrã(s)")
    }

    func putDown() {
        generation += 1
        keyMonitors.forEach { NSEvent.removeMonitor($0) }
        keyMonitors = []
        windows.forEach { $0.orderOut(nil) }
        windows = []
        aiming = false
        firing = false
        Self.log.notice("pistola pousada")
    }

    /// A shot. The gun steps aside for the hit test (and so does an AutoMatte window over the picture), and comes back:
    /// it stays in hand until Esc, a right click or ⌥⌘Z.
    func fire(at point: NSPoint) {
        guard aiming, !firing else { return }
        firing = true
        // Accessibility counts from the top left of the main screen; AppKit from the bottom left.
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let target = CGPoint(x: point.x, y: top - point.y)
        let gen = generation
        windows.forEach { $0.orderOut(nil) }
        // Only AutoMatte's own windows (not the menu bar's, not the ring of the last shot).
        let covering = NSApp.windows.filter { w in
            !(w is AimWindow) && w.canBecomeMain && !w.ignoresMouseEvents && w.isVisible && w.frame.contains(point)
        }
        covering.forEach { $0.orderOut(nil) }
        Self.log.notice("tiro em \(Int(point.x), privacy: .public), \(Int(point.y), privacy: .public)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            let (url, why) = Self.picture(at: target)
            covering.forEach { $0.orderFront(nil) }
            if let url {
                Self.log.notice("acertou: \(url.lastPathComponent, privacy: .public)")
                Flash.show(at: point, hit: true)
                Self.play("Pop")
                Store.shared.zap(url)
            } else {
                Self.log.notice("falhou: \(why, privacy: .public)")
                Flash.show(at: point, hit: false)
                Self.play("Basso")
            }
            guard self.aiming, gen == self.generation else { return }
            self.windows.forEach { $0.orderFrontRegardless() }
            self.windows.first(where: { $0.frame.contains(point) })?.makeKey()
            (self.windows.first { $0.frame.contains(point) }?.contentView as? AimView)?
                .tell(url.map { String(format: NSLocalizedString("Cut: %@", comment: ""), $0.lastPathComponent) } ?? why)
            self.firing = false
        }
    }

    /// The sounds stay alive while they play.
    private static var sounds: [String: NSSound] = [:]
    private static func play(_ name: String) {
        let sound = sounds[name] ?? NSSound(named: NSSound.Name(name))
        sounds[name] = sound
        sound?.stop()
        sound?.play()
    }

    // MARK: Which file is under the gun

    /// The picture file under a point of the screen, if it is the Finder's.
    static func picture(at point: CGPoint) -> (URL?, String) {
        var hit: AXUIElement?
        let status = AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &hit)
        guard status == .success, var element = hit else {
            log.error("hit test falhou: \(status.rawValue)")
            return (nil, NSLocalizedString("Nothing under the gun (Accessibility did not answer).", comment: ""))
        }
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        let app = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "?"
        log.notice("debaixo da mira: \(app, privacy: .public), \(string(element, kAXRoleAttribute) ?? "?", privacy: .public), «\(string(element, kAXTitleAttribute) ?? string(element, kAXValueAttribute) ?? "", privacy: .public)»")
        guard app == "com.apple.finder" else {
            return (nil, NSLocalizedString("That is not a picture in the Finder.", comment: ""))
        }
        // The icon, its label or the group around them: whichever says which file it is.
        var title: String?
        for _ in 0..<4 {
            if let url = urlAttribute(element, kAXURLAttribute) ?? urlAttribute(element, kAXDocumentAttribute),
               url.isFileURL, isPicture(url) { return (url, "") }
            if title == nil {
                title = [string(element, kAXTitleAttribute), string(element, kAXValueAttribute)]
                    .compactMap { $0 }.first { !$0.isEmpty }
            }
            guard let parent = parentOf(element) else { break }
            element = parent
        }
        // Only a name: look for it in the folder of the Finder window it is in, or on the Desktop.
        let notAPicture = NSLocalizedString("That is not a picture in the Finder.", comment: "")
        guard let title, !title.isEmpty else { return (nil, notAPicture) }
        let folder = folderOfWindow(around: hit!) ?? FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let match = names.first { $0 == title } ?? names.first { FileManager.default.displayName(atPath: folder.appendingPathComponent($0).path) == title }
        guard let match else {
            log.notice("«\(title, privacy: .public)» não está em \(folder.path, privacy: .public)")
            return (nil, notAPicture)
        }
        let url = folder.appendingPathComponent(match)
        return isPicture(url) ? (url, "") : (nil, notAPicture)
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
final class AimWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

/// The gun over the whole screen: a red sight that follows the pointer (drawn here, so it shows whichever app has the
/// keyboard), a line at the top that says what to do, and what the last shot did.
final class AimView: NSView {
    private var aim: NSPoint?
    private var message: String?
    private var clearMessage: DispatchWorkItem?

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

    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseMoved, .cursorUpdate, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: Self.cursor) }
    override func cursorUpdate(with event: NSEvent) { Self.cursor.set() }
    override func viewDidMoveToWindow() {
        guard let window else { return }
        window.makeFirstResponder(self)
        // The sight shows at once where the pointer is, without waiting for it to move.
        aim = convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
        needsDisplay = true
    }
    override func mouseMoved(with event: NSEvent) {
        aim = convert(event.locationInWindow, from: nil)
        Self.cursor.set()
        needsDisplay = true
    }
    override func mouseDown(with event: NSEvent) { DesktopGun.shared.fire(at: NSEvent.mouseLocation) }
    override func rightMouseDown(with event: NSEvent) { DesktopGun.shared.putDown() }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == UInt16(kVK_Escape) { DesktopGun.shared.putDown() } else { super.keyDown(with: event) }
    }

    /// What the last shot did, for two seconds, in place of the instructions.
    func tell(_ text: String) {
        message = text
        needsDisplay = true
        clearMessage?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.message = nil
            self?.needsDisplay = true
        }
        clearMessage = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }

    override func draw(_ dirtyRect: NSRect) {
        // The line at the top of the screen.
        let text = message ?? NSLocalizedString("Ray gun: click a picture in the Finder · Esc to put it down", comment: "")
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 15, weight: .semibold),
                                                         .foregroundColor: NSColor.white]
        let size = (text as NSString).size(withAttributes: attributes)
        let banner = NSRect(x: bounds.midX - size.width / 2 - 18, y: bounds.maxY - size.height - 56,
                            width: size.width + 36, height: size.height + 16)
        NSColor.systemRed.withAlphaComponent(0.85).setFill()
        NSBezierPath(roundedRect: banner, xRadius: banner.height / 2, yRadius: banner.height / 2).fill()
        (text as NSString).draw(at: NSPoint(x: banner.minX + 18, y: banner.minY + 8), withAttributes: attributes)
        // The sight.
        guard let p = aim else { return }
        NSColor.systemRed.setStroke()
        let ring = NSBezierPath(ovalIn: NSRect(x: p.x - 22, y: p.y - 22, width: 44, height: 44))
        ring.lineWidth = 2.5
        ring.stroke()
        let cross = NSBezierPath()
        for (a, b) in [((-32.0, 0.0), (-10.0, 0.0)), ((10.0, 0.0), (32.0, 0.0)), ((0.0, -32.0), (0.0, -10.0)), ((0.0, 10.0), (0.0, 32.0))] {
            cross.move(to: NSPoint(x: p.x + a.0, y: p.y + a.1))
            cross.line(to: NSPoint(x: p.x + b.0, y: p.y + b.1))
        }
        cross.lineWidth = 2
        cross.stroke()
    }
}

/// Where the shot landed: a red ring that opens and fades on a hit, a grey one on a miss.
private enum Flash {
    static func show(at point: NSPoint, hit: Bool) {
        let side: CGFloat = 160
        let w = NSWindow(contentRect: NSRect(x: point.x - side / 2, y: point.y - side / 2, width: side, height: side),
                         styleMask: .borderless, backing: .buffered, defer: false)
        w.level = .screenSaver
        w.isOpaque = false
        w.backgroundColor = .clear
        w.ignoresMouseEvents = true
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: Ring(color: hit ? .red : .gray))
        w.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { w.orderOut(nil) }
    }

    struct Ring: View {
        let color: Color
        @State private var open = false
        var body: some View {
            Circle()
                .strokeBorder(color, lineWidth: open ? 1 : 12)
                .scaleEffect(open ? 1 : 0.15)
                .opacity(open ? 0 : 1)
                .onAppear { withAnimation(.easeOut(duration: 0.5)) { open = true } }
        }
    }
}
