import PhotosUI
import SwiftUI
import UIKit

/// Text, Sprechblasen und Zeichnen auf einem Bild. Jede Einblendung gilt ab
/// diesem Bild für einen wählbaren Bereich – eine Sprechblase bleibt so lange
/// stehen, wie die Figur spricht.
struct OverlayEditorView: View {
    @EnvironmentObject var store: ProjectStore
    let projectID: UUID
    let frameIndex: Int
    let onClose: () -> Void

    private enum Tool: String, CaseIterable, Identifiable {
        case select, text, bubble, pen, retouch, image
        var id: String { rawValue }
        var symbol: String {
            switch self {
            case .select: return "hand.point.up.left"
            case .text: return "textformat"
            case .bubble: return "bubble.left"
            case .pen: return "pencil.tip"
            case .retouch: return "bandage"
            case .image: return "photo.badge.plus"
            }
        }
        var label: LocalizedStringKey {
            switch self {
            case .select: return "Auswählen"
            case .text: return "Text"
            case .bubble: return "Sprechblase"
            case .pen: return "Stift"
            case .retouch: return "Halterung entfernen"
            case .image: return "Bild-Ebene"
            }
        }
    }

    @State private var tool: Tool = .text
    @State private var selectedID: UUID?
    @State private var image: UIImage?
    @State private var penColor: OverlayColor = .amber
    @State private var penWidth = 0.008
    @State private var liveStroke: [CGPoint] = []
    @State private var dragOffset: CGSize?
    @State private var showPhotoPicker = false
    @State private var photoItem: PhotosPickerItem?
    /// Retusche: Pinselstärke, gewähltes leeres Bild und Kandidat dafür
    @State private var retouchWidth = 0.04
    @State private var plateName: String?
    @State private var plateCandidate = 1

    private var project: Project? { store.projects.first { $0.id == projectID } }
    private var folder: URL? { project.map { store.folderURL(for: $0) } }
    /// Zeichnung genau dieses Bilds (alle Striche liegen in einer)
    private var drawing: FrameOverlay? { drawing(at: frameIndex, retouch: false) }
    /// Retusche genau dieses Bilds
    private var retouch: FrameOverlay? { drawing(at: frameIndex, retouch: true) }
    private func drawing(at index: Int, retouch: Bool) -> FrameOverlay? {
        (project?.overlays ?? []).first {
            $0.kind == .drawing && $0.isRetouch == retouch && $0.firstFrame == index && $0.lastFrame == index
        }
    }
    private var previousDrawing: FrameOverlay? {
        guard frameIndex > 0 else { return nil }
        guard var d = drawing(at: frameIndex - 1, retouch: false) else { return nil }
        d.paper = nil
        return d
    }
    private var frameCount: Int { project?.frameCount ?? 1 }
    private var overlays: [FrameOverlay] { (project?.overlays ?? []).filter { $0.covers(frameIndex) } }
    private var selected: FrameOverlay? { project?.overlays?.first { $0.id == selectedID } }

    var body: some View {
        VStack(spacing: 0) {
            header
            GeometryReader { geo in
                let rect = imageRect(in: geo.size)
                ZStack(alignment: .topLeading) {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFit()
                            .frame(width: rect.width, height: rect.height)
                            .position(x: rect.midX, y: rect.midY)
                    }
                    Canvas { ctx, _ in
                        ctx.withCGContext { cg in
                            cg.translateBy(x: rect.minX, y: rect.minY)
                            // Zwiebelhaut der Zeichnung des vorigen Bilds – zum Durchpausen
                            if let previous = previousDrawing {
                                cg.setAlpha(0.25)
                                OverlayRenderer.draw([previous], in: cg, size: rect.size)
                                cg.setAlpha(1)
                            }
                            var shown = overlays
                            if liveStroke.count > 0 {
                                let isRetouch = tool == .retouch
                                shown.append(FrameOverlay(kind: .drawing, firstFrame: frameIndex, lastFrame: frameIndex,
                                                          strokes: [OverlayStroke(points: liveStroke,
                                                                                  width: isRetouch ? retouchWidth : penWidth,
                                                                                  color: penColor)],
                                                          plateFilename: isRetouch ? plateName : nil))
                            }
                            OverlayRenderer.draw(shown, in: cg, size: rect.size, folder: folder, paperOpacity: 0.6,
                                                 showRetouchMask: tool == .retouch)
                            if let selected, selected.kind != .drawing {
                                let r = OverlayRenderer.frame(of: selected, size: rect.size, folder: folder).insetBy(dx: -6, dy: -6)
                                cg.setStrokeColor(UIColor.ffAmber.cgColor)
                                cg.setLineWidth(2)
                                cg.setLineDash(phase: 0, lengths: [6, 4])
                                cg.stroke(r)
                            }
                        }
                    }
                    .allowsHitTesting(false)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { value in dragChanged(value, rect: rect) }
                    .onEnded { value in dragEnded(value, rect: rect) })
                // Verschieben: Hand; Zeichnen und Platzieren: Fadenkreuz
                .macCursor(tool == .select ? .openHand : .crosshair, enabled: tool != .image)
            }
            .background(Color.black)
            inspector
        }
        .sheetMinSize(width: 640, height: 600)
        .darkSheet()
        .task {
            loadImage()
            // Zuletzt verwendetes leeres Bild weiterverwenden
            plateName = retouch?.plateFilename
                ?? Self.chosenPlates[projectID]
                ?? project?.overlays?.last(where: { $0.isRetouch })?.plateFilename
            plateCandidate = 1
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            photoItem = nil
            Task {
                guard let data = try? await item.loadTransferable(type: Data.self),
                      let overlay = store.addImageOverlay(data: data, at: frameIndex, in: projectID) else { return }
                selectedID = overlay.id
                tool = .select
            }
        }
    }

    // MARK: Kopf und Werkzeuge

    private var header: some View {
        HStack(spacing: 8) {
            Text("Bild \(frameIndex + 1)").font(Theme.caption(12)).tracking(1.2).textCase(.uppercase)
            Spacer()
            ForEach(Tool.allCases) { t in
                Button {
                    if t == .image { showPhotoPicker = true } else { tool = t }
                } label: {
                    Image(systemName: t.symbol)
                        .frame(width: 40, height: 34)
                        .background(tool == t ? Theme.amber : Color.clear)
                        .foregroundStyle(tool == t ? Color.black : Theme.paperOnDark)
                        .touchLabel(0, 1)
                }
                .buttonStyle(.plain)
                .touchButton(0, 1)
                .help(Text(t.label))
                .accessibilityLabel(Text(t.label))
            }
            Spacer()
            Button("Fertig", action: onClose).font(Theme.caption(12)).keyboardShortcut(.cancelAction)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.paperOnDark)
        .padding(12)
    }

    @ViewBuilder
    private var inspector: some View {
        VStack(alignment: .leading, spacing: 10) {
            if tool == .pen {
                HStack {
                    colorSwatches(selection: penColor) { penColor = $0 }
                    Spacer()
                    Text("Stärke").font(Theme.mono(11))
                    Slider(value: $penWidth, in: 0.003...0.03).frame(maxWidth: 160)
                }
                HStack {
                    Button("Letzten Strich zurück") { undoStroke() }
                    Spacer()
                    Text("Zeichnung gilt für dieses Bild.").font(Theme.mono(10)).opacity(0.6)
                }
                .font(Theme.mono(11))
                // Rotoskopie: über dem Foto zeichnen, im Film nur die Zeichnung
                Toggle(isOn: Binding(get: { drawing?.paper == true }, set: { setPaper($0) })) {
                    Text("Foto im Film durch Papier ersetzen (Rotoskopie)").font(Theme.mono(11))
                }
                .disabled(drawing == nil)
            } else if tool == .retouch {
                retouchInspector
            } else if let selected {
                if selected.kind == .image {
                    HStack {
                        Text("Größe").font(Theme.mono(11))
                        Slider(value: Binding(get: { selected.size }, set: { v in update { $0.size = v } }), in: 0.05...1)
                            .frame(maxWidth: 200)
                        Spacer()
                        Button { store.moveOverlay(id: selected.id, by: -1, in: projectID) } label: {
                            Label("Nach hinten", systemImage: "square.2.layers.3d.bottom.filled")
                        }
                        Button { store.moveOverlay(id: selected.id, by: 1, in: projectID) } label: {
                            Label("Nach vorn", systemImage: "square.2.layers.3d.top.filled")
                        }
                    }
                    .font(Theme.mono(11))
                }
                if selected.kind == .text || selected.kind == .bubble {
                    TextField("Text", text: Binding(get: { selected.text },
                                                    set: { new in update { $0.text = new } }), axis: .vertical)
                        .lineLimit(1...4)
                        .font(Theme.body)
                        .textFieldStyle(.roundedBorder)
                    HStack {
                        colorSwatches(selection: selected.color) { c in update { $0.color = c } }
                        Spacer()
                        Text("Größe").font(Theme.mono(11))
                        Slider(value: Binding(get: { selected.size }, set: { v in update { $0.size = v } }),
                               in: 0.025...0.15).frame(maxWidth: 160)
                    }
                }
                HStack {
                    Stepper(value: Binding(get: { selected.lastFrame + 1 },
                                           set: { v in update { $0.lastFrame = max($0.firstFrame, min(frameCount - 1, v - 1)) } }),
                            in: (selected.firstFrame + 1)...max(selected.firstFrame + 1, frameCount)) {
                        Text("Bild \(selected.firstFrame + 1) bis \(selected.lastFrame + 1)").font(Theme.mono(11))
                    }
                    Spacer()
                    Button(role: .destructive) {
                        store.removeOverlay(id: selected.id, in: projectID)
                        selectedID = nil
                    } label: { Label("Entfernen", systemImage: "trash") }
                }
                .font(Theme.mono(11))
            } else {
                Text(tool == .select
                     ? "Text oder Sprechblase antippen, um sie zu bearbeiten oder zu verschieben."
                     : "Ins Bild tippen, wo der Text stehen soll.")
                    .font(Theme.mono(11)).opacity(0.7)
            }
        }
        .foregroundStyle(Theme.paperOnDark)
        .padding(14)
    }

    private func colorSwatches(selection: OverlayColor, choose: @escaping (OverlayColor) -> Void) -> some View {
        HStack(spacing: 6) {
            ForEach(OverlayColor.allCases) { c in
                Button { choose(c) } label: {
                    Circle().fill(Color(uiColor: c.ui))
                        .frame(width: 24, height: 24)
                        .overlay(Circle().stroke(selection == c ? Theme.amber : Color.white.opacity(0.3),
                                                 lineWidth: selection == c ? 3 : 1))
                        .touchLabel(3, 6)
                }
                .buttonStyle(.plain)
                .touchButton(3, 6)
                .accessibilityLabel(Text(verbatim: c.rawValue))
            }
        }
    }

    // MARK: Gesten

    private func normalized(_ p: CGPoint, in rect: CGRect) -> CGPoint {
        CGPoint(x: min(1, max(0, (p.x - rect.minX) / rect.width)),
                y: min(1, max(0, (p.y - rect.minY) / rect.height)))
    }

    private func dragChanged(_ value: DragGesture.Value, rect: CGRect) {
        let p = normalized(value.location, in: rect)
        switch tool {
        case .pen:
            liveStroke.append(p)
        case .retouch:
            // Ohne leeres Bild gäbe es nichts, was die Halterung ersetzt
            if plateName != nil { liveStroke.append(p) }
        case .select:
            if dragOffset == nil {
                selectedID = hit(normalized(value.startLocation, in: rect), rect: rect)?.id
                dragOffset = .zero
            }
            if selected != nil, value.translation != .zero {
                let start = normalized(value.startLocation, in: rect)
                if let original = overlays.first(where: { $0.id == selectedID }) {
                    let dx = p.x - start.x, dy = p.y - start.y
                    if dragOffset == .zero { dragOffset = CGSize(width: original.x, height: original.y) }
                    let base = dragOffset ?? .zero
                    update { $0.x = min(1, max(0, base.width + dx)); $0.y = min(1, max(0, base.height + dy)) }
                }
            }
        case .text, .bubble, .image:
            break
        }
    }

    private func dragEnded(_ value: DragGesture.Value, rect: CGRect) {
        let p = normalized(value.location, in: rect)
        switch tool {
        case .pen:
            commitStroke()
        case .retouch:
            commitRetouchStroke()
        case .select, .image:
            dragOffset = nil
        case .text, .bubble:
            if let existing = hit(p, rect: rect) {
                selectedID = existing.id
            } else {
                let overlay = FrameOverlay(kind: tool == .text ? .text : .bubble,
                                           firstFrame: frameIndex,
                                           lastFrame: min(frameCount - 1, frameIndex + 11),
                                           x: p.x, y: p.y,
                                           text: tool == .text ? String(localized: "Text") : String(localized: "Hallo!"),
                                           size: 0.06,
                                           color: tool == .text ? .white : .white)
                store.upsertOverlay(overlay, in: projectID)
                selectedID = overlay.id
            }
            tool = .select
        }
    }

    private func hit(_ p: CGPoint, rect: CGRect) -> FrameOverlay? {
        let point = CGPoint(x: p.x * rect.width, y: p.y * rect.height)
        // Text liegt über Bildern – also zuerst Text, dann Bild-Ebenen (oberste zuerst)
        let candidates = overlays.filter { $0.kind == .text || $0.kind == .bubble }.reversed()
            + overlays.filter { $0.kind == .image }.reversed()
        return candidates.first { OverlayRenderer.frame(of: $0, size: rect.size, folder: folder).insetBy(dx: -10, dy: -10).contains(point) }
    }

    private func commitStroke() {
        guard !liveStroke.isEmpty else { return }
        let stroke = OverlayStroke(points: liveStroke, width: penWidth, color: penColor)
        liveStroke = []
        // Alle Striche dieses Bilds liegen in einer Zeichnung
        if var drawing = drawing {
            drawing.strokes.append(stroke)
            store.upsertOverlay(drawing, in: projectID)
        } else {
            store.upsertOverlay(FrameOverlay(kind: .drawing, firstFrame: frameIndex, lastFrame: frameIndex, strokes: [stroke]),
                                in: projectID)
        }
    }

    // MARK: Retusche (Halterung entfernen)

    @ViewBuilder
    private var retouchInspector: some View {
        HStack {
            Stepper(value: $plateCandidate, in: 1...max(1, frameCount)) {
                Text("Leeres Bild: Bild \(plateCandidate)").font(Theme.mono(11))
            }
            .frame(maxWidth: 240)
            Button("Übernehmen") { choosePlate() }
            Spacer()
            Text(plateName == nil ? "Noch kein leeres Bild" : "Leeres Bild gewählt")
                .font(Theme.mono(10)).opacity(0.6)
        }
        .font(Theme.mono(11))
        HStack {
            Text("Pinsel").font(Theme.mono(11))
            Slider(value: $retouchWidth, in: 0.01...0.15).frame(maxWidth: 160)
            Spacer()
            Button("Maske vom vorigen Bild") { copyPreviousRetouch() }
                .disabled(frameIndex == 0 || drawing(at: frameIndex - 1, retouch: true) == nil)
            Button("Letzten Strich zurück") { undoStroke() }
                .disabled(retouch == nil)
        }
        .font(Theme.mono(11))
        Text(plateName == nil
             ? "Erst ein Bild ohne Halterung wählen (danach darf es aus dem Film)."
             : "Über Halterung oder Draht malen. Dort zeigt der Film das leere Bild.")
            .font(Theme.mono(10)).opacity(0.7)
    }

    /// Zuletzt gewähltes leeres Bild je Werk – gilt auch für das nächste Bild,
    /// bevor dort gemalt wurde.
    private static var chosenPlates: [UUID: String] = [:]

    /// Bild als leeres Bild übernehmen (eigene Kopie im Werkordner).
    private func choosePlate() {
        guard let name = store.makeRetouchPlate(fromFrame: plateCandidate - 1, in: projectID) else { return }
        let old = plateName
        plateName = name
        Self.chosenPlates[projectID] = name
        // Die Retusche dieses Bilds zeigt ab jetzt das neue leere Bild
        if var r = retouch {
            r.plateFilename = name
            store.upsertOverlay(r, in: projectID)
        }
        if let old { store.releaseRetouchPlate(old, in: projectID) }
    }

    private func commitRetouchStroke() {
        guard !liveStroke.isEmpty, let plateName else { liveStroke = []; return }
        let stroke = OverlayStroke(points: liveStroke, width: retouchWidth, color: .amber)
        liveStroke = []
        if var r = retouch {
            r.strokes.append(stroke)
            r.plateFilename = plateName
            store.upsertOverlay(r, in: projectID)
        } else {
            store.upsertOverlay(FrameOverlay(kind: .drawing, firstFrame: frameIndex, lastFrame: frameIndex,
                                             strokes: [stroke], plateFilename: plateName), in: projectID)
        }
    }

    /// Die Halterung bewegt sich meist nur wenig: Maske des vorigen Bilds
    /// übernehmen und höchstens nachbessern.
    private func copyPreviousRetouch() {
        guard frameIndex > 0, let previous = drawing(at: frameIndex - 1, retouch: true) else { return }
        var r = retouch ?? FrameOverlay(kind: .drawing, firstFrame: frameIndex, lastFrame: frameIndex)
        r.strokes = previous.strokes
        r.plateFilename = previous.plateFilename
        plateName = previous.plateFilename
        Self.chosenPlates[projectID] = previous.plateFilename
        store.upsertOverlay(r, in: projectID)
    }

    private func setPaper(_ on: Bool) {
        guard var d = drawing else { return }
        d.paper = on ? true : nil
        store.upsertOverlay(d, in: projectID)
    }

    private func undoStroke() {
        guard var drawing = tool == .retouch ? retouch : drawing else { return }
        guard !drawing.strokes.isEmpty else { store.removeOverlay(id: drawing.id, in: projectID); return }
        drawing.strokes.removeLast()
        if drawing.strokes.isEmpty { store.removeOverlay(id: drawing.id, in: projectID) } else { store.upsertOverlay(drawing, in: projectID) }
    }

    private func update(_ change: (inout FrameOverlay) -> Void) {
        guard var overlay = selected else { return }
        change(&overlay)
        store.upsertOverlay(overlay, in: projectID)
    }

    // MARK: Bild

    private func imageRect(in size: CGSize) -> CGRect {
        guard let image, image.size.width > 0 else { return CGRect(origin: .zero, size: size) }
        let scale = min(size.width / image.size.width, size.height / image.size.height)
        let w = image.size.width * scale, h = image.size.height * scale
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }

    private func loadImage() {
        guard let project else { return }
        let urls = store.frameURLs(for: project)
        guard urls.indices.contains(frameIndex) else { return }
        image = UIImage.thumbnail(at: urls[frameIndex], maxPixelSize: 1600)
    }
}

/// Einblendungen über einem Bild im Studio-Betrachter.
struct OverlayLayer: View {
    let overlays: [FrameOverlay]
    var folder: URL? = nil
    var body: some View {
        Canvas { ctx, size in
            ctx.withCGContext { cg in OverlayRenderer.draw(overlays, in: cg, size: size, folder: folder) }
        }
        .allowsHitTesting(false)
    }
}
