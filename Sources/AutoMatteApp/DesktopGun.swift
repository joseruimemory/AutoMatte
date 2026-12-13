import AppKit
import ApplicationServices
import AutoMatteCore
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
        Self.log.notice("atalho ⌥⌘Z registado: \(status == noErr ? "sim" : "não, erro \(status)", privacy: .public); acessibilidade: \(AXIsProcessTrusted() ? "sim" : "não", privacy: .public)")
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
        // The ray goes off with every shot, at once; a miss adds the system's Basso when the gun knows.
        Self.playRay()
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

    /// The shot's own sound (RaySound), made once.
    private static let ray: NSSound? = {
        let sound = NSSound(data: RaySound.wav())
        if sound == nil { log.error("o som do raio não se fez") }
        return sound
    }()
    private static func playRay() {
        ray?.stop()
        ray?.play()
    }

    // MARK: Which file is under the gun

    /// The roles that hold many items (a list, a column, a whole window): what they say is not about the item under
    /// the gun, so the search for its name stops below them.
    private static let containers: Set<String> = ["AXOutline", "AXList", "AXTable", "AXBrowser", "AXGrid",
                                                  "AXScrollArea", "AXSplitGroup", "AXWindow", "AXApplication"]
    private static let texts: Set<String> = ["AXTextField", "AXStaticText"]
    /// What a file can be drawn as, in any view: what the gun hits must be one of these to have its name read.
    private static let itemRoles: Set<String> = ["AXImage", "AXTextField", "AXStaticText", "AXCell", "AXRow", "AXGroup"]

    /// The picture file under a point of the screen, if it is the Finder's, in any of its four views (Rui, 13-Dec-2026:
    /// «a ray gun devia acertar nos 4 modos de visualizar no finder!»). An address the Finder gives is taken as it is.
    /// Otherwise the name: on the Desktop and in icons, the icon says it; in a list or in columns, it is the text
    /// beside the icon, in the same row; in a preview (the gallery's, the last column's), a text in the same group.
    /// A name is only read from an item in the window's content (never the title bar, the toolbar, the path bar or
    /// the sidebar), and only looked up in the one folder that view shows: the window's, or the Desktop outside any
    /// window. Never a guess: a row inside an opened subfolder, a name the columns to the left also show, or two
    /// pictures for one shot, is a miss; and a miss writes down what the Finder showed.
    static func picture(at point: CGPoint) -> (URL?, String) {
        let system = AXUIElementCreateSystemWide()
        // A Finder that does not answer does not hang the gun.
        AXUIElementSetMessagingTimeout(system, 0.5)
        var found: AXUIElement?
        let status = AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &found)
        guard status == .success, let hit = found else {
            log.error("hit test falhou: \(status.rawValue)")
            return (nil, NSLocalizedString("Nothing under the gun (Accessibility did not answer).", comment: ""))
        }
        AXUIElementSetMessagingTimeout(hit, 0.5)
        var pid: pid_t = 0
        AXUIElementGetPid(hit, &pid)
        let app = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "?"
        log.notice("debaixo da mira: \(app, privacy: .public), \(describe(hit), privacy: .public)")
        let notAPicture = NSLocalizedString("That is not a picture in the Finder.", comment: "")
        guard app == "com.apple.finder" else { return (nil, notAPicture) }
        let twoPictures = NSLocalizedString("More than one picture there: aim at the picture itself.", comment: "")

        // Where the hit is: from it up to its window, or up to the Finder itself on the Desktop. A chain that stops
        // anywhere else (the Finder did not answer) says nothing about where it is.
        var chain: [AXUIElement] = []
        var next: AXUIElement? = hit
        while let current = next, chain.count < 16 {
            chain.append(current)
            if string(current, kAXRoleAttribute) == "AXWindow" { break }
            next = parentOf(current)
        }
        let roles = chain.map { string($0, kAXRoleAttribute) ?? "" }
        let window = roles.last == "AXWindow" ? chain.last : nil
        let onDesktop = roles.last == "AXApplication"
        // The sidebar: by what it says it is, and by where it is (the first pane of the window's split, when there are two).
        var inSidebar = chain.contains { e in
            [kAXIdentifierAttribute as String, kAXDescriptionAttribute as String].contains { attribute in
                let s = string(e, attribute) ?? ""
                return s.localizedCaseInsensitiveContains("sidebar") || s.localizedCaseInsensitiveContains("barra lateral")
            }
        }
        if let split = roles.lastIndex(of: "AXSplitGroup"), split > 0,
           let panes = children(of: chain[split], upTo: 12)?.filter({ string($0, kAXRoleAttribute) != "AXSplitter" }),
           panes.count >= 2, CFEqual(panes[0], chain[split - 1]) {
            inSidebar = true
        }
        let inContent = onDesktop || (window != nil && roles.dropLast().contains("AXScrollArea"))
        let namesAllowed = inContent && !inSidebar && !roles.contains("AXToolbar") && itemRoles.contains(roles[0])
        // A list row inside an opened subfolder: its folder is not the window's. A list row that does not say its
        // level counts as one.
        var nested = false
        if let r = chain.prefix(4).firstIndex(where: { string($0, kAXRoleAttribute) == "AXRow" }),
           r + 1 < chain.count, string(chain[r + 1], kAXRoleAttribute) == "AXOutline" {
            nested = (number(chain[r], "AXDisclosureLevel") ?? 1) > 0
        }
        // The folder the view shows: the window's, when its title says the same (a search or Recents window shows
        // files from many folders, and its title says so); the Desktop's, on the Desktop.
        var folder: URL?
        if let window {
            if let url = urlAttribute(window, kAXDocumentAttribute), url.isFileURL {
                let f = url.resolvingSymlinksInPath()
                let title = string(window, kAXTitleAttribute) ?? ""
                if title == FileManager.default.displayName(atPath: f.path) || title == f.lastPathComponent {
                    folder = f
                } else {
                    log.notice("a janela «\(title, privacy: .public)» não é a pasta \(f.path, privacy: .public)")
                }
            }
        } else if onDesktop {
            folder = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0].resolvingSymlinksInPath()
        }
        // In columns, the columns to the left show the folders above the window's.
        var above: [URL] = []
        if roles.contains("AXBrowser"), var f = folder {
            while f.path != "/", above.count < 32 {
                f = f.deletingLastPathComponent()
                above.append(f)
            }
        }
        log.notice("pasta: \(folder?.path ?? "nenhuma", privacy: .public); nomes: \(namesAllowed ? (nested ? "subpasta" : "sim") : "não", privacy: .public); colunas acima: \(above.count, privacy: .public)")

        var listings: [URL: [String]] = [:]
        /// The files in `folder` the Finder shows under `name` (it hides the extension: «200957» is 200957.jpg).
        func files(named name: String, in folder: URL) -> [URL] {
            guard !name.isEmpty, !name.contains("/") else { return [] }
            let exact = folder.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: exact.path) { return [exact] }
            let names = listings[folder] ?? ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            listings[folder] = names
            return names.filter { ($0 as NSString).deletingPathExtension == name }
                .map { folder.appendingPathComponent($0) }
                .filter { FileManager.default.displayName(atPath: $0.path) == name }
        }

        // From the hit up, item by item: the icon, the row or group it is in, never the list around them.
        var element = hit
        for level in 0..<4 {
            if level > 0 && containers.contains(string(element, kAXRoleAttribute) ?? "") { break }
            var addresses = Set<URL>()
            var names: [String] = []
            // An address only from the hit and the items above it (never a child: it may be another file's).
            for attribute in [kAXURLAttribute as String, kAXDocumentAttribute as String] {
                if let url = urlAttribute(element, attribute), url.isFileURL, isPicture(url) {
                    addresses.insert(url.resolvingSymlinksInPath())
                }
            }
            func look(at e: AXUIElement, names readNames: Bool) {
                guard readNames else { return }
                for attribute in [kAXTitleAttribute as String, kAXValueAttribute as String, kAXDescriptionAttribute as String, "AXFilename"] {
                    if let s = string(e, attribute), !s.isEmpty, !names.contains(s) { names.append(s) }
                }
            }
            look(at: element, names: namesAllowed)
            // The texts beside it, only in an item: a row, a cell, a group with one icon at most (a group of icons is
            // a list of items, and its texts are the other files' names).
            if let kids = children(of: element, upTo: 12),
               kids.filter({ string($0, kAXRoleAttribute) == (kAXImageRole as String) }).count <= 1 {
                for kid in kids where namesAllowed && texts.contains(string(kid, kAXRoleAttribute) ?? "") { look(at: kid, names: true) }
            }
            if addresses.count == 1, let url = addresses.first { return (url, "") }
            if addresses.count > 1 {
                log.notice("mais de um endereço no nível \(level, privacy: .public)")
                dump(hit)
                return (nil, twoPictures)
            }
            if !names.isEmpty, nested {
                log.notice("linha de uma subpasta aberta: \(names.joined(separator: " | "), privacy: .public)")
                return (nil, NSLocalizedString("That is inside an opened subfolder: open the folder and shoot there.", comment: ""))
            }
            if let folder {
                var pictures: [(URL, String)] = []
                for name in names {
                    for url in files(named: name, in: folder) where isPicture(url) && !pictures.contains(where: { $0.0 == url }) {
                        pictures.append((url, name))
                    }
                }
                if pictures.count > 1 {
                    log.notice("mais de uma imagem no nível \(level, privacy: .public): \(pictures.map(\.0.lastPathComponent).joined(separator: ", "), privacy: .public)")
                    dump(hit)
                    return (nil, twoPictures)
                }
                if let (url, name) = pictures.first {
                    // The same name in a column to the left may be the file under the gun, and not this one.
                    if let other = above.first(where: { !files(named: name, in: $0).isEmpty }) {
                        log.notice("«\(name, privacy: .public)» também em \(other.path, privacy: .public)")
                        return (nil, twoPictures)
                    }
                    return (url, "")
                }
            }
            guard let parent = parentOf(element) else { break }
            element = parent
        }
        dump(hit)
        return (nil, notAPicture)
    }

    private static func isPicture(_ url: URL) -> Bool {
        UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) ?? false
    }

    private static func ancestor(of element: AXUIElement, role: String) -> AXUIElement? {
        var e: AXUIElement? = element
        for _ in 0..<16 {
            guard let current = e else { return nil }
            if string(current, kAXRoleAttribute) == role { return current }
            e = parentOf(current)
        }
        return nil
    }

    /// The children, when there are at most `limit` of them (a list's thousand rows are not read).
    private static func children(of element: AXUIElement, upTo limit: Int) -> [AXUIElement]? {
        var count: CFIndex = 0
        guard AXUIElementGetAttributeValueCount(element, kAXChildrenAttribute as CFString, &count) == .success,
              count > 0, count <= limit else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success else { return nil }
        return value as? [AXUIElement]
    }

    /// A miss writes down what the Finder showed, from the hit up to its window, so the next fix starts from the facts.
    private static func dump(_ hit: AXUIElement) {
        var e: AXUIElement? = hit
        for level in 0..<6 {
            guard let current = e else { break }
            var count: CFIndex = 0
            AXUIElementGetAttributeValueCount(current, kAXChildrenAttribute as CFString, &count)
            log.notice("falhou, nível \(level) (\(count) filhos): \(describe(current), privacy: .public)")
            if level < 2, let kids = children(of: current, upTo: 12) {
                for kid in kids { log.notice("  filho: \(describe(kid), privacy: .public)") }
            }
            if string(current, kAXRoleAttribute) == "AXWindow" { break }
            e = parentOf(current)
        }
    }

    private static func describe(_ element: AXUIElement) -> String {
        var names: CFArray?
        AXUIElementCopyAttributeNames(element, &names)
        let attributes = (names as? [String]) ?? []
        let said = ["AXSubrole", "AXTitle", "AXValue", "AXDescription", "AXFilename", "AXURL", "AXDocument", "AXIdentifier"].compactMap { a -> String? in
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, a as CFString, &value) == .success, let value else { return nil }
            let text: String
            if CFGetTypeID(value) == CFURLGetTypeID() { text = ((value as! CFURL) as URL).absoluteString }
            else if let s = value as? String { text = s }
            else { return nil }
            return text.isEmpty ? nil : "\(a)=«\(text.prefix(90))»"
        }
        return "\(string(element, kAXRoleAttribute) ?? "?") \(said.joined(separator: " ")) [\(attributes.joined(separator: ","))]"
    }

    private static func parentOf(_ element: AXUIElement) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXParentAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func number(_ element: AXUIElement, _ attribute: String) -> Int? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return (value as? NSNumber)?.intValue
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
