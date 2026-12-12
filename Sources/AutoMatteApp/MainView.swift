import AppKit
import AutoMatteCore
import SwiftUI
import UniformTypeIdentifiers

struct MainView: View {
    @EnvironmentObject var store: Store
    @State private var targeted = false
    @AppStorage(Keys.pageColor) private var pageColor = "DAE8F0"
    @AppStorage("previewOnPage") private var onPage = false

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if let item = store.selected {
                    ItemView(item: item, onPage: onPage, page: Hex.color(pageColor))
                        .id(item.id)
                } else {
                    DropHint(targeted: targeted)
                }
                if targeted && store.selected != nil {
                    RoundedRectangle(cornerRadius: 18).strokeBorder(Color.accentColor, lineWidth: 3).padding(6)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if store.items.count > 1 {
                Divider()
                QueueStrip()
            }
        }
        .frame(minWidth: 380, idealWidth: 440, minHeight: 440, idealHeight: 540)
        .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
            load(providers)
            return true
        }
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Toggle(isOn: $store.rayGun) { Label("Ray gun", systemImage: "scope") }
                    .help("Ray gun: click a piece of background that stayed to take it away; Option-click brings back what went by mistake. ⌘Z undoes.")
                    .disabled(!(store.selected?.isDone ?? false))
            }
            ToolbarItem(placement: .automatic) {
                Toggle(isOn: $onPage) { Label("Page colour", systemImage: "square.fill") }
                    .help("Show the result on the page colour instead of the checkerboard")
                    .disabled(store.selected == nil)
            }
        }
    }

    private func load(_ providers: [NSItemProvider]) {
        let group = DispatchGroup()
        var urls: [URL] = []
        let lock = NSLock()
        for p in providers {
            group.enter()
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                if let url { lock.lock(); urls.append(url); lock.unlock() }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            store.add(urls.sorted { $0.lastPathComponent < $1.lastPathComponent })
        }
    }
}

/// The empty window: the whole of it is the target.
struct DropHint: View {
    let targeted: Bool

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "scissors")
                .font(.system(size: 54, weight: .light))
                .rotationEffect(.degrees(targeted ? -18 : 0))
                .scaleEffect(targeted ? 1.12 : 1)
            Text("Drop images here")
                .font(.title2.weight(.semibold))
            Text("The background goes, and the image is cut to the object.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 280)
        }
        .foregroundStyle(targeted ? Color.accentColor : Color.primary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 18)
                .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                .foregroundStyle(targeted ? Color.accentColor : Color.secondary.opacity(0.5))
                .padding(14)
        )
        .animation(.spring(response: 0.35, dampingFraction: 0.6), value: targeted)
    }
}

/// One picture: the photo, the sweep that takes the background away, and the result you drag out.
struct ItemView: View {
    @EnvironmentObject var store: Store
    @Environment(\.undoManager) private var undoManager
    let item: Item
    let onPage: Bool
    let page: Color
    /// 0: all photo, 1: all cut-out.
    @State private var sweep: CGFloat = 0
    @State private var showBefore = false
    /// Where the ray gun points, in the stage's coordinates: the loupe follows it.
    @State private var aim: CGPoint?

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                stage
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.separator))
                if case .working = item.state { ProgressView().controlSize(.large) }
                if item.busy { ProgressView().controlSize(.large) }
            }
            .aspectRatio(1, contentMode: .fit)
            .padding(.horizontal, 16)
            .padding(.top, 14)
            footer
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
        }
        .onAppear { if item.isDone { sweep = 1 } }
        .onChange(of: item.isDone) { _, done in
            guard done else { return }
            withAnimation(.easeInOut(duration: 0.9)) { sweep = 1 }
        }
    }

    private var stage: some View {
        GeometryReader { g in
            ZStack {
                if onPage { page } else { Checkerboard() }
                if let result = item.result {
                    Image(nsImage: result).resizable().interpolation(.high).scaledToFit()
                        .onDrag { provider() }
                        .help("Drag the result out")
                }
                if let original = item.original, sweep < 1 || showBefore {
                    ZStack {
                        Color(white: 1)
                        Image(nsImage: original).resizable().interpolation(.high).scaledToFit()
                    }
                    .mask(alignment: .trailing) {
                        Rectangle().frame(width: showBefore ? g.size.width : g.size.width * (1 - sweep))
                    }
                    .allowsHitTesting(false)
                }
                if store.rayGun, item.isDone, let result = item.result {
                    // The ray gun: the click lands on the pixel under it, in the image's own pixels.
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture(coordinateSpace: .local) { p in
                            let w = result.size.width, h = result.size.height
                            guard w > 0, h > 0 else { return }
                            let f = min(g.size.width / w, g.size.height / h)
                            let x = Int(((p.x - (g.size.width - w * f) / 2) / f).rounded(.down))
                            let y = Int(((p.y - (g.size.height - h * f) / 2) / f).rounded(.down))
                            store.shoot(item.id, x: x, y: y, restore: NSEvent.modifierFlags.contains(.option),
                                        undoManager: undoManager)
                        }
                        .onContinuousHover { phase in
                            if case .active(let p) = phase {
                                NSCursor.crosshair.set()
                                aim = p
                            } else {
                                NSCursor.arrow.set()
                                aim = nil
                            }
                        }
                        .onDisappear { NSCursor.arrow.set(); aim = nil }
                    if let p = aim {
                        // The loupe beside the sight, never under it, inside the stage.
                        Loupe(image: result, aim: p, stage: g.size, page: onPage ? page : nil)
                            .position(x: p.x + 90 < g.size.width - 6 ? p.x + 90 : p.x - 90,
                                      y: min(max(p.y - 90, 66), g.size.height - 66))
                            .allowsHitTesting(false)
                    }
                }
                if sweep > 0 && sweep < 1 {
                    // The edge of the sweep: a thin bright blade.
                    LinearGradient(colors: [.clear, .white.opacity(0.9), .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 14)
                        .shadow(color: .accentColor.opacity(0.8), radius: 8)
                        .position(x: g.size.width * sweep, y: g.size.height / 2)
                        .frame(height: g.size.height)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    @ViewBuilder private var footer: some View {
        switch item.state {
        case .queued, .working:
            Text(item.source.lastPathComponent).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        case .failed(let message):
            Label(message, systemImage: "xmark.octagon.fill").foregroundStyle(.red).font(.callout)
        case .done:
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    StatusBadge(flags: item.flags)
                    // The size in pixels says at once whether the photo is big enough; a scale above 1 is an enlargement.
                    Text(String(format: NSLocalizedString("%d × %d px, scale %.2f", comment: "size and scale"),
                                Int(item.result?.size.width ?? 0), Int(item.result?.size.height ?? 0), item.scale))
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    Spacer()
                    Button {
                    } label: { Image(systemName: "eye") }
                        .buttonStyle(.borderless)
                        .help("Hold to see the original")
                        .simultaneousGesture(DragGesture(minimumDistance: 0)
                            .onChanged { _ in showBefore = true }
                            .onEnded { _ in showBefore = false })
                }
                HStack(spacing: 8) {
                    if !item.hasSkuInName {
                        // Kept in the store as it is typed: it survives moving to another picture and back,
                        // and the file name beside it follows each key.
                        TextField("SKU", text: Binding(get: { item.sku }, set: { store.setSku($0, for: item.id) }))
                            .textFieldStyle(.roundedBorder)
                            // A ray gun shot writes the outputs under the names they had when it started.
                            .disabled(item.busy)
                            .frame(width: 110)
                            .onSubmit { store.save(item.id) }
                    }
                    Text(item.files.first?.lastPathComponent ?? "")
                        .font(.callout.monospaced()).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if item.savedTo != nil {
                        Button { store.revealInFinder(item.id) } label: { Label("Saved", systemImage: "checkmark.circle.fill") }
                            .buttonStyle(.borderless).foregroundStyle(.green)
                            .help("Show in Finder")
                    }
                    Button("Save") { store.save(item.id) }
                        .keyboardShortcut("s", modifiers: .command)
                }
            }
        }
    }

    private func provider() -> NSItemProvider {
        let current = store.items.first { $0.id == item.id }?.files.first
        return current.flatMap { NSItemProvider(contentsOf: $0) } ?? NSItemProvider()
    }
}

struct StatusBadge: View {
    let flags: [MatteResult.Flag]

    var body: some View {
        if flags.isEmpty {
            Label("Ready", systemImage: "checkmark.seal.fill")
                .labelStyle(.titleAndIcon).font(.callout.weight(.semibold)).foregroundStyle(.green)
        } else {
            Label("Check", systemImage: "exclamationmark.triangle.fill")
                .labelStyle(.titleAndIcon).font(.callout.weight(.semibold)).foregroundStyle(.orange)
                .help(flags.map(Self.explain).joined(separator: "\n"))
        }
    }

    static func explain(_ f: MatteResult.Flag) -> String {
        switch f {
        case .scaleLimited: return NSLocalizedString("Too wide or tall for the target area: scaled down to keep the margin.", comment: "")
        case .masksDisagree: return NSLocalizedString("The colour cut and the subject detection disagree: look at the edges.", comment: "")
        case .touchesEdge: return NSLocalizedString("The object runs off the edge of the photo: part of it may be missing.", comment: "")
        case .noSubject: return NSLocalizedString("No subject found: a shadow on the floor may have stayed.", comment: "")
        }
    }
}

struct QueueStrip: View {
    @EnvironmentObject var store: Store

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                // The newest on the left, where the strip starts: the last picture cut out is the first one seen.
                ForEach(store.items.reversed()) { item in
                    Button { store.selection = item.id } label: {
                        ZStack(alignment: .bottomTrailing) {
                            Group {
                                if let img = item.result ?? item.original {
                                    Image(nsImage: img).resizable().scaledToFit()
                                } else {
                                    Color.secondary.opacity(0.2)
                                }
                            }
                            .frame(width: 52, height: 52)
                            .background(Checkerboard(cell: 5))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(item.id == store.selected?.id ? Color.accentColor : Color.clear, lineWidth: 2))
                            dot(item).offset(x: 3, y: 3)
                        }
                    }
                    .buttonStyle(.plain)
                    .help(item.source.lastPathComponent)
                }
            }
            .padding(10)
        }
        .frame(height: 74)
    }

    @ViewBuilder private func dot(_ item: Item) -> some View {
        switch item.state {
        case .queued: Circle().fill(Color.secondary).frame(width: 10, height: 10)
        case .working: ProgressView().controlSize(.mini)
        case .failed: Circle().fill(Color.red).frame(width: 10, height: 10)
        case .done: Circle().fill(item.flags.isEmpty ? Color.green : Color.orange).frame(width: 10, height: 10)
        }
    }
}

/// The ray gun's loupe (Rui, 12-Dec-2026: «A mira devia ter uma lupa integrada... apontávamos a mira a uma zona que
/// amplia»): the result around the sight, four times larger, pixel for pixel, with the cross where the shot lands.
struct Loupe: View {
    let image: NSImage
    /// The sight, in the stage's coordinates.
    let aim: CGPoint
    let stage: CGSize
    let page: Color?
    var side: CGFloat = 120
    var zoom: CGFloat = 4

    var body: some View {
        let w = image.size.width, h = image.size.height
        let f = min(stage.width / max(w, 1), stage.height / max(h, 1))
        // The sight in the displayed image's coordinates, then at the loupe's zoom.
        let qx = (aim.x - (stage.width - w * f) / 2) * zoom, qy = (aim.y - (stage.height - h * f) / 2) * zoom
        ZStack(alignment: .topLeading) {
            if let page { page } else { Checkerboard(cell: 6) }
            Image(nsImage: image)
                .resizable()
                .interpolation(.none)
                .frame(width: w * f * zoom, height: h * f * zoom)
                .offset(x: side / 2 - qx, y: side / 2 - qy)
        }
        .frame(width: side, height: side, alignment: .topLeading)
        .clipShape(Circle())
        .overlay {
            ZStack {
                Rectangle().fill(Color.red.opacity(0.9)).frame(width: 1, height: 22)
                Rectangle().fill(Color.red.opacity(0.9)).frame(width: 22, height: 1)
            }
        }
        .overlay(Circle().strokeBorder(Color.primary.opacity(0.6), lineWidth: 2))
        .shadow(color: .black.opacity(0.3), radius: 6, y: 2)
    }
}

/// The usual transparency pattern.
struct Checkerboard: View {
    var cell: CGFloat = 10

    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.96)))
            let cols = Int(size.width / cell) + 1, rows = Int(size.height / cell) + 1
            var path = Path()
            for r in 0..<rows {
                for c in 0..<cols where (r + c) % 2 == 0 {
                    path.addRect(CGRect(x: CGFloat(c) * cell, y: CGFloat(r) * cell, width: cell, height: cell))
                }
            }
            ctx.fill(path, with: .color(Color(white: 0.86)))
        }
    }
}
