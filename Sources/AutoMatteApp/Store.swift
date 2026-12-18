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
    /// A ray gun shot or re-encode is being worked out.
    var busy = false
    /// Shot with the gun in the Finder: the output goes beside the picture as soon as it is cut.
    var besideSource = false
    /// Where the outputs were saved, under the names they got there.
    var savedFiles: [URL] = []
    /// Per-item Undo/Redo stacks (capped at `Store.maxUndoLevels`).
    var undoStack: [ItemSnapshot] = []
    var redoStack: [ItemSnapshot] = []
    /// Pre-cut snapshot captured when queueing a cut/recut so `finish()` pushes it on success.
    var pendingUndoSnapshot: ItemSnapshot?

    var isArmed: Bool { if case .armed = state { return true } else { return false } }
    var isQueued: Bool { if case .queued = state { return true } else { return false } }
    var isDone: Bool { if case .done = state { return true } else { return false } }
    var isWorking: Bool { if case .working = state { return true } else { return false } }
    var failureMessage: String? { if case .failed(let msg) = state { return msg } else { return nil } }
}

@MainActor
final class Store: ObservableObject {
    @Published var items: [Item] = []
    @Published var selection: UUID?
    /// The ray gun is in hand: a click on the result shoots instead of dragging it out.
    @Published var rayGun = false
    @Published var statusBanner: String?
    @Published var needsZap = false
    @Published var peekingOriginal = false
    @Published var showChamberFlash = false
    @Published var flashID = UUID()
    @Published var lifetimeCuts: Int = UserDefaults.standard.integer(forKey: "automatte.lifetime")

    private var running = false
    private var zapGeneration: UInt64 = 0
    private var reencodeGeneration: UInt64 = 0
    private var queueTask: Task<Void, Never>?
    private var reencodeTask: Task<Void, Never>?
    private var reencodingItemID: UUID?
    private var flashTask: Task<Void, Never>?

    var selected: Item? { items.first { $0.id == selection } ?? items.last }
    var canZap: Bool { selected != nil }

    static let maxUndoLevels = 15
    static let workRoot = FileManager.default.temporaryDirectory.appendingPathComponent("AutoMatte", isDirectory: true)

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
            try? FileManager.default.createDirectory(at: Self.workRoot, withIntermediateDirectories: true)
            let tmp = Self.workRoot.appendingPathComponent("clipboard-\(UUID().uuidString.prefix(8)).png")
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
            reencodeTask?.cancel()
            flashTask?.cancel()
            zapGeneration &+= 1
            reencodeGeneration &+= 1
            running = false
            reencodingItemID = nil
            for idx in items.indices {
                if items[idx].isWorking || items[idx].isQueued {
                    if let pending = items[idx].pendingUndoSnapshot, case .done = pending.state {
                        items[idx].state = .done
                    } else {
                        items[idx].state = .armed
                    }
                    items[idx].pendingUndoSnapshot = nil
                }
                items[idx].busy = false
            }
            needsZap = false
            peekingOriginal = false
            showChamberFlash = false
            rayGun = false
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
                    actionName: "Cut-out"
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

    func togglePeekOriginal() {
        guard selected?.isDone == true else { return }
        peekingOriginal.toggle()
        AMRaySoundEngine.shared.playClick(pitch: peekingOriginal ? 0.96 : 1.06)
    }

    /// Runs or re-runs the full matte cut on the currently selected image (and any armed batch items) using the current Settings.
    func reprocessSelected() {
        guard let item = selected, let i = items.firstIndex(where: { $0.id == item.id }) else { return }
        queueTask?.cancel()
        reencodeTask?.cancel()
        zapGeneration &+= 1
        reencodeGeneration &+= 1
        running = false
        rayGun = false
        peekingOriginal = false
        needsZap = false
        statusBanner = nil

        reencodingItemID = nil
        for idx in items.indices {
            if items[idx].isWorking {
                if let pending = items[idx].pendingUndoSnapshot, case .done = pending.state {
                    items[idx].state = .done
                } else {
                    items[idx].state = .armed
                }
                if idx != i {
                    items[idx].pendingUndoSnapshot = nil
                }
            }
            items[idx].busy = false
        }

        if items[i].isArmed {
            for idx in items.indices where items[idx].isArmed {
                if items[idx].pendingUndoSnapshot == nil {
                    items[idx].pendingUndoSnapshot = makeSnapshot(of: items[idx], actionName: "Cut-out")
                }
                items[idx].state = .queued
            }
        } else {
            if items[i].isDone && items[i].pendingUndoSnapshot == nil {
                items[i].pendingUndoSnapshot = makeSnapshot(of: items[i], actionName: "Cut-out")
            }
            items[i].state = .queued
            items[i].savedTo = nil
            items[i].savedFiles = []
            items[i].besideSource = false
            items[i].busy = false
        }
        runQueue()
    }

    /// Re-encodes outputs from the existing cut when the user toggles PNG / JPG / AVIF in the control deck or Settings.
    /// Uses generation tracking + cancellation so rapid clicks never get dropped while busy.
    func reencodeSelectedFormats() {
        guard let item = selected, let i = items.firstIndex(where: { $0.id == item.id }),
              item.isDone, !(item.busy && reencodingItemID != item.id), let cutURL = item.cut else { return }
        reencodeTask?.cancel()
        reencodeGeneration &+= 1
        let myGen = reencodeGeneration
        let id = item.id, source = item.source
        if let prevID = reencodingItemID, prevID != id,
           let prevIdx = items.firstIndex(where: { $0.id == prevID }) {
            items[prevIdx].busy = false
        }
        reencodingItemID = id
        let formats = AppSettings.formats, flatten = AppSettings.flatten
        let folder = cutURL.deletingLastPathComponent()
        let myZapGen = zapGeneration
        items[i].busy = true
        reencodeTask = Task.detached(priority: .userInitiated) {
            let outcome: Result<[URL], Error> = Result {
                try Task.checkCancellation()
                let image = try RasterImage.load(cutURL)
                try Task.checkCancellation()
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                var files: [URL] = []
                for f in formats {
                    try Task.checkCancellation()
                    let url = folder.appendingPathComponent(OutputNaming.outputName(for: source, format: f))
                    try Exporter.write(image, as: f, to: url, flatten: flatten)
                    files.append(url)
                }
                try Task.checkCancellation()
                let keepNames = Set(files.map(\.lastPathComponent) + [".cut.png", ".backdrop.png"])
                if let existing = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
                    for u in existing where !keepNames.contains(u.lastPathComponent) {
                        try? FileManager.default.removeItem(at: u)
                    }
                }
                return files
            }
            await MainActor.run {
                guard myGen == self.reencodeGeneration, myZapGen == self.zapGeneration, !Task.isCancelled else { return }
                self.reencodingItemID = nil
                guard let idx = self.items.firstIndex(where: { $0.id == id }) else { return }
                self.items[idx].busy = false
                guard self.items[idx].isDone else { return }
                if case .success(let files) = outcome {
                    self.items[idx].files = files
                    self.items[idx].savedTo = nil
                    self.items[idx].savedFiles = []
                    if !self.needsZap {
                        self.updateStatusBanner(for: self.items[idx])
                    }
                }
            }
        }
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
        reencodeTask?.cancel()
        flashTask?.cancel()
        zapGeneration &+= 1
        reencodeGeneration &+= 1
        running = false
        reencodingItemID = nil
        needsZap = false
        peekingOriginal = false
        showChamberFlash = false
        items.removeAll()
        selection = nil
        rayGun = false
        statusBanner = nil
        if let contents = try? FileManager.default.contentsOfDirectory(at: Self.workRoot, includingPropertiesForKeys: nil) {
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
            try? FileManager.default.removeItem(at: Self.workRoot.appendingPathComponent(id.uuidString, isDirectory: true))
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
        let options = AppSettings.options, formats = AppSettings.formats, flatten = AppSettings.flatten
        zapGeneration &+= 1
        let myGen = zapGeneration
        // Generation-isolated subfolder guarantees a cancelled recut can never overwrite active outputs on disk.
        let folder = Self.workRoot
            .appendingPathComponent(id.uuidString, isDirectory: true)
            .appendingPathComponent("g\(myGen)", isDirectory: true)

        if !fromDesktopGun {
            AMRaySoundEngine.shared.playZap()
            triggerFlash()
        }

        queueTask = Task.detached(priority: .userInitiated) {
            let outcome: Result<Processed, Error> = Result {
                let r = try Matte(options: options).process(source)
                try Task.checkCancellation()
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                var files: [URL] = []
                for f in formats {
                    try Task.checkCancellation()
                    let url = folder.appendingPathComponent(OutputNaming.outputName(for: source, format: f))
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
                return Processed(result: r, preview: Self.preview(r.image), files: files, cut: cut, backdrop: backdrop)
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
    }

    nonisolated static func preview(_ image: RasterImage) -> NSImage? {
        image.makeCGImage().map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
    }

    private func updateStatusBanner(for item: Item) {
        let w = Int(item.result?.size.width ?? 0)
        let h = Int(item.result?.size.height ?? 0)
        if let first = item.files.first,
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
                items[i].state = .done
                needsZap = false
                peekingOriginal = false
                lifetimeCuts += 1
                UserDefaults.standard.set(lifetimeCuts, forKey: "automatte.lifetime")
                if let pendingSnapshot {
                    pushUndo(pendingSnapshot, for: i)
                }
                updateStatusBanner(for: items[i])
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
    /// piece of the photo there. The outputs are written again (and updated on disk if already saved), and the
    /// shot can be undone (⌘Z).
    func shoot(_ id: UUID, x: Int, y: Int, restore: Bool) {
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].isDone, !items[i].busy,
              let cutURL = items[i].cut else { return }
        let backdropURL = items[i].backdrop
        if restore && backdropURL == nil { NSSound.beep(); return }
        let files = items[i].files, flatten = AppSettings.flatten
        let tolerance = AppSettings.options.backgroundTolerance
        let myGen = zapGeneration
        items[i].busy = true
        Task.detached(priority: .userInitiated) {
            let outcome: Result<(NSImage?, [URL: Data])?, Error> = Result {
                let img = try RasterImage.load(cutURL)
                let shot: RasterImage?
                if restore, let backdropURL {
                    shot = RayGun.restore(img, backdrop: try RasterImage.load(backdropURL), x: x, y: y, tolerance: tolerance)
                } else {
                    shot = RayGun.zap(img, x: x, y: y, tolerance: tolerance)
                }
                guard var shot else { return nil }
                let before = try Self.snapshot([cutURL] + [backdropURL].compactMap { $0 })
                if !restore, let backdropURL {
                    let again = RayGun.retrim(shot, backdrop: try RasterImage.load(backdropURL))
                    shot = again.image
                    if let b = again.backdrop { try Exporter.write(b, as: .png, to: backdropURL) }
                }
                try Self.write(shot, cut: cutURL, files: files, flatten: flatten)
                return (Self.preview(shot), before)
            }
            await MainActor.run {
                // Ignore stale touch-up result if a full recut superseded this generation (before clearing busy!).
                guard myGen == self.zapGeneration else { return }
                guard let i = self.items.firstIndex(where: { $0.id == id }) else { return }
                self.items[i].busy = false
                guard self.items[i].isDone else { return }
                switch outcome {
                case .success(nil):
                    NSSound.beep()
                case .success(let (preview, before)?):
                    let snap = self.makeSnapshot(
                        of: self.items[i],
                        actionName: restore ? "Bring Back" : "Ray Gun",
                        cutData: before
                    )
                    self.pushUndo(snap, for: i)
                    self.items[i].result = preview
                    AMRaySoundEngine.shared.playClick(pitch: restore ? 0.94 : 1.10)
                    if let folder = self.items[i].savedTo {
                        _ = self.writeOutputs(for: id, to: folder, playClick: false)
                    } else {
                        self.updateStatusBanner(for: self.items[i])
                    }
                case .failure(let error):
                    self.items[i].state = .failed(error.localizedDescription)
                    self.statusBanner = error.localizedDescription
                }
            }
        }
    }

    nonisolated private static func write(_ image: RasterImage, cut: URL, files: [URL], flatten: SIMD3<Float>) throws {
        try Exporter.write(image, as: .png, to: cut)
        for file in files {
            let format = OutputFormat.allCases.first { $0.fileExtension == file.pathExtension } ?? .png
            try Exporter.write(image, as: format, to: file, flatten: flatten)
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
            actionName: actionName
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
        pruneUnreferencedFolders(candidates: candidates, for: items[index])
    }

    func undoSelected() {
        guard let item = selected, let i = items.firstIndex(where: { $0.id == item.id }) else { return }
        if items[i].busy || items[i].isWorking || items[i].isQueued || running {
            NSSound.beep()
            return
        }
        guard let target = items[i].undoStack.popLast() else { return }
        if reencodingItemID == items[i].id {
            reencodeTask?.cancel()
            reencodeGeneration &+= 1
            reencodingItemID = nil
        }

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
        if reencodingItemID == items[i].id {
            reencodeTask?.cancel()
            reencodeGeneration &+= 1
            reencodingItemID = nil
        }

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
            rayGun = false
            peekingOriginal = false
            needsZap = false
            statusBanner = nil
            return true

        case .done:
            guard let cutURL = target.cut else { return false }
            let folder = cutURL.deletingLastPathComponent()
            let previousCutFolder = items[index].cut?.deletingLastPathComponent().standardizedFileURL
            let sameCutFolder = (previousCutFolder == folder.standardizedFileURL)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                for (url, data) in target.cutData {
                    try data.write(to: url, options: .atomic)
                }
                let image = try RasterImage.load(cutURL)
                let formats = AppSettings.formats
                let flatten = AppSettings.flatten
                var files: [URL] = []
                for f in formats {
                    let url = folder.appendingPathComponent(OutputNaming.outputName(for: items[index].source, format: f))
                    try Exporter.write(image, as: f, to: url, flatten: flatten)
                    files.append(url)
                }
                let keepNames = Set(files.map(\.lastPathComponent) + [".cut.png", ".backdrop.png"])
                if let existing = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
                    for u in existing where !keepNames.contains(u.lastPathComponent) {
                        try? FileManager.default.removeItem(at: u)
                    }
                }
                items[index].cut = cutURL
                items[index].backdrop = target.backdrop
                items[index].files = files
                items[index].result = target.result ?? Self.preview(image)
                items[index].flags = target.flags
                items[index].area = target.area
                items[index].scale = target.scale
                items[index].state = .done
                peekingOriginal = false
                needsZap = false
                if sameCutFolder, let savedFolder = items[index].savedTo {
                    _ = writeOutputs(for: items[index].id, to: savedFolder, playClick: false)
                } else {
                    items[index].savedTo = nil
                    items[index].savedFiles = []
                    updateStatusBanner(for: items[index])
                }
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

    func copyCurrentToClipboard() {
        guard let item = selected, item.isDone, let url = item.files.first, let img = NSImage(contentsOf: url) ?? item.result else { return }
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
        guard let item = selected, item.isDone, !item.files.isEmpty else { return }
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

    /// Writes outputs into `folder` (typically beside the original). Never overwrites the original or any
    /// unrelated pre-existing file; updates our own previously-saved files atomically after Touch-Up edits.
    @discardableResult
    private func writeOutputs(for id: UUID, to folder: URL, playClick: Bool) -> Bool {
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].isDone else { return false }
        let updatingOwnSave = (items[i].savedTo == folder && !items[i].savedFiles.isEmpty)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var saved: [URL] = []
            for file in items[i].files {
                let target: URL
                if updatingOwnSave,
                   let existing = items[i].savedFiles.first(where: { $0.pathExtension.lowercased() == file.pathExtension.lowercased() }) {
                    target = existing
                } else {
                    target = Self.uniqueDestinationURL(for: file, in: folder, avoidingSource: items[i].source)
                }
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
        let candidate1 = folder.appendingPathComponent("\(stem)-AutoMatte.\(ext)")
        if candidate1.standardizedFileURL.path.lowercased() != srcPath && !fm.fileExists(atPath: candidate1.path) {
            return candidate1
        }
        var n = 2
        while true {
            let cand = folder.appendingPathComponent("\(stem)-AutoMatte-\(n).\(ext)")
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
