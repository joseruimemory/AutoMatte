import AppKit
import AutoMatteCore
import SwiftUI
import UniformTypeIdentifiers

struct MainView: View {
    @EnvironmentObject var store: Store
    @ObservedObject private var gun = DesktopGun.shared
    @State private var targeted = false
    @State private var showTuning = false
    @AppStorage(Keys.bgTolerance) private var bgTolerance = 8.0
    @AppStorage(Keys.shadowTolerance) private var shadowTolerance = 45.0
    @AppStorage(Keys.visionOnly) private var visionOnly = false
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

            #if DEBUG
            // Grelha de desenvolvimento DIN A6 · C1–C4 (Dev › Mostrar Grelha · ⌥⌘G)
            AMDebugGridOverlay()
            #endif
        }
        .frame(width: AMTheme.windowWidth, height: AMTheme.windowHeight)
        .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
            load(providers)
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

            Text("AUTOMATTE RAY")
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
                showTuning.toggle()
                AMRaySoundEngine.shared.playClick()
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 14)
            }
            .buttonStyle(AMKeycapButtonStyle(isActive: showTuning || bgTolerance != 8.0 || shadowTolerance != 45.0 || visionOnly,
                                             isCompact: true))
            .help("Cut-out tuning")
            .popover(isPresented: $showTuning, arrowEdge: .bottom) {
                CutTunePopover(
                    bgTolerance: $bgTolerance,
                    shadowTolerance: $shadowTolerance,
                    visionOnly: $visionOnly,
                    canRecut: store.canZap,
                    isBusy: store.selected?.isWorking == true || store.selected?.busy == true,
                    isSpent: store.isChamberSpent,
                    onChange: { store.markNeedsZap() },
                    onRecut: { store.pullTrigger() }
                )
            }

            Button {
                store.isMuted.toggle()
                if !store.isMuted { AMRaySoundEngine.shared.playClick() }
            } label: {
                Image(systemName: store.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 10))
                    .frame(width: 14)
            }
            .buttonStyle(AMKeycapButtonStyle(isCompact: true))
            .help(LocalizedStringKey(store.isMuted ? "Unmute ray sound" : "Mute ray sound"))
        }
        .padding(.horizontal, AMTheme.margin)
        .frame(height: 40)
    }

    private var statusLEDColor: Color {
        if store.selected?.busy == true || store.selected?.isWorking == true {
            return AMTheme.rayVermilion
        }
        if let item = store.selected {
            switch item.state {
            case .armed, .queued: return AMTheme.rayAmber
            case .working, .failed: return AMTheme.rayVermilion
            case .done:
                if store.needsZap || !item.flags.isEmpty { return AMTheme.rayAmber }
                return AMTheme.plasmaMint
            }
        }
        return AMTheme.inkMuted.opacity(0.45)
    }

    // MARK: - Center Optical Masking Chamber (260 pt · alinhado ao píxel do Arsenal)

    private var chamber: some View {
        ZStack {
            AMTheme.chamberGradient

            if let item = store.selected {
                ItemView(item: item, onPage: onPage, page: Hex.color(pageColor), peekingOriginal: $store.peekingOriginal)
                    .id(item.id)
            } else {
                SilentEmptyChamber(targeted: targeted)
            }

            if targeted {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(AMTheme.rayAmber, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .padding(10)
                    .allowsHitTesting(false)
            }

            if store.showChamberFlash {
                AMChamberFlash()
                    .id(store.flashID)
                    .allowsHitTesting(false)
            }
        }
        .frame(height: 260)
    }

    // MARK: - Control Bay (120 pt = 6×20 · alinhamento ao píxel do Arsenal)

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
        let nextRaw = OutputFormat.available.map(\.rawValue).filter { set.contains($0) }.joined(separator: ",")
        guard nextRaw != rawFormats else { return }
        rawFormats = nextRaw
        AMRaySoundEngine.shared.playClick()
        store.reencodeSelectedFormats()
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
                    AMRaySoundEngine.shared.playClick()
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
                    store.toggleTouchUp()
                    AMRaySoundEngine.shared.playClick()
                } label: {
                    let on = store.touchTool != .off
                    HStack(spacing: 6) {
                        Circle()
                            .fill(on ? AMTheme.rayVermilion : AMTheme.hairlineStrong)
                            .frame(width: 5.5, height: 5.5)
                        Text("TOUCH UP")
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .tracking(0.5)
                            .foregroundColor(on ? AMTheme.ink : AMTheme.inkSoft)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8)
                    .frame(width: AMTheme.twoColWidth, height: 32)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(on ? AMTheme.card : AMTheme.recess.opacity(0.7))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(on ? AMTheme.ink : AMTheme.hairlineStrong, lineWidth: on ? 1.15 : 0.75)
                    )
                }
                .buttonStyle(.plain)
                .disabled(!(store.selected?.isDone ?? false))
                .opacity((store.selected?.isDone ?? false) ? 1.0 : 0.45)
                .help("Touch up: pick Magic (click), the Erase brush or the Restore brush under the result. ⌘Z undoes.")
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
        let isWorking = store.selected?.isWorking == true || store.selected?.busy == true
        let isDone = store.selected?.isDone == true
        let lifetimeLabel: String = {
            if store.lifetimeCuts == 0 { return NSLocalizedString("Ready", comment: "") }
            let key = store.lifetimeCuts == 1 ? "%d cut" : "%d cuts"
            return String(format: NSLocalizedString(key, comment: ""), store.lifetimeCuts)
        }()
        return HStack(spacing: AMTheme.gutter) {
            VStack(alignment: .leading, spacing: 2) {
                Text(LocalizedStringKey(store.needsZap ? "PARAMETERS_LABEL" : (store.statusBanner != nil ? "CUT_LABEL" : "CUTS_LABEL")))
                    .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                    .tracking(0.9)
                    .foregroundColor(store.needsZap ? AMTheme.rayAmber : AMTheme.inkMuted)
                Text(store.statusBanner ?? lifetimeLabel)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundColor(AMTheme.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(width: AMTheme.twoColWidth, alignment: .leading)

            if store.hasQueued && store.selected?.isWorking == true {
                Button {
                    store.stop()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 10, weight: .bold))
                        Text("STOP")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(AMZapTriggerButtonStyle())
                .frame(width: AMTheme.twoColWidth)
            } else {
                let isSpent = store.isChamberSpent
                Button {
                    store.pullTrigger()
                } label: {
                    HStack(spacing: 5) {
                        if isSpent {
                            // DESCARREGADA (EMPTY 0/1), as on Raybox's trigger.
                            Text(verbatim: "0/1").font(.system(size: 10, weight: .black, design: .monospaced))
                            Text("EMPTY").font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        } else {
                            Image(systemName: isWorking ? "sparkles" : "bolt.fill")
                                .font(.system(size: 11, weight: .bold))
                            Text(LocalizedStringKey(isWorking ? "CUTTING_BTN" : ((isDone && !store.needsZap) ? "RECUT_BTN" : "ZAP!")))
                        }
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(AMZapTriggerButtonStyle(isSpent: isSpent))
                .frame(width: AMTheme.twoColWidth)
                .disabled(!store.canZap)
                .keyboardShortcut(.return, modifiers: .command)
                .help(LocalizedStringKey(isSpent ? "Empty: adjust a setting or load another image to fire again (⌘↩)"
                                                 : "Cut out background (⌘↩)"))
            }
        }
        .padding(.horizontal, AMTheme.margin)
        .frame(height: 60)
    }

    private func load(_ providers: [NSItemProvider]) -> Bool {
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty else { return false }
        let group = DispatchGroup()
        var urls: [URL] = []
        let lock = NSLock()
        for p in fileProviders {
            group.enter()
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                if let url { lock.lock(); urls.append(url); lock.unlock() }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            store.add(urls.sorted { $0.lastPathComponent < $1.lastPathComponent })
        }
        return true
    }
}

/// Popover rápido de afinação de recorte (Tolerância de fundo e sombra) sem sair da janela principal.
private struct CutTunePopover: View {
    @Binding var bgTolerance: Double
    @Binding var shadowTolerance: Double
    @Binding var visionOnly: Bool
    let canRecut: Bool
    let isBusy: Bool
    let isSpent: Bool
    let onChange: () -> Void
    let onRecut: () -> Void

    private var isModified: Bool { bgTolerance != 8.0 || shadowTolerance != 45.0 || visionOnly }

    /// The engine, as Raybox's keycaps: STUDIO (the colour cut, the shadow rule and the subject mask) or AI SUBJECT
    /// (the subject mask alone).
    private func engineKey(_ title: LocalizedStringKey, vision: Bool, help: LocalizedStringKey) -> some View {
        Button {
            guard visionOnly != vision else { return }
            visionOnly = vision
            AMRaySoundEngine.shared.playClick()
            onChange()
        } label: {
            Text(title)
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .tracking(0.5)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(AMKeycapButtonStyle(isActive: visionOnly == vision, isCompact: true))
        .help(help)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Cut-out tuning")
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .tracking(0.6)
                    .foregroundColor(AMTheme.ink)
                Spacer()
                if isModified {
                    Button("Restore") {
                        bgTolerance = 8.0
                        shadowTolerance = 45.0
                        visionOnly = false
                        AMRaySoundEngine.shared.playClick()
                        onChange()
                    }
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .buttonStyle(.plain)
                    .foregroundColor(AMTheme.rayVermilion)
                }
            }

            HStack(spacing: 8) {
                engineKey("STUDIO", vision: false, help: "Studio: colour cut, cast-shadow removal and the subject mask")
                engineKey("AI SUBJECT", vision: true, help: "AI subject: Apple's subject mask alone")
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Background tolerance")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(AMTheme.inkSoft)
                    Spacer()
                    Text(bgTolerance == 8.0 ? "Auto" : "\(Int(bgTolerance))")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundColor(AMTheme.ink)
                }
                Slider(value: $bgTolerance, in: 2...30, step: 1)
                    .onChange(of: bgTolerance) { _, _ in onChange() }
            }
            .disabled(visionOnly)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Shadow tolerance")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(AMTheme.inkSoft)
                    Spacer()
                    Text("\(Int(shadowTolerance))")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundColor(AMTheme.ink)
                }
                Slider(value: $shadowTolerance, in: 0...80, step: 1)
                    .onChange(of: shadowTolerance) { _, _ in onChange() }
            }
            .disabled(visionOnly)

            Text("Touch up: click removes background · ⌥-click restores · ⌘Z undoes")
                .font(.system(size: 10))
                .foregroundColor(AMTheme.inkMuted)
                .fixedSize(horizontal: false, vertical: true)

            if canRecut {
                Button {
                    onRecut()
                } label: {
                    HStack(spacing: 5) {
                        if isSpent {
                            Text(verbatim: "0/1").font(.system(size: 10, weight: .black, design: .monospaced))
                            Text("EMPTY").font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        } else {
                            Image(systemName: isBusy ? "sparkles" : "bolt.fill")
                                .font(.system(size: 10, weight: .bold))
                            Text(LocalizedStringKey(isBusy ? "CUTTING_BTN" : "RECUT_BTN"))
                        }
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(AMZapTriggerButtonStyle(isSpent: isSpent))
                .disabled(isBusy)
                .help(LocalizedStringKey(isSpent ? "Empty: adjust a setting or load another image to fire again (⌘↩)"
                                                 : "Cut out background (⌘↩)"))
            }
        }
        .padding(14)
        .frame(width: 260)
    }
}

/// Câmara silenciosa padrão do Arsenal Ray Guns.
private struct SilentEmptyChamber: View {
    @EnvironmentObject var store: Store
    @ObservedObject private var gun = DesktopGun.shared
    let targeted: Bool

    var body: some View {
        VStack(spacing: 14) {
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

/// Câmara com resultado, barra de acções unificada de 40 pt (idêntica ao píxel nas 13 apps) e retoque interactivo.
struct ItemView: View {
    @EnvironmentObject var store: Store
    let item: Item
    let onPage: Bool
    let page: Color
    @Binding var peekingOriginal: Bool
    @State private var sweep: CGFloat = 0
    @State private var aim: CGPoint?
    @State private var showQueuePopover = false

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                stage
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(AMTheme.hairlineStrong, lineWidth: 0.75))
                    .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
                    .padding(14)

                if case .working = item.state { ProgressView().controlSize(.regular) }
                if item.busy { ProgressView().controlSize(.regular) }

                if let failMsg = item.failureMessage {
                    VStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundColor(AMTheme.rayVermilion)
                        Text(failMsg)
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundColor(.white)
                            .multilineTextAlignment(.center)
                            .lineLimit(3)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black.opacity(0.76)))
                    .padding(24)
                }

                // Top-left floating telemetry pill (idêntica ao Mono Ray / Error Ray / Bit Ray)
                VStack {
                    HStack {
                        if let badge = stageBadge {
                            HStack(spacing: 5) {
                                if let dot = badge.dot {
                                    Circle().fill(dot).frame(width: 5, height: 5)
                                }
                                Text(badge.text)
                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                    .foregroundColor(.white)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color.black.opacity(0.68)))
                        }
                        Spacer()
                    }
                    Spacer()
                }
                .padding(22)
                .allowsHitTesting(false)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Bottom 40 pt chamber action strip — altura fixa, zero saltos de layout
            HStack(spacing: 5) {
                if store.touchTool != .off && item.isDone {
                    touchTools
                } else {
                    Text(item.savedFiles.first?.lastPathComponent ?? item.files.first?.lastPathComponent ?? item.source.lastPathComponent)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(AMTheme.inkSoft)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 4)

                Button {
                    showQueuePopover.toggle()
                } label: {
                    Image(systemName: "square.stack")
                }
                .buttonStyle(AMKeycapButtonStyle(isActive: showQueuePopover, isCompact: true))
                .disabled(store.items.count <= 1)
                .help(String(format: NSLocalizedString("Queue (%d)", comment: ""), store.items.count))
                .popover(isPresented: $showQueuePopover, arrowEdge: .top) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(String(format: NSLocalizedString("QUEUE · %d", comment: ""), store.items.count))
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .tracking(0.8)
                            .foregroundColor(AMTheme.inkMuted)
                        QueueStrip()
                            .frame(maxWidth: 280)
                    }
                    .padding(10)
                }

                Button {
                    store.togglePeekOriginal()
                } label: {
                    Text(LocalizedStringKey(peekingOriginal ? "CUT" : "ORIG"))
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                }
                .buttonStyle(AMKeycapButtonStyle(isActive: peekingOriginal, isCompact: true))
                .disabled(!item.isDone)
                .help("Compare with original (Space)")

                Button {
                    store.copyCurrentToClipboard()
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(AMKeycapButtonStyle(isCompact: true))
                .disabled(!item.isDone)
                .help("Copy image (⌘C)")

                Button {
                    store.saveCurrent()
                } label: {
                    Image(systemName: item.savedTo != nil ? "checkmark.circle.fill" : "square.and.arrow.down")
                        .foregroundColor(item.savedTo != nil ? AMTheme.plasmaMint : nil)
                }
                .buttonStyle(AMKeycapButtonStyle(isCompact: true))
                .disabled(!item.isDone)
                .help(LocalizedStringKey(item.savedTo != nil
                                         ? "Saved · click to show in Finder"
                                         : "Save beside original (⌘S) · ⌥-click Save As…"))

                Button {
                    store.clear()
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(AMKeycapButtonStyle(isCompact: true))
                .help("Clear chamber (⌘⌫)")
            }
            .padding(.horizontal, AMTheme.margin)
            .frame(height: 40)
            .background(AMTheme.chassis.opacity(0.65))
            .overlay(alignment: .top) {
                Rectangle().fill(AMTheme.hairline).frame(height: 1)
            }
        }
        .onAppear { sweep = item.isDone ? 1 : 0 }
        .onChange(of: item.isDone) { _, done in
            if done {
                withAnimation(.easeInOut(duration: 0.9)) { sweep = 1 }
            } else {
                sweep = 0
            }
        }
    }

    /// The touch-up tools, in the strip under the result while TOUCH UP is on (Raybox's touch-up bar, in the strip's
    /// own keycaps): Magic (the click gun), the Erase brush, the Restore brush (only with the photo behind the cut, so
    /// not on the square canvas), and the brush size, S, M, L.
    private var touchTools: some View {
        HStack(spacing: 4) {
            toolKey(.magic, symbol: "wand.and.stars", name: "MAGIC",
                    help: "Ray gun: click a piece of background that stayed to take it away; Option-click brings back what went by mistake. ⌘Z undoes.")
            toolKey(.erase, symbol: "eraser.fill", name: "ERASE", help: "Erase brush: drag over what should go. ⌘Z undoes.")
            // The square canvas has no photo behind the cut-out: nothing to paint back, and the tooltip says why.
            toolKey(.restore, symbol: "paintbrush.pointed.fill", name: "RESTORE",
                    help: item.backdrop == nil
                        ? LocalizedStringKey("Restore brush: not on the square canvas, which has no photo behind the cut-out.")
                        : LocalizedStringKey("Restore brush: drag to paint the original back. ⌘Z undoes."))
                .disabled(item.backdrop == nil)
            if store.touchTool.isBrush {
                Button {
                    let all = RayGun.BrushSize.allCases
                    store.brushSize = all[(store.brushSize.rawValue + 1) % all.count]
                    AMRaySoundEngine.shared.playClick()
                } label: {
                    Text(LocalizedStringKey(["BRUSH_S", "BRUSH_M", "BRUSH_L"][store.brushSize.rawValue]))
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .frame(width: 9)
                }
                .buttonStyle(AMKeycapButtonStyle(isCompact: true))
                .help("Brush size (S · M · L)")
            }
        }
    }

    private func toolKey(_ tool: TouchTool, symbol: String, name: LocalizedStringKey, help: LocalizedStringKey) -> some View {
        Button {
            store.selectTouchTool(tool)
            AMRaySoundEngine.shared.playClick()
        } label: {
            Image(systemName: symbol)
        }
        .buttonStyle(AMKeycapButtonStyle(isActive: store.touchTool == tool, isCompact: true))
        .accessibilityLabel(Text(name))
        .help(help)
    }

    private var stageBadge: (dot: Color?, text: String)? {
        if item.failureMessage != nil {
            return (AMTheme.rayVermilion, NSLocalizedString("ERROR_BADGE", comment: ""))
        }
        if item.isArmed || item.isQueued {
            return (AMTheme.rayAmber, NSLocalizedString("ORIGINAL", comment: ""))
        }
        if item.isDone, let res = item.result {
            if peekingOriginal {
                return (nil, NSLocalizedString("ORIGINAL", comment: ""))
            }
            if store.needsZap {
                return (AMTheme.rayAmber, NSLocalizedString("CHANGED · ZAP", comment: ""))
            }
            // What the tool in hand does, as Raybox's touch-up hint.
            switch store.touchTool {
            case .magic: return (AMTheme.rayVermilion, NSLocalizedString("CLICK TO ERASE REGION", comment: ""))
            case .erase: return (AMTheme.rayVermilion, NSLocalizedString("DRAG TO ERASE", comment: ""))
            case .restore: return (AMTheme.plasmaMint, NSLocalizedString("DRAG TO RESTORE ORIGINAL", comment: ""))
            case .off: break
            }
            let w = Int(res.size.width), h = Int(res.size.height)
            let dot: Color? = item.flags.isEmpty ? nil : AMTheme.rayAmber
            return (dot, "\(NSLocalizedString(item.flags.isEmpty ? "READY" : "CHECK", comment: "")) · \(w)×\(h)")
        }
        return nil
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
                if let original = item.original, sweep < 1 || peekingOriginal {
                    ZStack {
                        Color(white: 1)
                        Image(nsImage: original).resizable().interpolation(.high).scaledToFit()
                    }
                    .mask(alignment: .trailing) {
                        Rectangle().frame(width: peekingOriginal ? g.size.width : g.size.width * (1 - sweep))
                    }
                    .allowsHitTesting(false)
                }
                if store.touchTool.isBrush, item.isDone, !peekingOriginal, let result = item.result {
                    BrushLayer(item: item, result: result, stage: g.size)
                }
                if store.touchTool == .magic, item.isDone, !peekingOriginal, let result = item.result {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture(coordinateSpace: .local) { p in
                            let w = result.size.width, h = result.size.height
                            guard w > 0, h > 0 else { return }
                            let f = min(g.size.width / w, g.size.height / h)
                            let x = Int(((p.x - (g.size.width - w * f) / 2) / f).rounded(.down))
                            let y = Int(((p.y - (g.size.height - h * f) / 2) / f).rounded(.down))
                            store.shoot(item.id, x: x, y: y, restore: NSEvent.modifierFlags.contains(.option))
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

    private func provider() -> NSItemProvider {
        store.outputForDrag(item.id).flatMap { NSItemProvider(contentsOf: $0) } ?? NSItemProvider()
    }
}

/// The erase and restore brushes on the result: the brush follows the pointer, the stroke shows while it is drawn,
/// and on release it goes to the store in the cut-out's pixels. A stroke may start a little outside the image, as in
/// Raybox. The mouse is read by an AppKit view, so the drag never moves the window (it is movable by its background).
private struct BrushLayer: View {
    @EnvironmentObject var store: Store
    @Environment(\.brushReadsTheMouse) private var readsTheMouse
    let item: Item
    let result: NSImage
    let stage: CGSize
    @State private var hover: CGPoint?
    @State private var live: [CGPoint] = []
    @State private var started = false

    var body: some View {
        let w = max(result.size.width, 1), h = max(result.size.height, 1)
        let f = min(stage.width / w, stage.height / h)
        let rect = CGRect(x: (stage.width - w * f) / 2, y: (stage.height - h * f) / 2, width: w * f, height: h * f)
        let diameter = max(4, CGFloat(store.brushSize.radius(width: Int(w), height: Int(h))) * 2 * f)
        let reach = rect.insetBy(dx: -diameter * 0.45, dy: -diameter * 0.45)
        let tint = store.touchTool == .restore ? AMTheme.plasmaMint : AMTheme.rayVermilion
        ZStack {
            if readsTheMouse {
                BrushCanvas(
                    onHover: { hover = $0 },
                    onStroke: { phase, p in
                        switch phase {
                        case .began, .moved:
                            // While a stroke is being written the next one is drawn all the same: the store queues it.
                            if !started {
                                guard reach.contains(p) else { return }
                                started = true
                            }
                            live.append(p)
                        case .ended:
                            let points = live
                            live = []
                            guard started, !points.isEmpty else { started = false; return }
                            started = false
                            let pixels = points.map { CGPoint(x: ($0.x - rect.minX) / f, y: ($0.y - rect.minY) / f) }
                            store.stroke(item.id, points: pixels, restore: store.touchTool == .restore, size: store.brushSize)
                        }
                    }
                )
            }
            if let first = live.first {
                Path { path in
                    path.move(to: first)
                    for p in live.dropFirst() { path.addLine(to: p) }
                    if live.count == 1 { path.addLine(to: first) }
                }
                .stroke(tint.opacity(0.5), style: StrokeStyle(lineWidth: diameter, lineCap: .round, lineJoin: .round))
                .mask(Rectangle().frame(width: rect.width, height: rect.height).position(x: rect.midX, y: rect.midY))
                .allowsHitTesting(false)
            }
            if let p = hover {
                Circle()
                    .stroke(tint, lineWidth: 1.5)
                    .frame(width: diameter, height: diameter)
                    .position(p)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// Off only in the offscreen snapshots: SwiftUI's ImageRenderer cannot draw AppKit views and paints a placeholder.
private struct BrushReadsTheMouseKey: EnvironmentKey { static let defaultValue = true }

extension EnvironmentValues {
    var brushReadsTheMouse: Bool {
        get { self[BrushReadsTheMouseKey.self] }
        set { self[BrushReadsTheMouseKey.self] = newValue }
    }
}

/// An AppKit view for the brush: it reports the pointer and the drag in its own top-left coordinates, never lets the
/// drag move the window, and takes the first click even when the window was not active.
struct BrushCanvas: NSViewRepresentable {
    enum Phase { case began, moved, ended }
    var onHover: (CGPoint?) -> Void
    var onStroke: (Phase, CGPoint) -> Void

    func makeNSView(context: Context) -> BrushCanvasView {
        let view = BrushCanvasView()
        view.onHover = onHover
        view.onStroke = onStroke
        return view
    }

    func updateNSView(_ view: BrushCanvasView, context: Context) {
        view.onHover = onHover
        view.onStroke = onStroke
    }
}

final class BrushCanvasView: NSView {
    var onHover: ((CGPoint?) -> Void)?
    var onStroke: ((BrushCanvas.Phase, CGPoint) -> Void)?
    private var tracking: NSTrackingArea?

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate,
                                                         .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func cursorUpdate(with event: NSEvent) { NSCursor.crosshair.set() }
    override func mouseEntered(with event: NSEvent) { onHover?(point(event)) }
    override func mouseMoved(with event: NSEvent) { onHover?(point(event)) }
    override func mouseExited(with event: NSEvent) {
        NSCursor.arrow.set()
        onHover?(nil)
    }
    override func mouseDown(with event: NSEvent) { onStroke?(.began, point(event)) }
    override func mouseDragged(with event: NSEvent) {
        onHover?(point(event))
        onStroke?(.moved, point(event))
    }
    override func mouseUp(with event: NSEvent) { onStroke?(.ended, point(event)) }

    private func point(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }
}

private struct AMChamberFlash: View {
    @State private var opacity: Double = 0.36
    var body: some View {
        Rectangle().fill(Color.white.opacity(0.42)).opacity(opacity)
            .onAppear { withAnimation(.easeOut(duration: 0.22)) { opacity = 0 } }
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
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
        }
    }

    @ViewBuilder private func dot(_ item: Item) -> some View {
        switch item.state {
        case .armed: Circle().fill(AMTheme.rayAmber).frame(width: 8, height: 8)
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
