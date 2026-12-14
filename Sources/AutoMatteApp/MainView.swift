import AppKit
import AutoMatteCore
import SwiftUI
import UniformTypeIdentifiers

struct MainView: View {
    @EnvironmentObject var store: Store
    @ObservedObject private var gun = DesktopGun.shared
    @State private var targeted = false
    @State private var isMuted = AMRaySoundEngine.shared.isMuted
    @AppStorage(Keys.pageColor) private var pageColor = "DAE8F0"
    @AppStorage(Keys.formats) private var rawFormats = OutputFormat.png.rawValue
    @AppStorage("previewOnPage") private var onPage = false

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                topDeck
                    .overlay(alignment: .bottom) { hairline }
                chamber
                    .overlay(alignment: .bottom) { hairline }
                controlDeck
                    .overlay(alignment: .bottom) { hairline }
                triggerDeck
            }
            .background(AMTheme.chassisGradient)

            AMMatteGrainOverlay()

            // Grelha de desenvolvimento DIN A6 · C1–C4 (Dev › Mostrar Grelha · ⌥⌘G)
            AMDebugGridOverlay()
        }
        .frame(width: AMTheme.windowWidth, height: AMTheme.windowHeight)
        .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
            load(providers)
            return true
        }
    }

    private var hairline: some View {
        Rectangle().fill(AMTheme.hairline).frame(height: 1)
    }

    // MARK: - Top Instrument Strip (40 pt = 2×20 · C1–C4)

    private var topDeck: some View {
        HStack(spacing: 6) {
            ZStack {
                Circle()
                    .fill(AMTheme.recess)
                    .frame(width: 10, height: 10)
                    .overlay(Circle().strokeBorder(AMTheme.hairlineStrong, lineWidth: 0.75))
                Circle()
                    .fill(statusLEDColor)
                    .frame(width: 5.5, height: 5.5)
            }

            Text("AUTOMATTE")
                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                .tracking(1.0)
                .foregroundColor(AMTheme.ink)
                .lineLimit(1)

            Spacer(minLength: 4)

            Button {
                DesktopGun.shared.toggle()
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "scope")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text("RAY GUN")
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                }
                .frame(width: 58)
            }
            .buttonStyle(AMKeycapButtonStyle(isActive: gun.aiming, isCompact: true))
            .help("Ray gun on Desktop and Finder (⌥⌘Z)")

            Button {
                isMuted.toggle()
                AMRaySoundEngine.shared.isMuted = isMuted
            } label: {
                Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 10))
                    .frame(width: 14)
            }
            .buttonStyle(AMKeycapButtonStyle(isCompact: true))
            .help(LocalizedStringKey(isMuted ? "Unmute ray sound" : "Mute ray sound"))
        }
        .padding(.horizontal, AMTheme.margin)
        .frame(height: 40)
    }

    private var statusLEDColor: Color {
        if store.selected?.busy == true || store.hasQueued {
            return AMTheme.rayVermilion
        }
        if let item = store.selected {
            switch item.state {
            case .working, .queued: return AMTheme.rayAmber
            case .done: return item.flags.isEmpty ? AMTheme.plasmaMint : AMTheme.rayAmber
            case .failed: return AMTheme.rayVermilion
            }
        }
        return AMTheme.inkMuted.opacity(0.45)
    }

    // MARK: - Center Optical Masking Chamber (380 pt = 19×20 · C1–C4)

    private var chamber: some View {
        ZStack {
            AMTheme.chamberGradient

            VStack(spacing: 0) {
                if let item = store.selected {
                    ItemView(item: item, onPage: onPage, page: Hex.color(pageColor))
                        .id(item.id)
                } else {
                    SilentEmptyChamber(targeted: targeted)
                }

                if store.items.count > 1 {
                    QueueStrip()
                        .overlay(alignment: .top) { hairline }
                }
            }

            if targeted {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(AMTheme.rayAmber, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .padding(10)
                    .allowsHitTesting(false)
            }
        }
        .frame(height: 260)
    }

    // MARK: - Control Bay (120 pt = 6×20 · alinhamento ao píxel com Shrink Ray e Error Gun)
    // Row 1 (y = 314...346, 32 pt): 2 teclas C1–C2 (140 pt) + gutter (20 pt) + C3–C4 (140 pt)
    // Row 2 (y = 362...406, 44 pt): 3 teclas de formato de saída (PNG · JPG · AVIF)

    private var activeFormats: Set<String> {
        let parts = rawFormats.split(separator: ",").map(String.init)
        return parts.isEmpty ? [OutputFormat.png.rawValue] : Set(parts)
    }

    private func toggleFormat(_ format: OutputFormat) {
        var set = activeFormats
        if set.contains(format.rawValue) {
            if set.count > 1 { set.remove(format.rawValue) }
        } else {
            set.insert(format.rawValue)
        }
        rawFormats = OutputFormat.available.map(\.rawValue).filter { set.contains($0) }.joined(separator: ",")
    }

    private var controlDeck: some View {
        let formatKeys: [(OutputFormat, String, String)] = [
            (.png,  "PNG",  NSLocalizedString("Transp.", comment: "")),
            (.jpeg, "JPG",  NSLocalizedString("Solid", comment: "")),
            (.avif, "AVIF", NSLocalizedString("Transp.", comment: ""))
        ]
        return VStack(spacing: 0) {
            Spacer().frame(height: 14)

            HStack(spacing: AMTheme.gutter) {
                Button {
                    onPage.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(onPage ? AMTheme.rayAmber : AMTheme.hairlineStrong)
                            .frame(width: 5.5, height: 5.5)
                        Text(LocalizedStringKey(onPage ? "PAGE COLOUR" : "CHECKERBOARD"))
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .tracking(0.5)
                            .foregroundColor(onPage ? AMTheme.ink : AMTheme.inkSoft)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8)
                    .frame(width: AMTheme.twoColWidth, height: 32)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(onPage ? AMTheme.card : AMTheme.recess.opacity(0.7))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(onPage ? AMTheme.ink : AMTheme.hairlineStrong, lineWidth: onPage ? 1.15 : 0.75)
                    )
                }
                .buttonStyle(.plain)
                .help("Show the result on the page colour instead of the checkerboard")

                Button {
                    store.rayGun.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(store.rayGun ? AMTheme.rayVermilion : AMTheme.hairlineStrong)
                            .frame(width: 5.5, height: 5.5)
                        Text("TOUCH UP")
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .tracking(0.5)
                            .foregroundColor(store.rayGun ? AMTheme.ink : AMTheme.inkSoft)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8)
                    .frame(width: AMTheme.twoColWidth, height: 32)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(store.rayGun ? AMTheme.card : AMTheme.recess.opacity(0.7))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(store.rayGun ? AMTheme.ink : AMTheme.hairlineStrong, lineWidth: store.rayGun ? 1.15 : 0.75)
                    )
                }
                .buttonStyle(.plain)
                .disabled(!(store.selected?.isDone ?? false))
                .opacity((store.selected?.isDone ?? false) ? 1.0 : 0.45)
                .help("Ray gun: click a piece of background that stayed to take it away; Option-click brings back what went by mistake. ⌘Z undoes.")
            }

            Spacer().frame(height: 16)

            HStack(spacing: 12) {
                ForEach(formatKeys, id: \.0.rawValue) { fmt, title, sub in
                    let isSelected = activeFormats.contains(fmt.rawValue)
                    let available = OutputFormat.available.contains(fmt)
                    Button {
                        toggleFormat(fmt)
                    } label: {
                        VStack(spacing: 2) {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(isSelected ? AMTheme.rayVermilion : AMTheme.hairlineStrong)
                                    .frame(width: 5, height: 5)
                                Text(title)
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .tracking(0.6)
                                    .foregroundColor(isSelected ? AMTheme.ink : AMTheme.inkSoft)
                            }
                            Text(sub)
                                .font(.system(size: 8.5, design: .monospaced))
                                .foregroundColor(AMTheme.inkMuted)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(isSelected ? AMTheme.card : AMTheme.recess.opacity(0.85))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(isSelected ? AMTheme.ink : AMTheme.hairlineStrong, lineWidth: isSelected ? 1.25 : 0.75)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(!available)
                    .opacity(available ? 1.0 : 0.35)
                }
            }

            Spacer().frame(height: 14)
        }
        .padding(.horizontal, AMTheme.margin)
        .frame(height: 120)
    }

    // MARK: - Bottom Telemetry (C1–C2) + Vermilion Action Trigger (C3–C4) · 60 pt = 3×20

    private var triggerDeck: some View {
        HStack(spacing: AMTheme.gutter) {
            VStack(alignment: .leading, spacing: 2) {
                if let item = store.selected {
                    Text(LocalizedStringKey(item.savedTo != nil ? "SAVED" : (item.isDone ? "OUTPUT" : "STATUS")))
                        .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                        .tracking(0.9)
                        .foregroundColor(item.savedTo != nil ? AMTheme.plasmaMint : AMTheme.inkMuted)

                    if item.savedTo != nil {
                        Button {
                            store.revealInFinder(item.id)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 10))
                                    .foregroundColor(AMTheme.plasmaMint)
                                Text(item.files.first?.lastPathComponent ?? item.source.lastPathComponent)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundColor(AMTheme.ink)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                        .buttonStyle(.plain)
                        .help("Show in Finder")
                    } else {
                        Text(item.files.first?.lastPathComponent ?? item.source.lastPathComponent)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(AMTheme.ink)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                } else {
                    Text("MODE")
                        .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                        .tracking(0.9)
                        .foregroundColor(AMTheme.inkMuted)
                    Text("Transparent PNG")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundColor(AMTheme.ink)
                        .lineLimit(1)
                }
            }
            .frame(width: AMTheme.twoColWidth, alignment: .leading)

            HStack(spacing: 6) {
                if let item = store.selected {
                    Button {
                        store.clear()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(AMKeycapButtonStyle(isCompact: true))
                    .help("Clear")

                    if store.hasQueued {
                        Button {
                            store.stop()
                        } label: {
                            Text("STOP")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(AMZapTriggerButtonStyle())
                    } else {
                        Button {
                            store.save(item.id)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "square.and.arrow.down")
                                    .font(.system(size: 11, weight: .bold))
                                Text("SAVE")
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(AMZapTriggerButtonStyle())
                        .disabled(!item.isDone)
                        .keyboardShortcut("s", modifiers: .command)
                    }
                } else {
                    Button {
                        DesktopGun.shared.toggle()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "scope")
                                .font(.system(size: 11, weight: .bold))
                            Text("RAY GUN")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(AMZapTriggerButtonStyle())
                }
            }
            .frame(width: AMTheme.twoColWidth)
        }
        .padding(.horizontal, AMTheme.margin)
        .frame(height: 60)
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

/// Câmara silenciosa padrão do Arsenal Ray Guns (zero texto "Larga aqui as imagens").
private struct SilentEmptyChamber: View {
    @EnvironmentObject var store: Store
    @ObservedObject private var gun = DesktopGun.shared
    let targeted: Bool

    var body: some View {
        VStack(spacing: 14) {
            // Mira óptica de máscara / recorte (84 × 84 pt — idêntica ao píxel nas 3 apps)
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(
                        targeted ? AMTheme.rayAmber : AMTheme.hairlineStrong,
                        lineWidth: targeted ? 1.5 : 1
                    )
                    .frame(width: 82, height: 82)

                Circle()
                    .strokeBorder(
                        targeted ? AMTheme.rayVermilion : AMTheme.hairlineStrong,
                        style: StrokeStyle(lineWidth: 1, dash: [4, 4])
                    )
                    .frame(width: 54, height: 54)

                Rectangle().fill(AMTheme.hairlineStrong).frame(width: 84, height: 1)
                Rectangle().fill(AMTheme.hairlineStrong).frame(width: 1, height: 84)

                Circle()
                    .fill(targeted ? AMTheme.rayVermilion : AMTheme.inkMuted.opacity(0.55))
                    .frame(width: 6, height: 6)
            }
            .frame(width: 84, height: 84)
            .scaleEffect(targeted ? 1.06 : 1.0)
            .animation(.spring(response: 0.25, dampingFraction: 0.65), value: targeted)

            Text("Transparent PNG · exact cut")
                .font(.system(size: 10, design: .monospaced))
                .foregroundColor(AMTheme.inkMuted)
                .frame(height: 14)

            HStack(spacing: 8) {
                Button {
                    DesktopGun.shared.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "scope")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("Ray Gun (⌥⌘Z)")
                    }
                }
                .buttonStyle(AMKeycapButtonStyle(isActive: gun.aiming, isCompact: true))

                Button("Choose…") {
                    store.openFilePicker()
                }
                .buttonStyle(AMKeycapButtonStyle(isCompact: true))

                Button("Paste (⌘V)") {
                    store.pasteFromClipboard()
                }
                .buttonStyle(AMKeycapButtonStyle(isCompact: true))
            }
        }
        .padding(.horizontal, AMTheme.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// One picture: the photo, the sweep that takes the background away, and the result you drag out.
struct ItemView: View {
    @EnvironmentObject var store: Store
    @Environment(\.undoManager) private var undoManager
    let item: Item
    let onPage: Bool
    let page: Color
    @State private var sweep: CGFloat = 0
    @State private var showBefore = false
    @State private var aim: CGPoint?

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                stage
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(AMTheme.hairlineStrong, lineWidth: 0.75))
                if case .working = item.state { ProgressView().controlSize(.regular) }
                if item.busy { ProgressView().controlSize(.regular) }
            }
            .padding(.horizontal, AMTheme.margin)
            .padding(.top, 14)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            metaStrip
                .padding(.horizontal, AMTheme.margin)
                .frame(height: item.isDone && !item.hasSkuInName ? 60 : 40)
                .background(AMTheme.chassis.opacity(0.6))
                .overlay(alignment: .top) {
                    Rectangle().fill(AMTheme.hairline).frame(height: 1)
                }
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
                        Loupe(image: result, aim: p, stage: g.size, page: onPage ? page : nil)
                            .position(x: p.x + 80 < g.size.width - 6 ? p.x + 80 : p.x - 80,
                                      y: min(max(p.y - 80, 62), g.size.height - 62))
                            .allowsHitTesting(false)
                    }
                }
                if sweep > 0 && sweep < 1 {
                    LinearGradient(colors: [.clear, .white.opacity(0.9), .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 14)
                        .shadow(color: AMTheme.rayVermilion.opacity(0.8), radius: 8)
                        .position(x: g.size.width * sweep, y: g.size.height / 2)
                        .frame(height: g.size.height)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    @ViewBuilder private var metaStrip: some View {
        switch item.state {
        case .queued, .working:
            HStack {
                Text("Cutting…")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(AMTheme.inkMuted)
                Spacer()
            }
        case .failed(let message):
            HStack(spacing: 6) {
                Image(systemName: "xmark.octagon.fill").foregroundColor(AMTheme.rayVermilion)
                Text(message).font(.system(size: 10, design: .monospaced)).foregroundColor(AMTheme.rayVermilion).lineLimit(1)
                Spacer()
            }
        case .done:
            VStack(spacing: 5) {
                HStack(spacing: 6) {
                    StatusBadge(flags: item.flags)
                    Text("\(Int(item.result?.size.width ?? 0))×\(Int(item.result?.size.height ?? 0)) px")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(AMTheme.inkMuted)
                        .monospacedDigit()
                    Spacer()
                    Button {} label: {
                        HStack(spacing: 3) {
                            Image(systemName: "eye").font(.system(size: 9.5))
                            Text("ORIG").font(.system(size: 9, weight: .semibold, design: .monospaced))
                        }
                    }
                    .buttonStyle(AMKeycapButtonStyle(isActive: showBefore, isCompact: true))
                    .help("Hold to see the original")
                    .simultaneousGesture(DragGesture(minimumDistance: 0)
                        .onChanged { _ in showBefore = true }
                        .onEnded { _ in showBefore = false })
                }

                if !item.hasSkuInName {
                    HStack(spacing: 6) {
                        Text("SKU")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundColor(AMTheme.inkMuted)
                        TextField("SKU code", text: Binding(get: { item.sku }, set: { store.setSku($0, for: item.id) }))
                            .textFieldStyle(.roundedBorder)
                            .controlSize(.small)
                            .disabled(item.busy)
                            .onSubmit { store.save(item.id) }
                    }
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
            HStack(spacing: 4) {
                Circle().fill(AMTheme.plasmaMint).frame(width: 6, height: 6)
                Text("READY")
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundColor(AMTheme.plasmaMint)
            }
        } else {
            HStack(spacing: 4) {
                Circle().fill(AMTheme.rayAmber).frame(width: 6, height: 6)
                Text("CHECK")
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundColor(AMTheme.rayAmber)
            }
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
            HStack(spacing: 6) {
                ForEach(store.items.reversed()) { item in
                    Button { store.selection = item.id } label: {
                        ZStack(alignment: .bottomTrailing) {
                            Group {
                                if let img = item.result ?? item.original {
                                    Image(nsImage: img).resizable().scaledToFit()
                                } else {
                                    AMTheme.recess
                                }
                            }
                            .frame(width: 42, height: 42)
                            .background(Checkerboard(cell: 5))
                            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .strokeBorder(item.id == store.selected?.id ? AMTheme.rayVermilion : AMTheme.hairlineStrong,
                                                  lineWidth: item.id == store.selected?.id ? 1.8 : 0.75)
                            )
                            dot(item).offset(x: 2, y: 2)
                        }
                    }
                    .buttonStyle(.plain)
                    .help(item.source.lastPathComponent)
                }
            }
            .padding(.horizontal, AMTheme.margin)
            .padding(.vertical, 8)
        }
        .frame(height: 60)
        .background(AMTheme.chassis.opacity(0.6))
    }

    @ViewBuilder private func dot(_ item: Item) -> some View {
        switch item.state {
        case .queued: Circle().fill(AMTheme.inkMuted).frame(width: 8, height: 8)
        case .working: ProgressView().controlSize(.mini)
        case .failed: Circle().fill(AMTheme.rayVermilion).frame(width: 8, height: 8)
        case .done: Circle().fill(item.flags.isEmpty ? AMTheme.plasmaMint : AMTheme.rayAmber).frame(width: 8, height: 8)
        }
    }
}

struct Loupe: View {
    let image: NSImage
    let aim: CGPoint
    let stage: CGSize
    let page: Color?
    var side: CGFloat = 110
    var zoom: CGFloat = 4

    var body: some View {
        let w = image.size.width, h = image.size.height
        let f = min(stage.width / max(w, 1), stage.height / max(h, 1))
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
                Rectangle().fill(Color.red.opacity(0.9)).frame(width: 1, height: 20)
                Rectangle().fill(Color.red.opacity(0.9)).frame(width: 20, height: 1)
            }
        }
        .overlay(Circle().strokeBorder(Color.primary.opacity(0.6), lineWidth: 2))
        .shadow(color: .black.opacity(0.3), radius: 6, y: 2)
    }
}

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
