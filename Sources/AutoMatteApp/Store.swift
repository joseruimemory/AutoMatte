import AppKit
import AutoMatteCore
import SwiftUI
import UniformTypeIdentifiers

/// Snapshot of an item's cut/touch-up state for explicit per-item Undo/Redo.
struct ItemSnapshot {
    let state: Item.State
    let cut: URL?
    let backdrop: URL?
    let files: [URL]
    let result: NSImage?
    let flags: [MatteResult.Flag]
    let area: Double
    let scale: Double
    /// Raw bytes for in-place mutated files (`.cut.png`, `.backdrop.png`) captured before mutation.
    let cutData: [URL: Data]
    /// Localization key for the action that transitioned away from this state (e.g. "Cut-out", "Ray Gun", "Bring Back").
    let actionName: String
    /// The settings this state's cut was made with: Undo and Redo bring back its charge with it.
    var cutOptions: MatteOptions? = nil
}

/// One dropped picture and what became of it.
struct Item: Identifiable {
    enum State {
        case armed
        case queued
        case working
        case done
        case failed(String)
    }

    let id = UUID()
    let source: URL
    var original: NSImage?
    var state: State = .armed
    /// The cut-out, for the preview.
    var result: NSImage?
    var flags: [MatteResult.Flag] = []
    var area: Double = 0
    var scale: Double = 0
    /// The encoded outputs in this item's working folder, named as they will be saved.
    var files: [URL] = []
    var savedTo: URL?
    /// The cut-out with its alpha (whatever the output formats), and the photo in the same geometry (trimmed layout
    /// only): what the ray gun shoots at and brings back from.
    var cut: URL?
    var backdrop: URL?
    /// A touch-up (a stroke or a click-gun shot) is being worked out on this picture.
    var busy = false
    /// This picture's own counter: a recut, Undo or Redo moves it on, and a touch-up worked out on the cut before
    /// is then let go. A batch moving on to another picture does not touch it (RGA-01).
    var generation: UInt64 = 0
    /// Strokes made while a touch-up is being written: they wait their turn instead of being dropped (RGA-06).
    var pendingStrokes: [PendingStroke] = []
    /// The output files hold an older cut-out than `cut` (after a touch-up or Undo, or with other formats chosen):
    /// they are encoded again when needed, at Save, Copy or a drag, not on every stroke (RGA-06).
    var filesStale = false
    /// Shot with the gun in the Finder: the output goes beside the picture as soon as it is cut.
    var besideSource = false
    /// Where the outputs were saved, under the names they got there.
    var savedFiles: [URL] = []
    /// Per-item Undo/Redo stacks (capped at `Store.maxUndoLevels`).
    var undoStack: [ItemSnapshot] = []
    var redoStack: [ItemSnapshot] = []
    /// Pre-cut snapshot captured when queueing a cut/recut so `finish()` pushes it on success.
    var pendingUndoSnapshot: ItemSnapshot?
    /// The settings the cut on screen was made with (nil before the first cut). DESCARREGADA: with the same settings
    /// now, the image's single charge is spent.
    var cutOptions: MatteOptions?

    var isArmed: Bool { if case .armed = state { return true } else { return false } }
    var isQueued: Bool { if case .queued = state { return true } else { return false } }
    var isDone: Bool { if case .done = state { return true } else { return false } }
    var isWorking: Bool { if case .working = state { return true } else { return false } }
    var failureMessage: String? { if case .failed(let msg) = state { return msg } else { return nil } }
}

/// A brush stroke, kept in the geometry it was drawn in: its points and its radius are in the pixels of the cut-out
/// that was on screen. While it waits for the touch-up before it, it moves with the picture if that touch-up cuts the
/// picture to the object again (RGA2-01).
struct PendingStroke {
    var points: [CGPoint]
    let restore: Bool
    let radius: Float
}

/// What a key press of Space does in the chamber (contract §7), as in group B (RGB-13).
enum SpaceKeyAction: Equatable { case toggle, swallow, passThrough }

/// The touch-up tools on the result, as in Raybox: off, the click gun (Magic), and the erase and restore brushes.
enum TouchTool: Equatable {
    case off, magic, erase, restore

    var isBrush: Bool { self == .erase || self == .restore }
}

@MainActor
final class Store: ObservableObject {
    @Published var items: [Item] = []
    @Published var selection: UUID?
    /// The touch-up tool in hand. With one, a click or a drag on the result touches it up instead of dragging it out.
    @Published var touchTool: TouchTool = .off
    /// The brush size for the erase and restore brushes (S, M, L).
    @Published var brushSize: RayGun.BrushSize = .medium
    /// The tool TOUCH UP picks up again: Magic at first (the click gun), then the last one used.
    private var lastTouchTool: TouchTool = .magic
    @Published var statusBanner: String?
    @Published var needsZap = false
    @Published var peekingOriginal = false
    @Published var showChamberFlash = false
    @Published var flashID = UUID()
    @Published var lifetimeCuts: Int
    /// Mute, remembered across launches; the sound engine only plays or keeps quiet.
    @Published var isMuted: Bool {
        didSet {
            defaults.set(isMuted, forKey: Self.mutedKey)
            AMRaySoundEngine.shared.isMuted = isMuted
        }
    }

    /// Where the store keeps what it persists (the shot counter, mute and, through `AppSettings`, the tuning): the
    /// app's own defaults, or a suite of the tests' own (RGB-11).
    let defaults: UserDefaults
    /// The work folder for the cut-outs and their outputs: `$TMPDIR/AutoMatte` in the app, a folder of the tests' own
    /// in the tests, so `clear()` there never empties the app's (RGA-07).
    let root: URL
    /// What the Undo/Redo copies of one picture's cut-outs may take in memory; past it the oldest steps go (RGA-06).
    var undoByteBudget = 160 * 1024 * 1024

    static let lifetimeKey = "automatte.lifetime"
    static let mutedKey = "am.muted"
    nonisolated static var defaultRoot: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("AutoMatte", isDirectory: true)
    }

    init(defaults: UserDefaults = .standard, root: URL = Store.defaultRoot) {
        self.defaults = defaults
        self.root = root
        lifetimeCuts = defaults.integer(forKey: Self.lifetimeKey)
        isMuted = defaults.bool(forKey: Self.mutedKey)
        AMRaySoundEngine.shared.isMuted = isMuted
    }

    /// The settings a cut would use now.
    var currentOptions: MatteOptions { AppSettings.options(in: defaults) }

    private var running = false
    private var zapGeneration: UInt64 = 0
    private var queueTask: Task<Void, Never>?
    private var flashTask: Task<Void, Never>?

    var selected: Item? { items.first { $0.id == selection } ?? items.last }
    var canZap: Bool { selected != nil }
    /// Where the subject mask comes from: Vision, or a fixed mask in the tests.
    var maskProvider: ForegroundMaskProvider = VisionMaskProvider()

    /// DESCARREGADA (EMPTY 0/1), as in Raybox: AutoMatte is a single-shot gun. A cut spends the image's charge: the
    /// cut on screen is what these settings give. It re-arms when a setting changes, for another image, or when
    /// Undo/Redo brings back a cut made with other settings. Touch-up strokes leave the charge as it is.
    var isChamberSpent: Bool {
        // A touch-up stroke or a click-gun shot in progress (`busy` on a finished cut) leaves the charge as it is: the
        // trigger then dry-fires instead of cutting again and throwing the stroke away.
        guard let item = selected, item.isDone, !needsZap, let made = item.cutOptions else { return false }
        return made == currentOptions
    }

    /// The trigger (ZAP button, ⌘↩, RECUT in the tuning popover): cuts when armed, dry-fires on a spent chamber.
    func pullTrigger() {
        guard canZap else { return }
        if isChamberSpent {
            AMRaySoundEngine.shared.playEmptyClick()
            return
        }
        reprocessSelected()
    }

    /// TOUCH UP: puts the touch-up tool down, or picks up the last one used.
    func toggleTouchUp() {
        touchTool = touchTool == .off ? lastTouchTool : .off
    }

    func selectTouchTool(_ tool: TouchTool) {
        touchTool = tool
        if tool != .off { lastTouchTool = tool }
    }

    static let maxUndoLevels = 15

    var canUndoSelected: Bool {
        guard let item = selected else { return false }
        return !item.undoStack.isEmpty
    }

    var canRedoSelected: Bool {
        guard let item = selected else { return false }
        return !item.redoStack.isEmpty
    }

    var undoActionName: String? {
        selected?.undoStack.last?.actionName
    }

    var redoActionName: String? {
        selected?.redoStack.last?.actionName
    }

    var undoMenuTitle: String {
        if let name = undoActionName {
            return String(format: NSLocalizedString("Undo %@", comment: ""), NSLocalizedString(name, comment: ""))
        }
        return NSLocalizedString("Undo", comment: "")
    }

    var redoMenuTitle: String {
        if let name = redoActionName {
            return String(format: NSLocalizedString("Redo %@", comment: ""), NSLocalizedString(name, comment: ""))
        }
        return NSLocalizedString("Redo", comment: "")
    }

    /// A picture shot with the gun in the Finder: it joins the queue, and its output goes beside it.
    func zap(_ url: URL) {
        add([url], besideSource: true)
    }

    func openFilePicker() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.allowedContentTypes = [.image, .folder]
        if panel.runModal() == .OK { add(panel.urls) }
    }

    func pasteFromClipboard() {
        let pb = NSPasteboard.general
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            let valid = urls.flatMap(Self.images(in:))
            if !valid.isEmpty {
                add(valid)
                return
            }
        }
        if let img = NSImage(pasteboard: pb),
           let tiff = img.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let tmp = root.appendingPathComponent("clipboard-\(UUID().uuidString.prefix(8)).png")
            if (try? png.write(to: tmp, options: .atomic)) != nil {
                add([tmp])
            }
        }
    }

    /// Image files, and the images inside dropped folders (subfolders included, hidden files left out).
    /// When `besideSource` is false (Open / Drop / Paste), loads the ORIGINAL armed and waits for ZAP! (no auto-zap).
    /// When `besideSource` is true (Desktop Ray Gun shot), queues and executes immediately.
    func add(_ urls: [URL], besideSource: Bool = false) {
        let images = urls.flatMap(Self.images(in:))
        guard !images.isEmpty else {
            statusBanner = NSLocalizedString("Not an image file", comment: "")
            return
        }
        if !besideSource {
            queueTask?.cancel()
            flashTask?.cancel()
            zapGeneration &+= 1
            running = false
            for idx in items.indices where items[idx].isWorking || items[idx].isQueued {
                if let pending = items[idx].pendingUndoSnapshot, case .done = pending.state {
                    items[idx].state = .done
                } else {
                    items[idx].state = .armed
                }
                items[idx].pendingUndoSnapshot = nil
            }
            needsZap = false
            peekingOriginal = false
            showChamberFlash = false
            touchTool = .off
        }
        for url in images {
            var item = Item(source: url)
            item.original = NSImage(contentsOf: url)
            item.besideSource = besideSource
            if besideSource {
                item.pendingUndoSnapshot = ItemSnapshot(
                    state: .armed,
                    cut: nil,
                    backdrop: nil,
                    files: [],
                    result: nil,
                    flags: [],
                    area: 0,
                    scale: 0,
                    cutData: [:],
                    actionName: "Cut-out",
                    cutOptions: nil
                )
                item.state = .queued
            } else {
                item.state = .armed
            }
            items.append(item)
        }
        selection = items[items.count - images.count].id
        statusBanner = nil
        if besideSource {
            runQueue()
        } else {
            AMRaySoundEngine.shared.playClick()
        }
    }

    func markNeedsZap() {
        guard selected?.isDone == true else { return }
        needsZap = true
        statusBanner = NSLocalizedString("Parameters changed · press ZAP", comment: "")
    }

    /// What Space does in the chamber (contract §7): with a result it switches to the original and back; with none
    /// it does nothing, and it never reaches the focused button, which could be the ZAP trigger (RGA2-09, as RGB-13 in
    /// group B). Other windows (Settings, panels, the aiming Finder gun), modified Space and a focused text field keep
    /// their own Space.
    static func spaceKeyAction(isPlainSpace: Bool, inMainWindow: Bool, textHasFocus: Bool, hasResult: Bool) -> SpaceKeyAction {
        guard isPlainSpace, inMainWindow, !textHasFocus else { return .passThrough }
        return hasResult ? .toggle : .swallow
    }

    func togglePeekOriginal() {
        guard selected?.isDone == true else { return }
        peekingOriginal.toggle()
        AMRaySoundEngine.shared.playClick(pitch: peekingOriginal ? 0.96 : 1.06)
    }

    /// Runs or re-runs the full matte cut on the currently selected image (and any armed batch items) using the current Settings.
    func reprocessSelected() {
        guard let item = selected, let i = items.firstIndex(where: { $0.id == item.id }) else { return }
        queueTask?.cancel()
        zapGeneration &+= 1
        running = false
        touchTool = .off
        peekingOriginal = false
        needsZap = false
        statusBanner = nil

        for idx in items.indices where items[idx].isWorking {
            if let pending = items[idx].pendingUndoSnapshot, case .done = pending.state {
                items[idx].state = .done
            } else {
                items[idx].state = .armed
            }
            if idx != i {
                items[idx].pendingUndoSnapshot = nil
            }
        }

        if items[i].isArmed {
            for idx in items.indices where items[idx].isArmed {
                if items[idx].pendingUndoSnapshot == nil {
                    items[idx].pendingUndoSnapshot = makeSnapshot(of: items[idx], actionName: "Cut-out")
                }
                items[idx].state = .queued
                items[idx].generation &+= 1
            }
        } else {
            if items[i].isDone && items[i].pendingUndoSnapshot == nil {
                items[i].pendingUndoSnapshot = makeSnapshot(of: items[i], actionName: "Cut-out")
            }
            items[i].state = .queued
            items[i].savedTo = nil
            items[i].savedFiles = []
            items[i].besideSource = false
            // A touch-up still being worked out on the old cut is let go: it belongs to a cut that is being replaced.
            items[i].generation &+= 1
            items[i].busy = false
            items[i].pendingStrokes = []
        }
        runQueue()
    }

    /// The output formats changed (PNG / JPG / AVIF in the deck, or the JPEG background in Settings): the outputs are
    /// encoded again when they are needed (Save, Copy, a drag), and the result counts as not saved yet.
    func reencodeSelectedFormats() {
        guard let item = selected, let i = items.firstIndex(where: { $0.id == item.id }), item.isDone,
              let folder = item.cut?.deletingLastPathComponent() else { return }
        items[i].files = AppSettings.formats(in: defaults).map { folder.appendingPathComponent(Self.outputName(for: item.source, format: $0)) }
        items[i].filesStale = true
        items[i].savedTo = nil
        items[i].savedFiles = []
        if !needsZap { updateStatusBanner(for: items[i]) }
    }

    static func images(in url: URL) -> [URL] {
        func isImage(_ u: URL) -> Bool { u.isFileURL && (UTType(filenameExtension: u.pathExtension)?.conforms(to: .image) ?? false) }
        guard url.isFileURL else { return [] }
        guard (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { return isImage(url) ? [url] : [] }
        let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey],
                                                    options: [.skipsHiddenFiles, .skipsPackageDescendants])
        let files = (walker?.allObjects as? [URL] ?? []).filter(isImage)
        return files.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    /// Empties the window, cancels any active work, resets flags and cleans temporary working files.
    func clear() {
        queueTask?.cancel()
        flashTask?.cancel()
        zapGeneration &+= 1
        running = false
        needsZap = false
        peekingOriginal = false
        showChamberFlash = false
        items.removeAll()
        selection = nil
        touchTool = .off
        statusBanner = nil
        if let contents = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            for u in contents { try? FileManager.default.removeItem(at: u) }
        }
    }

    /// Stops the queue: the pictures still waiting go; the one being cut out finishes, and the finished ones stay.
    func stop() {
        let removedIDs = items.compactMap { item -> UUID? in
            if case .queued = item.state { return item.id } else { return nil }
        }
        items.removeAll { if case .queued = $0.state { return true } else { return false } }
        for id in removedIDs {
            try? FileManager.default.removeItem(at: root.appendingPathComponent(id.uuidString, isDirectory: true))
        }
        if let selection, !items.contains(where: { $0.id == selection }) { self.selection = items.last?.id }
    }

    var hasQueued: Bool { items.contains { if case .queued = $0.state { return true } else { return false } } }
    var hasUnsaved: Bool { items.contains { $0.isDone && $0.savedTo == nil } }

    private func triggerFlash() {
        flashTask?.cancel()
        flashID = UUID()
        showChamberFlash = true
        flashTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            self?.showChamberFlash = false
        }
    }

    /// One image at a time, off the main thread.
    private func runQueue() {
        guard !running else { return }
        let index: Int? = {
            if let sel = selection,
               let selIdx = items.firstIndex(where: { $0.id == sel && $0.isQueued }) {
                return selIdx
            }
            return items.firstIndex(where: { $0.isQueued })
        }()
        guard let index else { return }
        running = true
        items[index].state = .working
        let id = items[index].id, source = items[index].source
        let fromDesktopGun = items[index].besideSource
        let options = currentOptions, formats = AppSettings.formats(in: defaults), flatten = AppSettings.flatten(in: defaults)
        let provider = maskProvider
        zapGeneration &+= 1
        let myGen = zapGeneration
        // Generation-isolated subfolder guarantees a cancelled recut can never overwrite active outputs on disk.
        let folder = root
            .appendingPathComponent(id.uuidString, isDirectory: true)
            .appendingPathComponent("g\(myGen)", isDirectory: true)

        if !fromDesktopGun {
            AMRaySoundEngine.shared.playZap()
            triggerFlash()
        }

        queueTask = Task.detached(priority: .userInitiated) {
            let outcome: Result<Processed, Error> = Result {
                let r = try Matte(options: options, maskProvider: provider).process(source)
                try Task.checkCancellation()
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                var files: [URL] = []
                for f in formats {
                    try Task.checkCancellation()
                    let url = folder.appendingPathComponent(Self.outputName(for: source, format: f))
                    try Exporter.write(r.image, as: f, to: url, flatten: flatten)
                    files.append(url)
                }
                let cut = folder.appendingPathComponent(".cut.png")
                try Exporter.write(r.image, as: .png, to: cut)
                var backdrop: URL?
                if let b = r.backdrop {
                    backdrop = folder.appendingPathComponent(".backdrop.png")
                    try Exporter.write(b, as: .png, to: backdrop!)
                }
                try Task.checkCancellation()
                return Processed(result: r, preview: Self.preview(r.image), files: files, cut: cut, backdrop: backdrop,
                                 options: options)
            }
            if Task.isCancelled {
                try? FileManager.default.removeItem(at: folder)
                return
            }
            await MainActor.run { self.finish(id, generation: myGen, folder: folder, outcome: outcome) }
        }
    }

    private struct Processed {
        let result: MatteResult
        let preview: NSImage?
        let files: [URL]
        let cut: URL
        let backdrop: URL?
        let options: MatteOptions
    }

    nonisolated static func preview(_ image: RasterImage) -> NSImage? {
        image.makeCGImage().map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
    }

    private func updateStatusBanner(for item: Item) {
        let w = Int(item.result?.size.width ?? 0)
        let h = Int(item.result?.size.height ?? 0)
        if !item.filesStale, let first = item.files.first,
           let attrs = try? FileManager.default.attributesOfItem(atPath: first.path),
           let bytes = attrs[.size] as? Int {
            let kb = max(1, bytes / 1024)
            let ext = first.pathExtension.uppercased()
            statusBanner = "\(ext) · \(kb) KB"
        } else if w > 0 && h > 0 {
            statusBanner = "\(w)×\(h) px"
        }
    }

    private func finish(_ id: UUID, generation: UInt64, folder: URL, outcome: Result<Processed, Error>) {
        guard generation == zapGeneration else {
            try? FileManager.default.removeItem(at: folder)
            return
        }
        running = false
        if let i = items.firstIndex(where: { $0.id == id }) {
            let previousFolder = items[i].cut?.deletingLastPathComponent()
            let pendingSnapshot = items[i].pendingUndoSnapshot
            items[i].pendingUndoSnapshot = nil
            switch outcome {
            case .success(let p):
                let r = p.result
                items[i].cut = p.cut
                items[i].backdrop = p.backdrop
                items[i].result = p.preview
                items[i].flags = r.flags.sorted()
                items[i].area = r.area
                items[i].scale = r.scale
                items[i].files = p.files
                items[i].filesStale = false
                items[i].cutOptions = p.options
                items[i].state = .done
                // A setting changed while this cut was running: the cut used the settings it started with, so the
                // change still stands (CHANGED · ZAP, the chamber armed) instead of being wiped out.
                let stale = p.options != currentOptions
                if items[i].id == selected?.id { needsZap = stale }
                peekingOriginal = false
                lifetimeCuts += 1
                defaults.set(lifetimeCuts, forKey: Self.lifetimeKey)
                if let pendingSnapshot {
                    pushUndo(pendingSnapshot, for: i)
                }
                if stale && items[i].id == selected?.id {
                    statusBanner = NSLocalizedString("Parameters changed · press ZAP", comment: "")
                } else {
                    updateStatusBanner(for: items[i])
                }
                if let previousFolder, previousFolder.standardizedFileURL != folder.standardizedFileURL {
                    pruneUnreferencedFolders(candidates: [previousFolder], for: items[i])
                }
                // Desktop Ray Gun shots save immediately beside the original (matching all sibling Ray Guns).
                if items[i].besideSource {
                    _ = writeOutputs(for: id, to: items[i].source.deletingLastPathComponent(), playClick: false)
                }
            case .failure(let error):
                try? FileManager.default.removeItem(at: folder)
                if let pendingSnapshot {
                    switch pendingSnapshot.state {
                    case .done, .armed:
                        pushUndo(pendingSnapshot, for: i)
                    case .queued, .working, .failed:
                        break
                    }
                }
                items[i].state = .failed(error.localizedDescription)
                statusBanner = error.localizedDescription
            }
        }
        runQueue()
    }

    // MARK: Touch-up ray gun

    /// Takes away the piece of background around pixel (x, y) of the cut-out, or, with `restore`, brings back the
    /// piece of the photo there. The shot can be undone (⌘Z); the outputs are encoded again when needed.
    func shoot(_ id: UUID, x: Int, y: Int, restore: Bool) {
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].isDone, !items[i].busy,
              let cutURL = items[i].cut else { return }
        let backdropURL = items[i].backdrop
        if restore && backdropURL == nil { NSSound.beep(); return }
        let tolerance = currentOptions.backgroundTolerance
        let generation = items[i].generation
        items[i].busy = true
        Task.detached(priority: .userInitiated) {
            let outcome: Result<TouchUp?, Error> = Result {
                let img = try RasterImage.load(cutURL)
                let shot: RasterImage?
                if restore, let backdropURL {
                    shot = RayGun.restore(img, backdrop: try RasterImage.load(backdropURL), x: x, y: y, tolerance: tolerance)
                } else {
                    shot = RayGun.zap(img, x: x, y: y, tolerance: tolerance)
                }
                guard let shot else { return nil }
                return try Self.commit(shot, cut: cutURL, backdrop: restore ? nil : backdropURL)
            }
            await MainActor.run {
                self.land(id, generation: generation, outcome: outcome, actionName: restore ? "Bring Back" : "Ray Gun",
                          pitch: restore ? 0.94 : 1.10) { NSSound.beep() }
            }
        }
    }

    /// A touch-up brush stroke on the cut-out (Raybox, 19-Dec-2026), `points` in the pixels of the cut-out on screen:
    /// the erase brush takes it away (and the image is cut to the object again, as after a shot of the click gun), the
    /// restore brush paints the photo back (trimmed layout only: the square canvas has no photo behind it). The brush
    /// is as big as the one shown on that cut-out. A stroke made while another is being written waits its turn, and
    /// still lands where it was drawn (RGA2-01). The stroke can be undone (⌘Z), the outputs are encoded again when
    /// needed, and the charge stays as it was.
    func stroke(_ id: UUID, points: [CGPoint], restore: Bool, size: RayGun.BrushSize) {
        guard let i = items.firstIndex(where: { $0.id == id }), let shown = items[i].result?.size else { return }
        let radius = size.radius(width: Int(shown.width), height: Int(shown.height))
        paint(id, PendingStroke(points: points, restore: restore, radius: radius))
    }

    /// Writes a stroke now, or queues it behind the touch-up being written.
    private func paint(_ id: UUID, _ brush: PendingStroke) {
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].isDone,
              let cutURL = items[i].cut, !brush.points.isEmpty else { return }
        let backdropURL = items[i].backdrop
        if brush.restore && backdropURL == nil { return }
        if items[i].busy {
            items[i].pendingStrokes.append(brush)
            return
        }
        let generation = items[i].generation
        let restore = brush.restore
        items[i].busy = true
        Task.detached(priority: .userInitiated) {
            let outcome: Result<TouchUp?, Error> = Result {
                let img = try RasterImage.load(cutURL)
                let painted: RasterImage?
                if restore, let backdropURL {
                    painted = RayGun.restoreBrush(img, backdrop: try RasterImage.load(backdropURL), points: brush.points,
                                                  radius: brush.radius)
                } else {
                    painted = RayGun.eraseBrush(img, points: brush.points, radius: brush.radius)
                }
                guard let painted else { return nil }
                return try Self.commit(painted, cut: cutURL, backdrop: restore ? nil : backdropURL)
            }
            await MainActor.run {
                self.land(id, generation: generation, outcome: outcome, actionName: restore ? "Restore Stroke" : "Erase Stroke",
                          pitch: restore ? 0.94 : 1.10) {
                    self.statusBanner = NSLocalizedString("No pixels changed at that spot", comment: "")
                }
            }
        }
    }

    /// A touch-up written to disk: the new preview, the bytes of the files it changed, for Undo, and, when the picture
    /// was cut to the object again, where the new picture's top-left pixel was in the old one (zero otherwise).
    private struct TouchUp {
        let preview: NSImage?
        let before: [URL: Data]
        let origin: CGPoint
    }

    /// Writes a touched-up cut-out. With `backdrop` (a take-away in the trimmed layout), the picture is cut to the object
    /// again, and the photo behind with it; only then is the photo's file kept for Undo too.
    nonisolated private static func commit(_ touched: RasterImage, cut: URL, backdrop: URL?) throws -> TouchUp {
        var image = touched
        var before = [cut: try Data(contentsOf: cut)]
        var origin = CGPoint.zero
        if let backdrop {
            let again = RayGun.retrim(touched, backdrop: try RasterImage.load(backdrop))
            if again.image.width != touched.width || again.image.height != touched.height, let b = again.backdrop {
                before[backdrop] = try Data(contentsOf: backdrop)
                try Exporter.write(b, as: .png, to: backdrop)
                image = again.image
                origin = again.origin
            }
        }
        try Exporter.write(image, as: .png, to: cut)
        return TouchUp(preview: preview(image), before: before, origin: origin)
    }

    /// A touch-up comes back. It is this picture's own business: if the picture was cut again, or went back or
    /// forward in its history meanwhile, the touch-up belonged to the cut before and is let go (whoever moved the
    /// picture on also freed it); otherwise the picture is freed, whatever the batch did meanwhile (RGA-01), the step
    /// goes to Undo, and the next queued stroke follows. A touched-up result is not saved yet: the next Save takes
    /// the next free name, never over the saved file.
    private func land(_ id: UUID, generation: UInt64, outcome: Result<TouchUp?, Error>, actionName: String, pitch: Double,
                      nothingChanged: () -> Void) {
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].generation == generation else { return }
        items[i].busy = false
        guard items[i].isDone else {
            items[i].pendingStrokes = []
            return
        }
        switch outcome {
        case .success(nil):
            nothingChanged()
        case .success(let touchUp?):
            // The strokes still waiting were drawn on the picture before this step: if it was cut to the object again,
            // they move with it, and land where they were drawn on screen (RGA2-01).
            if touchUp.origin != .zero {
                for k in items[i].pendingStrokes.indices {
                    items[i].pendingStrokes[k].points = items[i].pendingStrokes[k].points.map {
                        CGPoint(x: $0.x - touchUp.origin.x, y: $0.y - touchUp.origin.y)
                    }
                }
            }
            pushUndo(makeSnapshot(of: items[i], actionName: actionName, cutData: touchUp.before), for: i)
            items[i].result = touchUp.preview
            items[i].filesStale = true
            items[i].savedTo = nil
            items[i].savedFiles = []
            AMRaySoundEngine.shared.playClick(pitch: pitch)
            updateStatusBanner(for: items[i])
        case .failure(let error):
            items[i].state = .failed(error.localizedDescription)
            items[i].pendingStrokes = []
            statusBanner = error.localizedDescription
        }
        if items[i].isDone, !items[i].pendingStrokes.isEmpty {
            paint(id, items[i].pendingStrokes.removeFirst())
        }
    }

    nonisolated private static func snapshot(_ urls: [URL]) throws -> [URL: Data] {
        var s: [URL: Data] = [:]
        for u in urls { s[u] = try Data(contentsOf: u) }
        return s
    }

    // MARK: Explicit Undo / Redo History

    private func makeSnapshot(of item: Item, actionName: String, cutData: [URL: Data]? = nil) -> ItemSnapshot {
        let bytes: [URL: Data]
        if let cutData {
            bytes = cutData
        } else if item.isDone {
            let urls = [item.cut, item.backdrop].compactMap { $0 }
            bytes = (try? Self.snapshot(urls)) ?? [:]
        } else {
            bytes = [:]
        }
        return ItemSnapshot(
            state: item.state,
            cut: item.cut,
            backdrop: item.backdrop,
            files: item.files,
            result: item.result,
            flags: item.flags,
            area: item.area,
            scale: item.scale,
            cutData: bytes,
            actionName: actionName,
            cutOptions: item.cutOptions
        )
    }

    private func referencedFolders(for item: Item) -> Set<URL> {
        var folders = Set<URL>()
        if let f = item.cut?.deletingLastPathComponent().standardizedFileURL {
            folders.insert(f)
        }
        if let f = item.pendingUndoSnapshot?.cut?.deletingLastPathComponent().standardizedFileURL {
            folders.insert(f)
        }
        for snap in item.undoStack {
            if let f = snap.cut?.deletingLastPathComponent().standardizedFileURL {
                folders.insert(f)
            }
        }
        for snap in item.redoStack {
            if let f = snap.cut?.deletingLastPathComponent().standardizedFileURL {
                folders.insert(f)
            }
        }
        return folders
    }

    private func pruneUnreferencedFolders(candidates: [URL], for item: Item) {
        let keep = referencedFolders(for: item)
        for folder in Set(candidates.map(\.standardizedFileURL)) where !keep.contains(folder) {
            try? FileManager.default.removeItem(at: folder)
        }
    }

    private func pushUndo(_ snapshot: ItemSnapshot, for index: Int) {
        var candidates = items[index].redoStack.compactMap { $0.cut?.deletingLastPathComponent() }
        items[index].redoStack.removeAll()
        items[index].undoStack.append(snapshot)
        while items[index].undoStack.count > Self.maxUndoLevels {
            let dropped = items[index].undoStack.removeFirst()
            if let folder = dropped.cut?.deletingLastPathComponent() {
                candidates.append(folder)
            }
        }
        candidates += keepHistoryInBudget(index)
        pruneUnreferencedFolders(candidates: candidates, for: items[index])
    }

    /// The copies of the cut-outs that Undo and Redo hold stay under `undoByteBudget`: past it, the oldest Undo steps
    /// go first (always keeping the last one), then the farthest Redo steps. Returns the folders the dropped steps used.
    private func keepHistoryInBudget(_ index: Int) -> [URL] {
        func bytes(_ steps: [ItemSnapshot]) -> Int { steps.reduce(0) { $0 + $1.cutData.values.reduce(0) { $0 + $1.count } } }
        var folders: [URL] = []
        while bytes(items[index].undoStack) + bytes(items[index].redoStack) > undoByteBudget {
            let dropped: ItemSnapshot
            if items[index].undoStack.count > 1 {
                dropped = items[index].undoStack.removeFirst()
            } else if !items[index].redoStack.isEmpty {
                dropped = items[index].redoStack.removeFirst()
            } else {
                break
            }
            if let folder = dropped.cut?.deletingLastPathComponent() { folders.append(folder) }
        }
        return folders
    }

    func undoSelected() {
        guard let item = selected, let i = items.firstIndex(where: { $0.id == item.id }) else { return }
        if items[i].busy || items[i].isWorking || items[i].isQueued || running {
            NSSound.beep()
            return
        }
        guard let target = items[i].undoStack.popLast() else { return }

        let wasFailed = (items[i].failureMessage != nil)
        let current = wasFailed ? nil : makeSnapshot(of: items[i], actionName: target.actionName)
        guard applySnapshot(target, to: i) else {
            items[i].undoStack.append(target)
            NSSound.beep()
            return
        }
        if let current {
            items[i].redoStack.append(current)
        }
        var candidates: [URL] = []
        while items[i].redoStack.count > Self.maxUndoLevels {
            let dropped = items[i].redoStack.removeFirst()
            if let folder = dropped.cut?.deletingLastPathComponent() {
                candidates.append(folder)
            }
        }
        candidates += keepHistoryInBudget(i)
        pruneUnreferencedFolders(candidates: candidates, for: items[i])
        AMRaySoundEngine.shared.playClick(pitch: 0.94)
    }

    func redoSelected() {
        guard let item = selected, let i = items.firstIndex(where: { $0.id == item.id }) else { return }
        if items[i].busy || items[i].isWorking || items[i].isQueued || running {
            NSSound.beep()
            return
        }
        guard let target = items[i].redoStack.popLast() else { return }

        let wasFailed = (items[i].failureMessage != nil)
        let current = wasFailed ? nil : makeSnapshot(of: items[i], actionName: target.actionName)
        guard applySnapshot(target, to: i) else {
            items[i].redoStack.append(target)
            NSSound.beep()
            return
        }
        if let current {
            items[i].undoStack.append(current)
        }
        var candidates: [URL] = []
        while items[i].undoStack.count > Self.maxUndoLevels {
            let dropped = items[i].undoStack.removeFirst()
            if let folder = dropped.cut?.deletingLastPathComponent() {
                candidates.append(folder)
            }
        }
        candidates += keepHistoryInBudget(i)
        pruneUnreferencedFolders(candidates: candidates, for: items[i])
        AMRaySoundEngine.shared.playClick(pitch: 1.06)
    }

    private func applySnapshot(_ target: ItemSnapshot, to index: Int) -> Bool {
        switch target.state {
        case .armed:
            items[index].state = .armed
            items[index].cut = nil
            items[index].backdrop = nil
            items[index].files = []
            items[index].result = nil
            items[index].flags = []
            items[index].area = 0
            items[index].scale = 0
            items[index].savedTo = nil
            items[index].savedFiles = []
            items[index].cutOptions = nil
            items[index].filesStale = false
            items[index].generation &+= 1
            items[index].pendingStrokes = []
            touchTool = .off
            peekingOriginal = false
            needsZap = false
            statusBanner = nil
            return true

        case .done:
            guard let cutURL = target.cut else { return false }
            let folder = cutURL.deletingLastPathComponent()
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                for (url, data) in target.cutData {
                    try data.write(to: url, options: .atomic)
                }
                let preview = try target.result ?? Self.preview(RasterImage.load(cutURL))
                items[index].cut = cutURL
                items[index].backdrop = target.backdrop
                // The outputs are encoded again when needed (Save, Copy, a drag), not on every step back or forward.
                items[index].files = AppSettings.formats(in: defaults).map {
                    folder.appendingPathComponent(Self.outputName(for: items[index].source, format: $0))
                }
                items[index].filesStale = true
                items[index].result = preview
                items[index].flags = target.flags
                items[index].area = target.area
                items[index].scale = target.scale
                items[index].cutOptions = target.cutOptions
                items[index].state = .done
                items[index].generation &+= 1
                items[index].pendingStrokes = []
                // Another state of the result: not saved yet, and a Save never writes over the file saved before.
                items[index].savedTo = nil
                items[index].savedFiles = []
                peekingOriginal = false
                needsZap = false
                updateStatusBanner(for: items[index])
                return true
            } catch {
                statusBanner = error.localizedDescription
                return false
            }

        case .queued, .working, .failed:
            return false
        }
    }

    // MARK: Clipboard & Saving (unified Ray Guns arsenal standard)

    /// The output files of picture `index`, encoded again from the cut-out if a touch-up, Undo/Redo or another choice
    /// of formats left them behind. Encoding happens here, when an output is needed, not on every stroke (RGA-06).
    @discardableResult
    private func ensureEncoded(_ index: Int) -> Bool {
        guard items[index].isDone, let cutURL = items[index].cut else { return false }
        let formats = AppSettings.formats(in: defaults)
        let folder = cutURL.deletingLastPathComponent()
        let wanted = formats.map { folder.appendingPathComponent(Self.outputName(for: items[index].source, format: $0)) }
        guard items[index].filesStale || items[index].files != wanted else { return true }
        do {
            let image = try RasterImage.load(cutURL)
            let flatten = AppSettings.flatten(in: defaults)
            for (format, url) in zip(formats, wanted) { try Exporter.write(image, as: format, to: url, flatten: flatten) }
            items[index].files = wanted
            items[index].filesStale = false
            return true
        } catch {
            statusBanner = String(format: NSLocalizedString("Error saving: %@", comment: ""), error.localizedDescription)
            return false
        }
    }

    /// The first output file of a picture, encoded and ready, for dragging it out.
    func outputForDrag(_ id: UUID) -> URL? {
        guard let i = items.firstIndex(where: { $0.id == id }), ensureEncoded(i) else { return nil }
        return items[i].files.first
    }

    /// The app's output name: `<original>-automatte.<ext>` (contract §4).
    nonisolated static func outputName(for source: URL, format: OutputFormat) -> String {
        OutputNaming.baseName(of: source.lastPathComponent) + "-automatte." + format.fileExtension
    }

    func copyCurrentToClipboard() {
        guard let item = selected, let i = items.firstIndex(where: { $0.id == item.id }), item.isDone,
              ensureEncoded(i) else { return }
        guard let url = items[i].files.first, let img = NSImage(contentsOf: url) ?? item.result else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([img])
        AMRaySoundEngine.shared.playClick(pitch: 1.15)
        statusBanner = NSLocalizedString("Copied to Clipboard", comment: "")
    }

    /// Standard Ray Guns save action:
    /// - If already saved, reveals in Finder.
    /// - With ⌥ Option held (or pasted clipboard image in temp dir), opens Save As…
    /// - Otherwise saves directly beside the original image without overwriting it.
    func saveCurrent() {
        guard let item = selected, item.isDone else { return }
        if item.savedTo != nil && !item.savedFiles.isEmpty {
            revealInFinder(item.id)
            return
        }
        if NSEvent.modifierFlags.contains(.option) {
            saveCurrentAs()
            return
        }
        let tmpPath = FileManager.default.temporaryDirectory.standardizedFileURL.path
        if item.source.standardizedFileURL.path.hasPrefix(tmpPath) {
            saveCurrentAs()
            return
        }
        _ = writeOutputs(for: item.id, to: item.source.deletingLastPathComponent(), playClick: true)
    }

    func saveCurrentAs() {
        guard let selectedItem = selected, let i = items.firstIndex(where: { $0.id == selectedItem.id }),
              selectedItem.isDone, ensureEncoded(i) else { return }
        let item = items[i]
        guard !item.files.isEmpty else { return }
        let tmpPath = FileManager.default.temporaryDirectory.standardizedFileURL.path
        let sourceFolder: URL? = item.source.standardizedFileURL.path.hasPrefix(tmpPath)
            ? nil
            : item.source.deletingLastPathComponent()
        if item.files.count == 1, let file = item.files.first {
            let panel = NSSavePanel()
            if let sourceFolder {
                panel.directoryURL = sourceFolder
            }
            if let ut = UTType(filenameExtension: file.pathExtension) {
                panel.allowedContentTypes = [ut]
            }
            panel.nameFieldStringValue = file.lastPathComponent
            if panel.runModal() == .OK, let dst = panel.url {
                do {
                    let data = try Data(contentsOf: file)
                    try data.write(to: dst, options: .atomic)
                    if let i = items.firstIndex(where: { $0.id == item.id }) {
                        items[i].savedTo = dst.deletingLastPathComponent()
                        items[i].savedFiles = [dst]
                    }
                    AMRaySoundEngine.shared.playClick(pitch: 1.12)
                    statusBanner = String(format: NSLocalizedString("Saved: %@", comment: ""), dst.lastPathComponent)
                } catch {
                    statusBanner = String(format: NSLocalizedString("Error saving: %@", comment: ""), error.localizedDescription)
                }
            }
        } else {
            let panel = NSOpenPanel()
            if let sourceFolder {
                panel.directoryURL = sourceFolder
            }
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.canCreateDirectories = true
            panel.prompt = NSLocalizedString("Save", comment: "")
            panel.message = NSLocalizedString("Choose folder to save outputs", comment: "")
            if panel.runModal() == .OK, let folder = panel.url {
                _ = writeOutputs(for: item.id, to: folder, playClick: true)
            }
        }
    }

    func saveAll() {
        let tmpPath = FileManager.default.temporaryDirectory.standardizedFileURL.path
        var savedCount = 0
        for item in items where item.isDone && item.savedTo == nil {
            if item.source.standardizedFileURL.path.hasPrefix(tmpPath) { continue }
            if writeOutputs(for: item.id, to: item.source.deletingLastPathComponent(), playClick: false) {
                savedCount += 1
            }
        }
        if savedCount > 0 {
            AMRaySoundEngine.shared.playClick(pitch: 1.12)
        }
    }

    /// Writes the outputs into `folder` (usually beside the original), as `<original>-automatte.<ext>`, or with `-2`,
    /// `-3`, … when that name is taken: never over the original or any file already there, ours included.
    @discardableResult
    private func writeOutputs(for id: UUID, to folder: URL, playClick: Bool) -> Bool {
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].isDone, ensureEncoded(i) else { return false }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var saved: [URL] = []
            for file in items[i].files {
                let target = Self.uniqueDestinationURL(for: file, in: folder, avoidingSource: items[i].source)
                let data = try Data(contentsOf: file)
                try data.write(to: target, options: .atomic)
                saved.append(target)
            }
            items[i].savedTo = folder
            items[i].savedFiles = saved
            if playClick { AMRaySoundEngine.shared.playClick(pitch: 1.12) }
            if let first = saved.first {
                statusBanner = String(format: NSLocalizedString("Saved: %@", comment: ""), first.lastPathComponent)
            }
            return true
        } catch {
            items[i].state = .failed(error.localizedDescription)
            statusBanner = String(format: NSLocalizedString("Error saving: %@", comment: ""), error.localizedDescription)
            return false
        }
    }

    private static func uniqueDestinationURL(for file: URL, in folder: URL, avoidingSource source: URL) -> URL {
        let fm = FileManager.default
        let stem = file.deletingPathExtension().lastPathComponent
        let ext = file.pathExtension
        let srcPath = source.standardizedFileURL.path.lowercased()

        let candidate0 = folder.appendingPathComponent("\(stem).\(ext)")
        if candidate0.standardizedFileURL.path.lowercased() != srcPath && !fm.fileExists(atPath: candidate0.path) {
            return candidate0
        }
        var n = 2
        while true {
            let cand = folder.appendingPathComponent("\(stem)-\(n).\(ext)")
            if cand.standardizedFileURL.path.lowercased() != srcPath && !fm.fileExists(atPath: cand.path) {
                return cand
            }
            n += 1
        }
    }

    func revealInFinder(_ id: UUID) {
        guard let item = items.first(where: { $0.id == id }), !item.savedFiles.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(item.savedFiles)
    }
}
