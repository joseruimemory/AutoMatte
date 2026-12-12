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
    /// The square cut-out, for the preview.
    var result: NSImage?
    var flags: [MatteResult.Flag] = []
    var area: Double = 0
    var scale: Double = 0
    /// SKU typed by the user (only offered when the file name does not start with one).
    var sku = ""
    /// The encoded outputs in this item's working folder, named as they will be saved.
    var files: [URL] = []
    var savedTo: URL?

    var hasSkuInName: Bool { OutputNaming.sku(in: source.lastPathComponent) != nil }
    var isDone: Bool { if case .done = state { return true } else { return false } }
}

@MainActor
final class Store: ObservableObject {
    @Published var items: [Item] = []
    @Published var selection: UUID?
    private var running = false

    var selected: Item? { items.first { $0.id == selection } ?? items.last }

    static let workRoot = FileManager.default.temporaryDirectory.appendingPathComponent("AutoMatte", isDirectory: true)

    /// Image files, and the images inside dropped folders (subfolders included, hidden files left out).
    func add(_ urls: [URL]) {
        let images = urls.flatMap(Self.images(in:))
        guard !images.isEmpty else { return }
        for url in images {
            var item = Item(source: url)
            item.original = NSImage(contentsOf: url)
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
            let outcome: Result<(MatteResult, NSImage?, [URL]), Error> = Result {
                let r = try Matte(options: options).process(source)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                var files: [URL] = []
                for f in formats {
                    let url = folder.appendingPathComponent(OutputNaming.outputName(for: source, format: f))
                    try Exporter.write(r.image, as: f, to: url, flatten: flatten)
                    files.append(url)
                }
                let preview = r.image.makeCGImage().map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
                return (r, preview, files)
            }
            await MainActor.run { self.finish(id, outcome) }
        }
    }

    private func finish(_ id: UUID, _ outcome: Result<(MatteResult, NSImage?, [URL]), Error>) {
        running = false
        if let i = items.firstIndex(where: { $0.id == id }) {
            switch outcome {
            case .success(let (r, preview, files)):
                items[i].result = preview
                items[i].flags = r.flags.sorted()
                items[i].area = r.area
                items[i].scale = r.scale
                items[i].files = files
                items[i].state = .done
                // A name without a SKU waits for one to be typed (or for Save, which keeps the base name).
                // And an image marked "Check" waits to be looked at.
                if AppSettings.autoSave && items[i].hasSkuInName && items[i].flags.isEmpty { save(id) }
            case .failure(let error):
                items[i].state = .failed("\(error)")
            }
        }
        runQueue()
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

    /// Copies the outputs into the output folder, replacing files of the same name.
    func save(_ id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].isDone else { return }
        let folder = AppSettings.folder
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for file in items[i].files {
                let target = folder.appendingPathComponent(file.lastPathComponent)
                // A file of the same name goes to the Trash, never straight to oblivion.
                if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.trashItem(at: target, resultingItemURL: nil) }
                try FileManager.default.copyItem(at: file, to: target)
            }
            items[i].savedTo = folder
        } catch {
            items[i].state = .failed(error.localizedDescription)
        }
    }

    func revealInFinder(_ id: UUID) {
        guard let item = items.first(where: { $0.id == id }), let saved = item.savedTo else { return }
        let urls = item.files.map { saved.appendingPathComponent($0.lastPathComponent) }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }
}
