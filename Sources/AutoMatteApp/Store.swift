import AppKit
import AutoMatteCore
import SwiftUI
import UniformTypeIdentifiers

/// One dropped picture and what became of it.
struct Item: Identifiable {
    enum State {
        case queued
        case working
        case done
        case failed(String)
    }

    let id = UUID()
    let source: URL
    var original: NSImage?
    var state: State = .queued
    /// The cut-out, for the preview.
    var result: NSImage?
    var flags: [MatteResult.Flag] = []
    var area: Double = 0
    var scale: Double = 0
    /// SKU typed by the user (only offered when the file name does not start with one).
    var sku = ""
    /// The encoded outputs in this item's working folder, named as they will be saved.
    var files: [URL] = []
    var savedTo: URL?
    /// The cut-out with its alpha (whatever the output formats), and the photo in the same geometry (trimmed layout
    /// only): what the ray gun shoots at and brings back from.
    var cut: URL?
    var backdrop: URL?
    /// A ray gun shot is being worked out.
    var busy = false
    /// Shot with the gun in the Finder: the PNG goes beside the picture, as soon as it is cut.
    var besideSource = false
    /// Where the outputs were saved, under the names they got there.
    var savedFiles: [URL] = []

    var hasSkuInName: Bool { OutputNaming.sku(in: source.lastPathComponent) != nil }
    var isDone: Bool { if case .done = state { return true } else { return false } }
}

@MainActor
final class Store: ObservableObject {
    @Published var items: [Item] = []
    @Published var selection: UUID?
    /// The ray gun is in hand: a click on the result shoots instead of dragging it out.
    @Published var rayGun = false
    private var running = false

    var selected: Item? { items.first { $0.id == selection } ?? items.last }

    static let workRoot = FileManager.default.temporaryDirectory.appendingPathComponent("AutoMatte", isDirectory: true)

    /// A picture shot with the gun in the Finder: it joins the queue, and its PNG goes beside it.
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
            add(urls)
            return
        }
        if let tiff = pb.data(forType: .tiff),
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? FileManager.default.createDirectory(at: Self.workRoot, withIntermediateDirectories: true)
            let tmp = Self.workRoot.appendingPathComponent("clipboard-\(Int(Date().timeIntervalSince1970)).png")
            if (try? png.write(to: tmp)) != nil {
                add([tmp])
            }
        }
    }

    /// Image files, and the images inside dropped folders (subfolders included, hidden files left out).
    func add(_ urls: [URL], besideSource: Bool = false) {
        let images = urls.flatMap(Self.images(in:))
        guard !images.isEmpty else { return }
        for url in images {
            var item = Item(source: url)
            item.original = NSImage(contentsOf: url)
            item.besideSource = besideSource
            items.append(item)
        }
        selection = items[items.count - images.count].id
        runQueue()
    }

    static func images(in url: URL) -> [URL] {
        func isImage(_ u: URL) -> Bool { UTType(filenameExtension: u.pathExtension)?.conforms(to: .image) ?? false }
        guard (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { return isImage(url) ? [url] : [] }
        let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey],
                                                    options: [.skipsHiddenFiles, .skipsPackageDescendants])
        let files = (walker?.allObjects as? [URL] ?? []).filter(isImage)
        return files.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    /// Empties the window, also while a picture is being cut out: its result is simply dropped when it arrives.
    func clear() {
        items.removeAll()
        selection = nil
        if !running { try? FileManager.default.removeItem(at: Self.workRoot) }
    }

    /// Stops the queue: the pictures still waiting go; the one being cut out finishes, and the finished ones stay.
    func stop() {
        items.removeAll { if case .queued = $0.state { return true } else { return false } }
        if let selection, !items.contains(where: { $0.id == selection }) { self.selection = items.last?.id }
    }

    var hasQueued: Bool { items.contains { if case .queued = $0.state { return true } else { return false } } }
    var hasUnsaved: Bool { items.contains { $0.isDone && $0.savedTo == nil } }

    /// One image at a time, off the main thread.
    private func runQueue() {
        guard !running, let index = items.firstIndex(where: { if case .queued = $0.state { return true } else { return false } }) else { return }
        running = true
        items[index].state = .working
        let id = items[index].id, source = items[index].source
        let options = AppSettings.options, formats = AppSettings.formats, flatten = AppSettings.flatten
        let folder = Self.workRoot.appendingPathComponent(id.uuidString, isDirectory: true)
        Task.detached(priority: .userInitiated) {
            let outcome: Result<Processed, Error> = Result {
                let r = try Matte(options: options).process(source)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                var files: [URL] = []
                for f in formats {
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
                return Processed(result: r, preview: Self.preview(r.image), files: files, cut: cut, backdrop: backdrop)
            }
            await MainActor.run { self.finish(id, outcome) }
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

    private func finish(_ id: UUID, _ outcome: Result<Processed, Error>) {
        running = false
        if let i = items.firstIndex(where: { $0.id == id }) {
            switch outcome {
            case .success(let p):
                let r = p.result, preview = p.preview, files = p.files
                items[i].cut = p.cut
                items[i].backdrop = p.backdrop
                items[i].result = preview
                items[i].flags = r.flags.sorted()
                items[i].area = r.area
                items[i].scale = r.scale
                items[i].files = files
                items[i].state = .done
                // A name without a SKU waits for one to be typed (or for Save, which keeps the base name).
                // And an image marked "Check" waits to be looked at.
                if items[i].besideSource {
                    save(id, to: items[i].source.deletingLastPathComponent())
                } else if AppSettings.autoSave && items[i].hasSkuInName && items[i].flags.isEmpty {
                    save(id)
                }
            case .failure(let error):
                items[i].state = .failed("\(error)")
            }
        }
        runQueue()
    }

    // MARK: The ray gun

    /// Takes away the piece of background around pixel (x, y) of the cut-out, or, with `restore`, brings back the
    /// piece of the photo there. The outputs are written again (and saved again if they had been saved), and the
    /// shot can be undone (⌘Z).
    func shoot(_ id: UUID, x: Int, y: Int, restore: Bool, undoManager: UndoManager?) {
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].isDone, !items[i].busy,
              let cutURL = items[i].cut else { return }
        let backdropURL = items[i].backdrop
        if restore && backdropURL == nil { NSSound.beep(); return }
        let files = items[i].files, flatten = AppSettings.flatten
        let tolerance = AppSettings.options.backgroundTolerance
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
                // Trimmed layout: what the shot took away leaves no space around the object.
                if !restore, let backdropURL {
                    let again = RayGun.retrim(shot, backdrop: try RasterImage.load(backdropURL))
                    shot = again.image
                    if let b = again.backdrop { try Exporter.write(b, as: .png, to: backdropURL) }
                }
                try Self.write(shot, cut: cutURL, files: files, flatten: flatten)
                return (Self.preview(shot), before)
            }
            await MainActor.run {
                guard let i = self.items.firstIndex(where: { $0.id == id }) else { return }
                self.items[i].busy = false
                switch outcome {
                case .success(nil):
                    NSSound.beep()   // nothing there to shoot at
                case .success(let (preview, before)?):
                    self.items[i].result = preview
                    self.registerUndo(id, before, undoManager, name: restore ? "Bring Back" : "Ray Gun")
                    if self.items[i].savedTo != nil { self.save(id) }
                case .failure(let error):
                    self.items[i].state = .failed(error.localizedDescription)
                }
            }
        }
    }

    /// The cut-out, and every output made again from it (under the names they have now: the SKU may have changed).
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

    /// Puts the cut-out (and the backdrop) back as they were, makes the outputs again from it, and offers the way
    /// back again (redo).
    private func put(_ id: UUID, _ snapshot: [URL: Data], _ undoManager: UndoManager?, name: String) {
        guard let i = items.firstIndex(where: { $0.id == id }), let cutURL = items[i].cut else { return }
        // A shot still being worked out would write over what is put back.
        guard !items[i].busy else { NSSound.beep(); return }
        guard let now = try? Self.snapshot(Array(snapshot.keys)) else { return }
        do {
            for (url, data) in snapshot { try data.write(to: url, options: .atomic) }
            let image = try RasterImage.load(cutURL)
            try Self.write(image, cut: cutURL, files: items[i].files, flatten: AppSettings.flatten)
            items[i].result = Self.preview(image)
            items[i].state = .done
        } catch {
            items[i].state = .failed(error.localizedDescription)
            return
        }
        registerUndo(id, now, undoManager, name: name)
        if items[i].savedTo != nil { save(id) }
    }

    private func registerUndo(_ id: UUID, _ snapshot: [URL: Data], _ undoManager: UndoManager?, name: String) {
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] store in
            MainActor.assumeIsolated { store.put(id, snapshot, undoManager, name: name) }
        }
        undoManager?.setActionName(NSLocalizedString(name, comment: "ray gun undo"))
    }

    /// Keeps the SKU as it is typed, and renames the outputs after it (a file that cannot be renamed keeps its name).
    func setSku(_ sku: String, for id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].sku = sku
        let source = items[i].source
        items[i].files = items[i].files.map { url in
            let format = OutputFormat.allCases.first { $0.fileExtension == url.pathExtension } ?? .png
            let renamed = url.deletingLastPathComponent().appendingPathComponent(OutputNaming.outputName(for: source, sku: sku, format: format))
            guard renamed != url else { return url }
            do { try FileManager.default.moveItem(at: url, to: renamed); return renamed } catch { return url }
        }
    }

    /// Saves every finished picture not saved yet, the ones marked Check included: the user has looked at them.
    func saveAll() {
        for item in items where item.isDone && item.savedTo == nil { save(item.id) }
    }

    /// Copies the outputs into the output folder (or the one given), replacing files of the same name, but never the
    /// picture itself: a PNG shot in the Finder keeps its original, and the cut-out gets «-AutoMatte» in its name.
    func save(_ id: UUID, to chosen: URL? = nil) {
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].isDone else { return }
        let folder = chosen ?? items[i].savedTo ?? AppSettings.folder
        // Saved again after a ray gun shot: our own earlier copy is written over (the shot can be undone), so the
        // Trash does not fill up with one copy per shot.
        let ours = items[i].savedTo == folder
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var saved: [URL] = []
            for file in items[i].files {
                var target = folder.appendingPathComponent(file.lastPathComponent)
                // Beside a picture shot in the Finder, nothing of the user's is replaced: not the picture itself
                // (the disk ignores case: IMG.PNG is img.png), nor another file of that name.
                let isSource = target.standardizedFileURL.path.lowercased() == items[i].source.standardizedFileURL.path.lowercased()
                let isOurs = items[i].savedFiles.contains { $0.path.lowercased() == target.path.lowercased() }
                if isSource || (items[i].besideSource && !isOurs && FileManager.default.fileExists(atPath: target.path)) {
                    target = folder.appendingPathComponent(file.deletingPathExtension().lastPathComponent + "-AutoMatte."
                                                           + file.pathExtension)
                }
                saved.append(target)
                if ours && FileManager.default.fileExists(atPath: target.path) {
                    try Data(contentsOf: file).write(to: target, options: .atomic)
                    continue
                }
                // Somebody else's file of the same name goes to the Trash, never straight to oblivion.
                if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.trashItem(at: target, resultingItemURL: nil) }
                try FileManager.default.copyItem(at: file, to: target)
            }
            items[i].savedTo = folder
            items[i].savedFiles = saved
        } catch {
            items[i].state = .failed(error.localizedDescription)
        }
    }

    func revealInFinder(_ id: UUID) {
        guard let item = items.first(where: { $0.id == id }), !item.savedFiles.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(item.savedFiles)
    }
}
