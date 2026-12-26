import AppKit
import ApplicationServices
import AutoMatteCore
import Carbon.HIToolbox
import QuartzCore
import SwiftUI
import UniformTypeIdentifiers
import os

/// Pistola de Recorte no Desktop & nos 4 modos do Finder (`⌥⌘Z`):
/// - Hit-test Accessibility unificado (Ícones, Lista, Colunas + pré-visualização, Galeria + pré-visualização).
/// - HUD Braun no topo do ecrã + efeitos de feixe laser e impacto em Core Animation (`.screenSaver + 2`).
/// - Motor sonoro unificado (`AMRaySoundEngine`, mola dispersiva de 40 estágios — preset 05 seco).
@MainActor
final class DesktopGun: ObservableObject {
    static let shared = DesktopGun()
    @Published private(set) var aiming = false

    private var windows: [AimWindow] = []
    private var hotKey: EventHotKeyRef?
    private var keyMonitors: [Any] = []
    private var firing = false
    private var generation = 0
    private var alertOpen = false
    private var askedSystem = false
    static let log = Logger(subsystem: "io.github.joseruimemory.AutoMatte", category: "raygun")

    func registerHotKey() {
        guard hotKey == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            Task { @MainActor in DesktopGun.shared.toggle() }
            return noErr
        }, 1, &spec, nil, nil)
        let id = EventHotKeyID(signature: OSType(0x414D_5447), id: 1) // 'AMTG'
        let status = RegisterEventHotKey(UInt32(kVK_ANSI_Z), UInt32(cmdKey | optionKey), id, GetApplicationEventTarget(), 0, &hotKey)
        Self.log.notice("hot key ⌥⌘Z registered: \(status == noErr ? "yes" : "error \(status)", privacy: .public)")
    }

    func toggle() { aiming ? putDown() : takeUp() }

    func takeUp() {
        guard !aiming else { return }
        guard AXIsProcessTrusted() else {
            Self.log.error("ray gun: no Accessibility permission")
            if !askedSystem {
                askedSystem = true
                _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
                return
            }
            guard !alertOpen else { return }
            alertOpen = true
            defer { alertOpen = false }
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = NSLocalizedString("The ray gun needs Accessibility", comment: "")
            alert.informativeText = NSLocalizedString("To know which picture is under the gun, AutoMatte Ray needs the Accessibility permission. Turn AutoMatte Ray on in System Settings › Privacy & Security › Accessibility, then press ⌥⌘Z again.", comment: "")
            alert.addButton(withTitle: NSLocalizedString("Open System Settings", comment: ""))
            alert.addButton(withTitle: NSLocalizedString("Cancel", comment: ""))
            if alert.runModal() == .alertFirstButtonReturn,
               let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
            return
        }

        NSApp.activate(ignoringOtherApps: true)
        generation += 1
        windows = NSScreen.screens.map { screen in
            let w = AimWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.level = .screenSaver
            w.isOpaque = false
            w.backgroundColor = NSColor.black.withAlphaComponent(0.01)
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            w.acceptsMouseMovedEvents = true
            w.isReleasedWhenClosed = false
            w.contentView = AimView(frame: NSRect(origin: .zero, size: screen.frame.size))
            w.orderFrontRegardless()
            return w
        }
        windows.first(where: { $0.frame.contains(NSEvent.mouseLocation) })?.makeKey()

        let consumeEsc: (NSEvent) -> Bool = { e in
            if e.keyCode == UInt16(kVK_Escape) {
                Task { @MainActor in DesktopGun.shared.putDown() }
                return true
            }
            return false
        }
        keyMonitors = [
            NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { e in _ = consumeEsc(e) } as Any,
            NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in consumeEsc(e) ? nil : e } as Any
        ]
        aiming = true
        AMRaySoundEngine.shared.playArm()
    }

    func putDown() {
        guard aiming else { return }
        generation += 1
        keyMonitors.forEach { NSEvent.removeMonitor($0) }
        keyMonitors = []
        windows.forEach { $0.orderOut(nil) }
        windows = []
        aiming = false
        firing = false
        AMRaySoundEngine.shared.playHolster()
    }

    private func beamOrigin(for target: NSPoint) -> NSPoint {
        if let mainWin = NSApp.windows.first(where: { !($0 is AimWindow) && $0.canBecomeMain && $0.isVisible && !$0.ignoresMouseEvents }) {
            let f = mainWin.frame
            if hypot(f.midX - target.x, f.midY - target.y) > 160 {
                return NSPoint(x: f.midX, y: f.midY)
            }
        }
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(target) }) ?? NSScreen.main ?? NSScreen.screens.first else { return target }
        let sf = screen.frame
        let rightCorner = NSPoint(x: sf.maxX - 36, y: sf.minY + 36)
        if hypot(rightCorner.x - target.x, rightCorner.y - target.y) < 260 {
            return NSPoint(x: sf.minX + 36, y: sf.minY + 36)
        }
        return rightCorner
    }

    func fire(at point: NSPoint) {
        guard aiming, !firing else { return }
        firing = true

        for w in windows { (w.contentView as? AimView)?.triggerRecoil() }

        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let target = CGPoint(x: point.x, y: top - point.y)
        let gen = generation
        let origin = beamOrigin(for: point)

        windows.forEach { $0.orderOut(nil) }
        let covering = NSApp.windows.filter { w in
            !(w is AimWindow) && w.canBecomeMain && !w.ignoresMouseEvents && w.isVisible && w.frame.contains(point)
        }
        covering.forEach { $0.orderOut(nil) }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            let (url, why) = Self.picture(at: target)
            covering.forEach { $0.orderFront(nil) }

            if self.aiming && gen == self.generation {
                self.windows.forEach { $0.orderFrontRegardless() }
                self.windows.first(where: { $0.frame.contains(point) })?.makeKey()
            }

            if let url {
                Self.log.notice("hit: \(url.lastPathComponent, privacy: .public)")
                AMRaySoundEngine.shared.playZap()
                AMLaserFX.fireMatteBeam(from: origin, to: point)
                AMLaserFX.showTelemetryPill(at: point, text: String(format: NSLocalizedString("Cutting: %@", comment: ""), url.lastPathComponent))
                Store.shared.zap(url)
                if self.aiming && gen == self.generation {
                    (self.windows.first(where: { $0.frame.contains(point) })?.contentView as? AimView)?
                        .tell(String(format: NSLocalizedString("Cut: %@", comment: ""), url.lastPathComponent), isError: false)
                }
            } else {
                Self.log.notice("missed: \(why, privacy: .public)")
                AMRaySoundEngine.shared.playMiss()
                AMLaserFX.fireMissPulse(at: point)
                if self.aiming && gen == self.generation {
                    (self.windows.first(where: { $0.frame.contains(point) })?.contentView as? AimView)?
                        .tell(why, isError: true)
                }
            }
            self.firing = false
        }
    }

    // MARK: - Detecção unificada nos 4 modos do Finder + Desktop

    private static let majorContainers: Set<String> = [
        "AXOutline", "AXList", "AXTable", "AXBrowser", "AXGrid",
        "AXScrollArea", "AXSplitGroup", "AXWindow", "AXApplication"
    ]
    private static let textRoles: Set<String> = ["AXTextField", "AXStaticText"]
    /// The roles an item of a listing sits in, in any of the Finder's views: an image inside one is an item's icon.
    private static let itemRoles: Set<String> = ["AXRow", "AXCell", "AXOutline", "AXList", "AXTable", "AXGrid"]

    static func picture(at point: CGPoint) -> (URL?, String) {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.5)
        var found: AXUIElement?
        let status = AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &found)
        guard status == .success, let hit = found else {
            return (nil, NSLocalizedString("Nothing under the gun (Accessibility did not answer).", comment: ""))
        }
        AXUIElementSetMessagingTimeout(hit, 0.5)

        var pid: pid_t = 0
        AXUIElementGetPid(hit, &pid)
        let app = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "?"
        let notAPicture = NSLocalizedString("That is not a picture in the Finder.", comment: "")
        guard app == "com.apple.finder" else { return (nil, notAPicture) }
        let twoPictures = NSLocalizedString("More than one picture there: aim at the picture itself.", comment: "")

        var chain: [AXUIElement] = []
        var next: AXUIElement? = hit
        while let current = next, chain.count < 20 {
            chain.append(current)
            if string(current, kAXRoleAttribute) == "AXWindow" { break }
            next = parentOf(current)
        }
        let roles = chain.map { string($0, kAXRoleAttribute) ?? "" }
        let window = roles.last == "AXWindow" ? chain.last : nil
        let onDesktop = roles.last == "AXApplication"

        if isInSidebar(chain: chain, roles: roles) || roles.contains("AXToolbar") {
            return (nil, notAPicture)
        }

        // 1. AXURL no elemento, na sua linha (AXRow/AXCell) ou grupo único (Ícones/Lista/Colunas)
        for (idx, elem) in chain.enumerated() {
            let role = roles[idx]
            if idx > 0 && majorContainers.contains(role) { break }

            let direct = directPictureURLs(on: elem)
            if direct.count == 1, let url = direct.first { return (url, "") }
            if direct.count > 1 { return (nil, twoPictures) }

            if role == "AXRow" || role == "AXCell" {
                let rowURLs = collectPictureURLs(insideItem: elem, maxDepth: 3)
                if rowURLs.count == 1, let url = rowURLs.first { return (url, "") }
                if rowURLs.count > 1 { return (nil, twoPictures) }
            } else if role == "AXGroup" {
                if let kids = children(of: elem, upTo: 8),
                   kids.filter({ string($0, kAXRoleAttribute) == "AXImage" }).count <= 1 {
                    let groupURLs = collectPictureURLs(insideItem: elem, maxDepth: 2)
                    if groupURLs.count == 1, let url = groupURLs.first { return (url, "") }
                    if groupURLs.count > 1 { return (nil, twoPictures) }
                }
            }
        }

        // 2. Pré-visualização de Galeria / Colunas
        // The preview shows the selected item, so the selection counts only when the shot lands on the preview's
        // own image: a picture element that is not part of any list of items and carries no file address of its
        // own. A shot at empty space, at the window's title or at an icon that is not a picture is a miss, never
        // the selected file, which can be another one (Rui, 13-Dec-2026: «corrige tu»).
        if let window, roles.first == "AXImage", !roles.contains(where: { itemRoles.contains($0) }),
           !mayBeAnItem(hit), let previewURL = selectedPreviewPicture(in: window) {
            return (previewURL, "")
        }

        // 3. Fallback por nome + pasta (Desktop / vistas sem AXURL)
        let folder: URL? = if let window, let u = urlAttribute(window, kAXDocumentAttribute), u.isFileURL {
            u.resolvingSymlinksInPath()
        } else if onDesktop {
            FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first?.resolvingSymlinksInPath()
        } else {
            nil
        }

        if let folder {
            var names: [String] = []
            for (idx, elem) in chain.prefix(5).enumerated() {
                if idx > 0 && majorContainers.contains(roles[idx]) { break }
                appendNames(from: elem, into: &names)
                if roles[idx] == "AXRow" || roles[idx] == "AXCell" || roles[idx] == "AXGroup",
                   let kids = children(of: elem, upTo: 10),
                   kids.filter({ string($0, kAXRoleAttribute) == "AXImage" }).count <= 1 {
                    for kid in kids where textRoles.contains(string(kid, kAXRoleAttribute) ?? "") {
                        appendNames(from: kid, into: &names)
                    }
                }
            }
            var listings: [URL: [String]] = [:]
            var matched: [URL] = []
            for name in names {
                for url in files(named: name, in: folder, cache: &listings) where isPicture(url) && !matched.contains(url) {
                    matched.append(url)
                }
            }
            if matched.count == 1, let url = matched.first { return (url, "") }
            if matched.count > 1 { return (nil, twoPictures) }
        }

        return (nil, notAPicture)
    }

    private static func isInSidebar(chain: [AXUIElement], roles: [String]) -> Bool {
        for e in chain {
            for attr in [kAXIdentifierAttribute as String, kAXDescriptionAttribute as String] {
                let s = string(e, attr) ?? ""
                if s.localizedCaseInsensitiveContains("sidebar") || s.localizedCaseInsensitiveContains("barra lateral") {
                    return true
                }
            }
        }
        if let split = roles.lastIndex(of: "AXSplitGroup"), split > 0,
           let panes = children(of: chain[split], upTo: 12)?.filter({ string($0, kAXRoleAttribute) != "AXSplitter" }),
           panes.count >= 2, CFEqual(panes[0], chain[split - 1]) {
            return true
        }
        return false
    }

    private static func directPictureURLs(on elem: AXUIElement) -> Set<URL> {
        var urls = Set<URL>()
        for attr in [kAXURLAttribute as String, kAXDocumentAttribute as String] {
            if let url = urlAttribute(elem, attr), url.isFileURL, isPicture(url) {
                urls.insert(url.resolvingSymlinksInPath())
            }
        }
        return urls
    }

    private static func collectPictureURLs(insideItem elem: AXUIElement, maxDepth: Int) -> Set<URL> {
        var result = directPictureURLs(on: elem)
        guard maxDepth > 0, let kids = children(of: elem, upTo: 18) else { return result }
        for kid in kids {
            if majorContainers.contains(string(kid, kAXRoleAttribute) ?? "") { continue }
            result.formUnion(collectPictureURLs(insideItem: kid, maxDepth: maxDepth - 1))
            if result.count > 1 { return result }
        }
        return result
    }

    /// Whether the element may be an item rather than the preview's image: it, its parent or one of its parent's few
    /// children carries a file address (AXURL), as every item in the Finder's views does, picture or not. Whatever
    /// cannot be read (no parent, a parent that is the window, too many children, an Accessibility error or timeout)
    /// counts as an item: a miss is better than the wrong file.
    private static func mayBeAnItem(_ elem: AXUIElement) -> Bool {
        /// true: a file address; false: surely none; nil: could not tell.
        func address(_ e: AXUIElement) -> Bool? {
            var value: CFTypeRef?
            switch AXUIElementCopyAttributeValue(e, kAXURLAttribute as CFString, &value) {
            case .success: return urlAttribute(e, kAXURLAttribute as String)?.isFileURL == true
            case .attributeUnsupported, .noValue: return false
            default: return nil
            }
        }
        guard address(elem) == false,
              let parent = parentOf(elem), string(parent, kAXRoleAttribute) != "AXWindow",
              address(parent) == false,
              let siblings = children(of: parent, upTo: 8) else { return true }
        return siblings.contains { address($0) != false }
    }

    private static func selectedPreviewPicture(in window: AXUIElement) -> URL? {
        var queue: [AXUIElement] = [window]
        var visited = 0
        var selectedURLs = Set<URL>()
        while !queue.isEmpty && visited < 90 {
            let cur = queue.removeFirst()
            visited += 1
            let role = string(cur, kAXRoleAttribute) ?? ""
            let ident = (string(cur, kAXIdentifierAttribute) ?? "") + " " + (string(cur, kAXDescriptionAttribute) ?? "")
            if ident.localizedCaseInsensitiveContains("sidebar") || ident.localizedCaseInsensitiveContains("barra lateral") { continue }
            for selAttr in [kAXSelectedRowsAttribute as String, kAXSelectedChildrenAttribute as String] {
                if let selItems = elementArray(cur, selAttr), !selItems.isEmpty, selItems.count <= 4 {
                    for item in selItems { selectedURLs.formUnion(collectPictureURLs(insideItem: item, maxDepth: 3)) }
                }
            }
            if let kids = children(of: cur, upTo: 24) {
                for kid in kids {
                    let kr = string(kid, kAXRoleAttribute) ?? ""
                    if kr != "AXToolbar" && kr != "AXMenuBar" && kr != "AXRow" { queue.append(kid) }
                }
            }
            if (role == "AXBrowser" || role == "AXOutline" || role == "AXList"), selectedURLs.count == 1 {
                return selectedURLs.first
            }
        }
        return selectedURLs.count == 1 ? selectedURLs.first : nil
    }

    private static func appendNames(from elem: AXUIElement, into names: inout [String]) {
        for attr in [kAXTitleAttribute as String, kAXValueAttribute as String, kAXDescriptionAttribute as String, "AXFilename"] {
            if let s = string(elem, attr), !s.isEmpty, !names.contains(s) { names.append(s) }
        }
    }

    private static func files(named name: String, in folder: URL, cache: inout [URL: [String]]) -> [URL] {
        guard !name.isEmpty, !name.contains("/") else { return [] }
        let exact = folder.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: exact.path) { return [exact] }
        let all = cache[folder] ?? ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
        cache[folder] = all
        return all.filter { ($0 as NSString).deletingPathExtension == name }
            .map { folder.appendingPathComponent($0) }
            .filter { FileManager.default.displayName(atPath: $0.path) == name }
    }

    private static func isPicture(_ url: URL) -> Bool {
        UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) ?? false
    }

    private static func children(of element: AXUIElement, upTo limit: Int) -> [AXUIElement]? {
        var count: CFIndex = 0
        guard AXUIElementGetAttributeValueCount(element, kAXChildrenAttribute as CFString, &count) == .success,
              count > 0, count <= limit else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success else { return nil }
        return value as? [AXUIElement]
    }

    private static func elementArray(_ element: AXUIElement, _ attribute: String) -> [AXUIElement]? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? [AXUIElement]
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

final class AimWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

final class AimView: NSView {
    private var aim: NSPoint?
    private var message: String?
    private var isErrorMessage = false
    private var recoilAmount: CGFloat = 0
    private var clearMessage: DispatchWorkItem?

    static let dotCursor: NSCursor = {
        let size = NSSize(width: 12, height: 12)
        let img = NSImage(size: size, flipped: false) { rect in
            NSColor(calibratedRed: 0.90, green: 0.28, blue: 0.14, alpha: 0.96).setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 3.5, dy: 3.5)).fill()
            return true
        }
        return NSCursor(image: img, hotSpot: NSPoint(x: 6, y: 6))
    }()

    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.activeAlways, .mouseMoved, .cursorUpdate, .inVisibleRect],
            owner: self,
            userInfo: nil
        ))
    }

    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: Self.dotCursor) }
    override func cursorUpdate(with event: NSEvent) { Self.dotCursor.set() }

    override func viewDidMoveToWindow() {
        guard let window else { return }
        window.makeFirstResponder(self)
        aim = convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
        needsDisplay = true
    }

    override func mouseMoved(with event: NSEvent) {
        aim = convert(event.locationInWindow, from: nil)
        Self.dotCursor.set()
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        DesktopGun.shared.fire(at: NSEvent.mouseLocation)
    }

    override func rightMouseDown(with event: NSEvent) {
        DesktopGun.shared.putDown()
    }

    override func keyDown(with event: NSEvent) {
        if Int(event.keyCode) == kVK_Escape {
            DesktopGun.shared.putDown()
        } else {
            super.keyDown(with: event)
        }
    }

    func triggerRecoil() {
        recoilAmount = 1.0
        needsDisplay = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.10) { [weak self] in
            self?.recoilAmount = 0
            self?.needsDisplay = true
        }
    }

    func tell(_ text: String, isError: Bool) {
        message = text
        isErrorMessage = isError
        needsDisplay = true
        clearMessage?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.message = nil
            self?.isErrorMessage = false
            self?.needsDisplay = true
        }
        clearMessage = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4, execute: work)
    }

    override func draw(_ dirtyRect: NSRect) {
        drawBraunHUD()
        if let p = aim { drawReticle(at: p) }
    }

    private func drawBraunHUD() {
        let graphite = NSColor(calibratedRed: 0.135, green: 0.135, blue: 0.130, alpha: 0.94)
        let border = NSColor(calibratedWhite: 1.0, alpha: 0.14)
        let bone = NSColor(calibratedRed: 0.945, green: 0.940, blue: 0.920, alpha: 1.0)
        let muted = NSColor(calibratedWhite: 0.64, alpha: 1.0)
        let vermilion = NSColor(calibratedRed: 0.85, green: 0.275, blue: 0.15, alpha: 1.0)
        let mint = NSColor(calibratedRed: 0.22, green: 0.72, blue: 0.42, alpha: 1.0)

        let hudHeight: CGFloat = 40
        let hudY = bounds.maxY - hudHeight - 44

        if let msg = message {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedSystemFont(ofSize: 12.5, weight: .medium),
                .foregroundColor: bone
            ]
            let size = (msg as NSString).size(withAttributes: attrs)
            let w = size.width + 52
            let rect = NSRect(x: bounds.midX - w / 2, y: hudY, width: w, height: hudHeight)
            graphite.setFill()
            NSBezierPath(roundedRect: rect, xRadius: hudHeight / 2, yRadius: hudHeight / 2).fill()
            border.setStroke()
            NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: hudHeight / 2, yRadius: hudHeight / 2).stroke()
            (isErrorMessage ? vermilion : mint).setFill()
            NSBezierPath(ovalIn: NSRect(x: rect.minX + 16, y: rect.midY - 4, width: 8, height: 8)).fill()
            (msg as NSString).draw(at: NSPoint(x: rect.minX + 32, y: rect.midY - size.height / 2), withAttributes: attrs)
            return
        }

        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .bold),
            .foregroundColor: bone,
            .kern: 1.2
        ]
        let hintAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11.5, weight: .regular),
            .foregroundColor: muted
        ]
        let titleStr = NSLocalizedString("AUTOMATTE RAY · PNG CUT-OUT", comment: "") as NSString
        let hintStr = NSLocalizedString("Click a picture on the Desktop or in Finder · Esc to put it down", comment: "") as NSString
        let titleW = titleStr.size(withAttributes: titleAttrs).width
        let hintW = hintStr.size(withAttributes: hintAttrs).width
        let totalW = 32 + titleW + 16 + hintW + 20
        let hudRect = NSRect(x: bounds.midX - totalW / 2, y: hudY, width: totalW, height: hudHeight)

        graphite.setFill()
        NSBezierPath(roundedRect: hudRect, xRadius: hudHeight / 2, yRadius: hudHeight / 2).fill()
        border.setStroke()
        NSBezierPath(roundedRect: hudRect.insetBy(dx: 0.5, dy: 0.5), xRadius: hudHeight / 2, yRadius: hudHeight / 2).stroke()

        vermilion.setFill()
        NSBezierPath(ovalIn: NSRect(x: hudRect.minX + 16, y: hudRect.midY - 4, width: 8, height: 8)).fill()

        let tSize = titleStr.size(withAttributes: titleAttrs)
        titleStr.draw(at: NSPoint(x: hudRect.minX + 32, y: hudRect.midY - tSize.height / 2), withAttributes: titleAttrs)
        let hSize = hintStr.size(withAttributes: hintAttrs)
        hintStr.draw(at: NSPoint(x: hudRect.minX + 32 + titleW + 16, y: hudRect.midY - hSize.height / 2), withAttributes: hintAttrs)
    }

    private func drawReticle(at p: NSPoint) {
        let r: CGFloat = 26 - recoilAmount * 6.0
        let halo = NSColor(calibratedWhite: 0.08, alpha: 0.72)
        let vermilion = NSColor(calibratedRed: 0.90, green: 0.29, blue: 0.15, alpha: 0.96)
        let bone = NSColor(calibratedRed: 0.95, green: 0.94, blue: 0.91, alpha: 0.92)

        let ring = NSBezierPath(ovalIn: NSRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
        halo.setStroke(); ring.lineWidth = 4.0; ring.stroke()
        vermilion.setStroke(); ring.lineWidth = 1.6; ring.stroke()

        let crop = NSBezierPath(rect: NSRect(x: p.x - r * 0.52, y: p.y - r * 0.52, width: r * 1.04, height: r * 1.04))
        bone.setStroke()
        crop.setLineDash([6, 4], count: 2, phase: 0)
        crop.lineWidth = 1.2
        crop.stroke()

        let tag = "MATTE" as NSString
        let tagAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 9, weight: .bold),
            .foregroundColor: bone,
            .kern: 0.8
        ]
        let ts = tag.size(withAttributes: tagAttrs)
        let tagRect = NSRect(x: p.x - (ts.width + 10) / 2, y: p.y - r - 24, width: ts.width + 10, height: 15)
        NSColor(calibratedRed: 0.13, green: 0.13, blue: 0.125, alpha: 0.86).setFill()
        NSBezierPath(roundedRect: tagRect, xRadius: 4, yRadius: 4).fill()
        tag.draw(at: NSPoint(x: tagRect.minX + 5, y: tagRect.minY + 2), withAttributes: tagAttrs)
    }
}

// MARK: - Core Animation Laser + Mask Cut Impact FX (.screenSaver + 2)

@MainActor
private enum AMLaserFX {
    private static let fxLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) + 2)
    private static var activeWindows: [NSWindow] = []

    private static func makeOverlayWindow(frame: NSRect) -> NSWindow {
        let w = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.level = fxLevel
        w.isOpaque = false
        w.backgroundColor = .clear
        w.ignoresMouseEvents = true
        w.hasShadow = false
        w.isReleasedWhenClosed = false
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let view = NSView(frame: NSRect(origin: .zero, size: frame.size))
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.clear.cgColor
        w.contentView = view
        w.orderFrontRegardless()
        activeWindows.append(w)
        return w
    }

    private static func dismiss(_ w: NSWindow, after seconds: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            w.orderOut(nil)
            activeWindows.removeAll { $0 === w }
        }
    }

    static func fireMatteBeam(from originScreen: NSPoint, to targetScreen: NSPoint) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(targetScreen) }) ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let w = makeOverlayWindow(frame: screen.frame)
        guard let root = w.contentView?.layer else { return }

        let p0 = CGPoint(x: originScreen.x - screen.frame.minX, y: originScreen.y - screen.frame.minY)
        let p1 = CGPoint(x: targetScreen.x - screen.frame.minX, y: targetScreen.y - screen.frame.minY)

        let vermilion = NSColor(calibratedRed: 0.96, green: 0.30, blue: 0.14, alpha: 1.0).cgColor
        let hotWhite = NSColor(calibratedRed: 1.0, green: 0.98, blue: 0.92, alpha: 1.0).cgColor
        let mint = NSColor(calibratedRed: 0.28, green: 0.78, blue: 0.48, alpha: 1.0).cgColor

        let beamPath = CGMutablePath()
        beamPath.move(to: p0)
        beamPath.addLine(to: p1)

        let glow = CAShapeLayer()
        glow.path = beamPath
        glow.strokeColor = vermilion
        glow.lineWidth = 16
        glow.lineCap = .round
        glow.shadowColor = vermilion
        glow.shadowRadius = 16
        glow.shadowOpacity = 0.95
        glow.shadowOffset = .zero
        glow.opacity = 0
        root.addSublayer(glow)

        let core = CAShapeLayer()
        core.path = beamPath
        core.strokeColor = hotWhite
        core.lineWidth = 4.5
        core.lineCap = .round
        core.opacity = 0
        root.addSublayer(core)

        let strokeAnim = CABasicAnimation(keyPath: "strokeEnd")
        strokeAnim.fromValue = 0.0; strokeAnim.toValue = 1.0; strokeAnim.duration = 0.07

        let beamOp = CAKeyframeAnimation(keyPath: "opacity")
        beamOp.values = [0.0, 1.0, 0.5, 1.0, 0.0]
        beamOp.keyTimes = [0.0, 0.08, 0.24, 0.42, 1.0]
        beamOp.duration = 0.40
        beamOp.isRemovedOnCompletion = false
        beamOp.fillMode = .forwards

        glow.add(strokeAnim, forKey: "s"); glow.add(beamOp, forKey: "o")
        core.add(strokeAnim, forKey: "s"); core.add(beamOp, forKey: "o")

        // Anel óptico de recorte que contrai sobre o alvo
        let ring = CAShapeLayer()
        ring.path = CGPath(ellipseIn: CGRect(x: -80, y: -80, width: 160, height: 160), transform: nil)
        ring.position = p1
        ring.fillColor = nil
        ring.strokeColor = mint
        ring.lineWidth = 5.5
        ring.opacity = 0
        root.addSublayer(ring)

        let sc = CABasicAnimation(keyPath: "transform.scale")
        sc.fromValue = 1.1; sc.toValue = 0.25; sc.duration = 0.42
        let rop = CAKeyframeAnimation(keyPath: "opacity")
        rop.values = [0.0, 0.95, 0.0]; rop.keyTimes = [0.0, 0.16, 1.0]; rop.duration = 0.44
        rop.isRemovedOnCompletion = false; rop.fillMode = .forwards
        ring.add(sc, forKey: "sc"); ring.add(rop, forKey: "op")

        dismiss(w, after: 0.56)
    }

    static func fireMissPulse(at targetScreen: NSPoint) {
        let side: CGFloat = 140
        let w = makeOverlayWindow(frame: NSRect(x: targetScreen.x - side / 2, y: targetScreen.y - side / 2, width: side, height: side))
        guard let root = w.contentView?.layer else { return }
        let ring = CAShapeLayer()
        ring.path = CGPath(ellipseIn: CGRect(x: -42, y: -42, width: 84, height: 84), transform: nil)
        ring.position = CGPoint(x: side / 2, y: side / 2)
        ring.fillColor = nil
        ring.strokeColor = NSColor(calibratedWhite: 0.72, alpha: 0.95).cgColor
        ring.lineWidth = 4.5
        ring.lineDashPattern = [6, 5]
        root.addSublayer(ring)
        let sc = CABasicAnimation(keyPath: "transform.scale")
        sc.fromValue = 1.0; sc.toValue = 0.35; sc.duration = 0.32; sc.isRemovedOnCompletion = false; sc.fillMode = .forwards
        let op = CABasicAnimation(keyPath: "opacity")
        op.fromValue = 0.95; op.toValue = 0.0; op.duration = 0.32; op.isRemovedOnCompletion = false; op.fillMode = .forwards
        ring.add(sc, forKey: "sc"); ring.add(op, forKey: "op")
        dismiss(w, after: 0.40)
    }

    static func showTelemetryPill(at targetScreen: NSPoint, text: String) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor(calibratedRed: 0.95, green: 0.945, blue: 0.925, alpha: 1.0)
        ]
        let textSize = (text as NSString).size(withAttributes: attrs)
        let pillW = ceil(textSize.width) + 44
        let pillH: CGFloat = 32
        let winW = pillW + 24
        let winH = pillH + 72

        let w = makeOverlayWindow(frame: NSRect(x: targetScreen.x - winW / 2, y: targetScreen.y + 18, width: winW, height: winH))
        guard let root = w.contentView?.layer else { return }

        let pill = CALayer()
        pill.bounds = CGRect(x: 0, y: 0, width: pillW, height: pillH)
        pill.position = CGPoint(x: winW / 2, y: 26)
        pill.cornerRadius = pillH / 2
        pill.backgroundColor = NSColor(calibratedRed: 0.13, green: 0.13, blue: 0.125, alpha: 0.95).cgColor
        pill.borderColor = NSColor(calibratedWhite: 1.0, alpha: 0.18).cgColor
        pill.borderWidth = 1.0
        pill.shadowColor = NSColor.black.cgColor
        pill.shadowOpacity = 0.42
        pill.shadowRadius = 12
        pill.shadowOffset = CGSize(width: 0, height: -4)

        let led = CALayer()
        led.bounds = CGRect(x: 0, y: 0, width: 7, height: 7)
        led.cornerRadius = 3.5
        led.position = CGPoint(x: 16, y: pillH / 2)
        led.backgroundColor = NSColor(calibratedRed: 0.28, green: 0.78, blue: 0.46, alpha: 1.0).cgColor
        pill.addSublayer(led)

        let label = CATextLayer()
        label.contentsScale = NSScreen.main?.backingScaleFactor ?? 2.0
        label.string = NSAttributedString(string: text, attributes: attrs)
        label.frame = CGRect(x: 28, y: (pillH - textSize.height) / 2 - 1, width: textSize.width + 6, height: textSize.height + 2)
        pill.addSublayer(label)
        root.addSublayer(pill)

        let rise = CABasicAnimation(keyPath: "position.y")
        rise.fromValue = 18.0; rise.toValue = 48.0; rise.duration = 0.34
        rise.timingFunction = CAMediaTimingFunction(name: .easeOut)
        rise.isRemovedOnCompletion = false; rise.fillMode = .forwards

        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0.0, 1.0, 1.0, 0.0]; fade.keyTimes = [0.0, 0.10, 0.80, 1.0]; fade.duration = 1.75
        fade.isRemovedOnCompletion = false; fade.fillMode = .forwards

        pill.add(rise, forKey: "rise"); pill.add(fade, forKey: "fade")
        dismiss(w, after: 1.85)
    }
}
