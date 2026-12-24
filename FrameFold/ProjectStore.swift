import Foundation
import AVFoundation
import UIKit
import ImageIO

/// Ein Projekt = ein Werk von Aldo, dokumentiert über beliebig viele
/// Sessions (Live-Capture oder Video-Import). Frames liegen als JPEGs
/// im Documents-Verzeichnis, Metadaten in manifest.json.
struct Project: Identifiable, Codable {
    let id: UUID
    var name: String
    var createdAtISO: String
    var frameFilenames: [String]
    /// Papierkorb: entfernte Frames, 30 Tage wiederherstellbar (optional
    /// für Abwärtskompatibilität mit älteren Manifesten)
    var trashFilenames: [String]?
    /// Fortlaufende Frame-Nummer – verhindert Dateinamens-Kollisionen
    /// nach dem Löschen einzelner Frames
    var nextFrameNumber: Int?
    /// Musik- oder Tonspur für den Export (Datei im Werkordner, optional)
    var audioFilename: String?
    /// Notizen zu Bildnummern (1-basiert, wie im X-Sheet) – erscheinen im
    /// Studio, wenn genau dieses Bild als nächstes aufgenommen wird.
    var notes: [String: String]?
    /// Weitere Tonspuren (Studio) mit Einsatzbild und Lautstärke
    var audioTracks: [AudioTrack]?
    /// Dialog-Lesen: Mundformen je Bild und Figur
    var dialogue: [DialogueEntry]?
    /// Greenscreen: Farbe und Hintergrund für den Export
    var greenScreen: GreenScreen?
    /// Titelkarte vor und Abspann nach dem Film (leer = keiner)
    var titleText: String?
    var creditsText: String?
    /// Text, Sprechblasen und Zeichnungen über Bildbereichen
    var overlays: [FrameOverlay]?
    /// Kamerafahrten (Schwenk, Zoom) für den Export
    var cameraMoves: [CameraMove]? = nil
    /// Lichtstimmungen (DMX) je Bild und ob zwischen ihnen überblendet wird
    var lightCues: [LightCue]? = nil
    var lightFade: Bool? = nil
    /// Motion Control: Achspositionen je Bild und ob weich gefahren wird
    var motionKeys: [MotionKey]? = nil
    var motionSmooth: Bool? = nil
    /// Papierkorb: hinter welchem Bild ein entferntes Bild stand ("" = ganz
    /// vorn) – „Wiederherstellen“ setzt es dorthin zurück.
    var trashAfter: [String: String]? = nil
    /// Wann zuletzt ein Bild dazukam (ISO, UTC) – für „Weiterdrehen“ auf der
    /// Startseite. Ältere Werke haben keinen Eintrag, dort zählt das Anlegen.
    var lastFrameAtISO: String? = nil
    /// Mitgeliefertes Beispielwerk, an dem noch nicht selbst gedreht wurde
    var isSample: Bool? = nil

    /// Alle Tonspuren – die einfache Musikspur aus der Werkansicht zählt
    /// als erste, mit Einsatz bei Bild 1.
    var allAudioTracks: [AudioTrack] {
        var tracks = audioTracks ?? []
        if let audioFilename {
            tracks.insert(AudioTrack(id: Self.legacyTrackID, name: String(localized: "Musik"),
                                     filename: audioFilename), at: 0)
        }
        return tracks
    }
    static let legacyTrackID = UUID(uuidString: "00000000-0000-0000-0000-00000000F01D")!

    /// Figuren, für die es Dialog-Einträge gibt, in der Reihenfolge des Auftretens.
    var characters: [String] {
        var seen: [String] = []
        for entry in (dialogue ?? []).sorted(by: { $0.frame < $1.frame }) where !seen.contains(entry.character) {
            seen.append(entry.character)
        }
        return seen
    }

    func note(forFrame number: Int) -> String? { notes?[String(number)] }

    var frameCount: Int { frameFilenames.count }

    /// Anlagedatum im Format der Sprache und in der eigenen Zeitzone
    /// („18. Okt. 2026") – vorher das rohe ISO-Datum in UTC, das nachts einen
    /// Tag danebenlag.
    var createdDateText: String {
        guard let date = ISO8601DateFormatter().date(from: createdAtISO) else {
            return String(createdAtISO.prefix(10))
        }
        return date.formatted(date: .abbreviated, time: .omitted)
    }
    var trashCount: Int { trashFilenames?.count ?? 0 }
}

@MainActor
final class ProjectStore: ObservableObject {

    @Published private(set) var projects: [Project] = []

    private let root: URL
    private let defaults: UserDefaults

    convenience init() {
        #if targetEnvironment(macCatalyst)
        // Am Mac ist „Dokumente" der Ordner des Nutzers, nicht der der App –
        // dort hat ein Ordner namens „Projects" nichts verloren.
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FrameFold", isDirectory: true)
        #else
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        #endif
        #if DEBUG
        // Tests und Screenshots: eigener Ordner statt der echten Werke.
        if let custom = ProcessInfo.processInfo.environment["FF_STORE_ROOT"], !custom.isEmpty {
            self.init(root: URL(fileURLWithPath: custom, isDirectory: true))
            return
        }
        #endif
        self.init(root: base.appendingPathComponent("Projects", isDirectory: true))
    }

    /// Eigener Ordner – für Tests, die nicht an echte Werke dürfen.
    init(root: URL, defaults: UserDefaults = .standard) {
        self.root = root
        self.defaults = defaults
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        reload()
        for name in [UIApplication.willResignActiveNotification, UIApplication.willTerminateNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.flushPendingSaves() }
            }
        }
        stampLegacyTrashOnce()
        purgeOldTrash()
        Self.cleanTemporaryFiles()
    }

    /// Zwischendateien der App (Video-Importe, Exporte, PDFs, Titelkarten)
    /// räumt niemand sonst zeitnah weg – importierte Videos sind ganze
    /// Kopien, das wuchs auf Gigabyte. Beim Start fliegt alles, was älter
    /// als einen Tag ist; frische Dateien (etwa ein gerade geteilter Film)
    /// bleiben. Nur eigene Präfixe, im Hintergrund.
    nonisolated static func cleanTemporaryFiles(olderThan age: TimeInterval = 24 * 3600) {
        let prefixes = ["import-", "framefold-", "daumenkino-", "kontaktbogen-",
                        "faltvorlage-", "titlecard-", "ff-"]
        Task.detached(priority: .utility) {
            removeOldFiles(in: FileManager.default.temporaryDirectory, prefixes: prefixes, olderThan: age)
        }
    }

    /// Kern des Aufräumens, eigenständig testbar: entfernt in `dir` nur
    /// Einträge mit einem der Präfixe, die älter als `age` sind.
    nonisolated static func removeOldFiles(in dir: URL, prefixes: [String], olderThan age: TimeInterval) {
        let fm = FileManager.default
        let cutoff = Date().addingTimeInterval(-age)
        let items = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for url in items where prefixes.contains(where: { url.lastPathComponent.hasPrefix($0) }) {
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if let date, date < cutoff { try? fm.removeItem(at: url) }
        }
    }

    /// Bis 2.2 behielten Bilder im Papierkorb ihr Aufnahmedatum – die
    /// 30-Tage-Frist wäre für ältere Werke sofort abgelaufen. Einmalig
    /// beginnt sie für alles, was schon im Papierkorb liegt, jetzt.
    private func stampLegacyTrashOnce() {
        let key = "trashStampedOnce"
        guard !defaults.bool(forKey: key) else { return }
        for project in projects {
            let trashDir = directory(for: project).appendingPathComponent("trash", isDirectory: true)
            for filename in project.trashFilenames ?? [] {
                try? FileManager.default.setAttributes(
                    [.modificationDate: Date()],
                    ofItemAtPath: trashDir.appendingPathComponent(filename).path)
            }
        }
        defaults.set(true, forKey: key)
    }

    // MARK: Laden & Speichern

    func reload() {
        let dirs = (try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: nil)) ?? []
        projects = dirs.compactMap { dir in
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("manifest.json")),
                  let project = try? JSONDecoder().decode(Project.self, from: data) else {
                return Self.recoverProject(in: dir)
            }
            return project
        }
        .sorted { $0.createdAtISO > $1.createdAtISO }
    }

    /// Fehlt das Manifest oder ist es unlesbar, liegen die Bilder trotzdem
    /// noch im Ordner. Statt das Werk stillschweigend zu verlieren, wird es
    /// aus den Bilddateien wieder zusammengesetzt.
    private static func recoverProject(in dir: URL) -> Project? {
        guard let id = UUID(uuidString: dir.lastPathComponent),
              let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return nil }
        // Nur Bilder des Films (sechs Ziffern) – Ebenen und Hintergründe
        // liegen als .jpg daneben und sind keine Filmbilder.
        let frames = names.filter { $0.count == 10 && $0.hasSuffix(".jpg") && $0.prefix(6).allSatisfy(\.isNumber) }.sorted()
        guard !frames.isEmpty else { return nil }
        // Ein unlesbares Manifest (etwa aus einer neueren Fassung) aufheben
        // statt überschreiben: Darin stehen Reihenfolge, Ton und Texte.
        let manifest = dir.appendingPathComponent("manifest.json")
        if FileManager.default.fileExists(atPath: manifest.path) {
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            try? FileManager.default.moveItem(at: manifest, to: dir.appendingPathComponent("manifest.defekt-\(stamp).json"))
        }
        let created = (try? FileManager.default.attributesOfItem(atPath: dir.path)[.creationDate] as? Date) ?? Date()
        let project = Project(
            id: id, name: String(localized: "Wiederhergestelltes Werk"),
            createdAtISO: ISO8601DateFormatter().string(from: created),
            frameFilenames: frames, trashFilenames: nil, nextFrameNumber: nil, audioFilename: nil, notes: nil, audioTracks: nil, dialogue: nil,
            greenScreen: nil, titleText: nil, creditsText: nil, overlays: nil)
        if let data = try? JSONEncoder().encode(project) {
            try? data.write(to: dir.appendingPathComponent("manifest.json"), options: .atomic)
        }
        return project
    }

    private func directory(for project: Project) -> URL {
        root.appendingPathComponent(project.id.uuidString, isDirectory: true)
    }

    /// Manifest auf die Platte. Falsch, wenn das nicht ging (Speicher voll).
    @discardableResult
    private func write(_ project: Project) -> Bool {
        let dir = directory(for: project)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(project) else { return false }
        // Atomar: Bricht die App mitten im Schreiben ab (Akku, Absturz),
        // bleibt das alte Manifest stehen statt eines halben.
        return (try? data.write(to: dir.appendingPathComponent("manifest.json"), options: .atomic)) != nil
    }

    /// Gebündelte Schreibvorgänge je Werk (Tippen, Ziehen, Regler).
    private var pendingWrites: [UUID: Task<Void, Never>] = [:]

    /// Alles Gebündelte sofort schreiben – beim Verlassen der App.
    func flushPendingSaves() {
        let waiting = pendingWrites
        pendingWrites = [:]
        for (id, task) in waiting {
            task.cancel()
            if let project = projects.first(where: { $0.id == id }) { write(project) }
        }
    }

    /// Stand übernehmen und sichern. Mit `deferred` gilt er sofort im
    /// Speicher, die Datei folgt 0,3 s nach der letzten Änderung – beim
    /// Tippen und Ziehen schrieb sonst jeder Schritt das ganze Manifest.
    @discardableResult
    private func save(_ project: Project, deferred: Bool = false) -> Bool {
        var written = true
        pendingWrites[project.id]?.cancel()
        pendingWrites[project.id] = nil
        if deferred {
            let id = project.id
            pendingWrites[id] = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard !Task.isCancelled, let self else { return }
                self.pendingWrites[id] = nil
                if let current = self.projects.first(where: { $0.id == id }) { self.write(current) }
            }
        } else {
            written = write(project)
        }
        // Nur das eine Projekt im Speicher aktualisieren. Das frühere
        // reload() las nach JEDEM aufgenommenen Bild sämtliche Manifeste
        // von der Platte – auf dem Hauptthread, mitten in der Aufnahme.
        if let idx = projects.firstIndex(where: { $0.id == project.id }) {
            projects[idx] = project
        } else {
            projects.append(project)
            projects.sort { $0.createdAtISO > $1.createdAtISO }
        }
        // Titelbild bleibt, solange das erste Bild dasselbe ist
        return written
    }

    // MARK: API

    /// Leerer Name: Statt still nichts zu tun, bekommt das Werk eine Nummer.
    func createProject(name: String) -> Project {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let project = Project(
            id: UUID(),
            name: trimmed.isEmpty ? String(localized: "Werk \(projects.count + 1)") : trimmed,
            createdAtISO: ISO8601DateFormatter().string(from: Date()),
            frameFilenames: [],
            trashFilenames: nil,
            nextFrameNumber: 0,
            audioFilename: nil,
            notes: nil,
            audioTracks: nil,
            dialogue: nil,
            greenScreen: nil,
            titleText: nil,
            creditsText: nil,
            overlays: nil)
        save(project)
        return project
    }

    /// Fortlaufende Nummer für neue Frames – bei alten Manifesten aus dem
    /// höchsten vorhandenen Dateinamen abgeleitet.
    private func nextNumber(for project: Project) -> Int {
        // Nie unter die vorhandenen Nummern – sonst überschriebe ein neues
        // Bild ein altes (etwa nach einem Import mit falscher Angabe)
        let all = project.frameFilenames + (project.trashFilenames ?? [])
        let maxExisting = all.compactMap { Int($0.prefix(6)) }.filter { $0 >= 0 && $0 < 999_999 }.max() ?? -1
        return min(999_999, max(project.nextFrameNumber ?? 0, maxExisting + 1))
    }

    func delete(_ project: Project) {
        pendingWrites[project.id]?.cancel()
        pendingWrites[project.id] = nil
        try? FileManager.default.removeItem(at: directory(for: project))
        projects.removeAll { $0.id == project.id }
        thumbnailCache[project.id] = nil
    }

    func rename(_ project: Project, to name: String) {
        recordUndo(project.id, String(localized: "Umbenennen"))
        var updated = project
        updated.name = name
        save(updated)
    }

    // MARK: Werk als Datei

    /// Schreibt das Werk als eine `.framefold`-Datei in einen temporären
    /// Ordner – ohne Papierkorb, der bleibt auf diesem Gerät.
    func exportPackage(of project: Project) async throws -> URL {
        var clean = project
        clean.trashFilenames = nil
        clean.trashAfter = nil
        let manifest = try JSONEncoder().encode(clean)
        let dir = directory(for: project)
        // Nur, was das Werk wirklich verwendet – keine verwaisten Dateien
        let used = Set(project.frameFilenames + project.allAudioTracks.map(\.filename)
                       + [project.greenScreen?.backgroundFilename].compactMap { $0 }
                       + (project.overlays ?? []).flatMap(\.fileNames))
        let outDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ff-werk-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let target = outDir.appendingPathComponent(WorkPackage.filename(for: project.name))
        try await Task.detached(priority: .userInitiated) {
            try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
            let manifestURL = outDir.appendingPathComponent("manifest.json")
            try manifest.write(to: manifestURL)
            let names = (try FileManager.default.contentsOfDirectory(atPath: dir.path))
                .filter { WorkPackage.isSafe($0) && used.contains($0) }
                // Nur Dateien – der Papierkorb liegt als Unterordner daneben
                .filter { (try? dir.appendingPathComponent($0).resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
                .sorted()
            let files = [("manifest.json", manifestURL)] + names.map { ($0, dir.appendingPathComponent($0)) }
            try WorkPackage.write(files: files.map { (name: $0.0, url: $0.1) }, to: target)
            try? FileManager.default.removeItem(at: manifestURL)
        }.value
        return target
    }

    /// Liest eine `.framefold`-Datei als neues Werk ein. Es bekommt eine
    /// neue Kennung – zweimal importiert ergibt zwei Werke, nichts wird
    /// überschrieben.
    @discardableResult
    func importPackage(from source: URL) async throws -> Project {
        let accessing = source.startAccessingSecurityScopedResource()
        defer { if accessing { source.stopAccessingSecurityScopedResource() } }
        let id = UUID()
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("ff-import-\(id.uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        let names = Set(try await Task.detached(priority: .userInitiated) {
            try WorkPackage.read(source, into: staging)
        }.value)
        guard let data = try? Data(contentsOf: staging.appendingPathComponent("manifest.json")),
              var json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw WorkPackage.Failure.noManifest
        }
        json["id"] = id.uuidString
        json["createdAtISO"] = ISO8601DateFormatter().string(from: Date())
        json["trashFilenames"] = nil
        json["trashAfter"] = nil
        json["isSample"] = nil
        json["lastFrameAtISO"] = nil
        guard let project = try? JSONDecoder().decode(Project.self, from: JSONSerialization.data(withJSONObject: json)) else {
            throw WorkPackage.Failure.noManifest
        }
        // Fremdes Werk: Namen, Zahlen und Medien prüfen, bevor etwas davon
        // in den Speicher kommt
        let checked = try await Task.detached(priority: .userInitiated) {
            let verified = ImportCheck.usableFiles(names, in: staging)
            return ImportCheck.sanitized(project, files: verified)
        }.value
        let target = directory(for: checked)
        let keep = Set(checked.frameFilenames + checked.allAudioTracks.map(\.filename)
                       + [checked.greenScreen?.backgroundFilename].compactMap { $0 }
                       + (checked.overlays ?? []).flatMap(\.fileNames))
        // Nur Verwendetes übernehmen – keine Füllmengen, kein „trash“
        try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            try fm.createDirectory(at: target, withIntermediateDirectories: true)
            for name in keep {
                try fm.moveItem(at: staging.appendingPathComponent(name), to: target.appendingPathComponent(name))
            }
        }.value
        save(checked)
        return checked
    }

    /// Hängt ein Bild als neuen Frame an (Live-Capture). Gibt den
    /// Dateinamen zurück – oder nil, wenn das Bild nicht gespeichert werden
    /// konnte (etwa weil der Speicher voll ist).
    @discardableResult
    func appendFrame(jpegData: Data, to project: Project) -> String? {
        var updated = project
        let number = nextNumber(for: updated)
        let filename = String(format: "%06d.jpg", number)
        let dir = directory(for: updated)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        do {
            try jpegData.write(to: dir.appendingPathComponent(filename))
            updated.frameFilenames.append(filename)
            updated.nextFrameNumber = number + 1
            updated.lastFrameAtISO = ISO8601DateFormatter().string(from: Date())
            updated.isSample = nil   // Wer am Beispiel weiterdreht, macht es zu seinem Werk
            guard save(updated) else {
                // Manifest ließ sich nicht schreiben: Das Bild wäre nach dem
                // nächsten Start verschwunden. Zurücknehmen und es melden.
                try? FileManager.default.removeItem(at: dir.appendingPathComponent(filename))
                if let idx = projects.firstIndex(where: { $0.id == project.id }) { projects[idx] = project }
                return nil
            }
            // „Rückgängig“ stellt ganze Stände wieder her. Ein älterer Stand
            // kennt dieses Bild nicht und würde es in den Papierkorb legen,
            // ohne dass es dort gelistet ist. Darum endet hier der Verlauf.
            undoManager?.removeAllActions(withTarget: self)
            lastUndoKey = nil
            return filename
        } catch {
            return nil
        }
    }

    /// Ersetzt ein Bild an seiner Stelle („Neu aufnehmen“). Das alte wandert
    /// in den Papierkorb (30 Tage wiederherstellbar). Gibt den neuen
    /// Dateinamen zurück – oder nil, wenn das alte Bild nicht mehr im Werk
    /// ist oder das neue nicht gespeichert werden konnte.
    @discardableResult
    func replaceFrame(named old: String, jpegData: Data, in project: Project) -> String? {
        guard let index = project.frameFilenames.firstIndex(of: old) else { return nil }
        recordUndo(project.id, String(localized: "Neu aufnehmen"))
        var updated = project
        let number = nextNumber(for: updated)
        let filename = String(format: "%06d.jpg", number)
        let dir = directory(for: updated)
        do {
            try jpegData.write(to: dir.appendingPathComponent(filename))
        } catch {
            return nil
        }
        let trashDir = dir.appendingPathComponent("trash", isDirectory: true)
        try? FileManager.default.createDirectory(at: trashDir, withIntermediateDirectories: true)
        let target = trashDir.appendingPathComponent(old)
        try? FileManager.default.moveItem(at: dir.appendingPathComponent(old), to: target)
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: target.path)
        updated.trashFilenames = (updated.trashFilenames ?? []) + [old]
        var after = updated.trashAfter ?? [:]
        after[old] = index > 0 ? updated.frameFilenames[index - 1] : ""
        updated.trashAfter = after
        updated.frameFilenames[index] = filename
        updated.nextFrameNumber = number + 1
        save(updated)
        return filename
    }

    /// Übernimmt eine Audiodatei als Tonspur des Werks (Kopie im Werkordner;
    /// die Quelle darf danach verschwinden). Eine vorige Spur wird ersetzt.
    @discardableResult
    func setAudio(from source: URL, for project: Project) -> Bool {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let ext = source.pathExtension.isEmpty ? "m4a" : source.pathExtension.lowercased()
        let filename = "ton-\(UUID().uuidString.prefix(8)).\(ext)"
        let dir = directory(for: project)
        do {
            try FileManager.default.copyItem(at: source, to: dir.appendingPathComponent(filename))
        } catch {
            return false
        }
        recordUndo(project.id, String(localized: "Ton"))
        removeAudioFile(of: project)
        var updated = project
        updated.audioFilename = filename
        save(updated)
        return true
    }

    func removeAudio(from project: Project) {
        recordUndo(project.id, String(localized: "Ton"))
        removeAudioFile(of: project)
        var updated = project
        updated.audioFilename = nil
        save(updated)
    }

    private func removeAudioFile(of project: Project) {
        guard let name = project.audioFilename else { return }
        discardFile(name, of: project)
    }

    /// Notiz zu Bild `number` setzen; leerer Text entfernt sie.
    func setNote(_ text: String, forFrame number: Int, in project: Project) {
        recordUndo(project.id, String(localized: "Notiz"), coalesce: "note-\(number)")
        var updated = project
        var notes = updated.notes ?? [:]
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        notes[String(number)] = trimmed.isEmpty ? nil : trimmed
        updated.notes = notes.isEmpty ? nil : notes
        save(updated, deferred: true)
    }

    // MARK: Tonspuren (Studio)

    /// Nimmt eine Audiodatei als weitere Tonspur auf (Kopie im Werkordner).
    @discardableResult
    func addAudioTrack(from source: URL, startFrame: Int = 0, name: String? = nil, to project: Project) -> AudioTrack? {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let ext = source.pathExtension.isEmpty ? "m4a" : source.pathExtension.lowercased()
        let filename = "spur-\(UUID().uuidString.prefix(8)).\(ext)"
        do {
            try FileManager.default.copyItem(at: source, to: directory(for: project).appendingPathComponent(filename))
        } catch {
            return nil
        }
        let track = AudioTrack(name: name ?? source.deletingPathExtension().lastPathComponent,
                               filename: filename, startFrame: startFrame)
        recordUndo(project.id, String(localized: "Tonspur"))
        var updated = projects.first(where: { $0.id == project.id }) ?? project
        updated.audioTracks = (updated.audioTracks ?? []) + [track]
        save(updated)
        return track
    }

    /// Einsatz, Lautstärke oder Stumm einer Spur ändern – immer am aktuellen
    /// Stand des Werks, nie an einer veralteten Kopie aus der Ansicht. Die
    /// einfache Musikspur wird dabei zur gewöhnlichen Spur und behält ihre
    /// Kennung; ein zweiter Aufruf mit derselben Kennung ändert sie nur.
    func updateAudioTrack(id: UUID, in projectID: UUID, _ change: (inout AudioTrack) -> Void) {
        recordUndo(projectID, String(localized: "Tonspur"), coalesce: "track-\(id)")
        guard var updated = projects.first(where: { $0.id == projectID }) else { return }
        if let i = updated.audioTracks?.firstIndex(where: { $0.id == id }) {
            change(&updated.audioTracks![i])
        } else if id == Project.legacyTrackID, let legacy = updated.allAudioTracks.first(where: { $0.id == id }) {
            var promoted = legacy
            change(&promoted)
            updated.audioFilename = nil
            updated.audioTracks = [promoted] + (updated.audioTracks ?? [])
        } else {
            return
        }
        save(updated, deferred: true)
    }

    func updateAudioTrack(_ track: AudioTrack, in project: Project) {
        updateAudioTrack(id: track.id, in: project.id) { $0 = track }
    }

    func removeAudioTrack(_ track: AudioTrack, from project: Project) {
        guard var updated = projects.first(where: { $0.id == project.id }) else { return }
        guard let stored = updated.audioTracks?.first(where: { $0.id == track.id }) else {
            if track.id == Project.legacyTrackID { removeAudio(from: updated) }
            return
        }
        recordUndo(project.id, String(localized: "Tonspur"))
        updated.audioTracks?.removeAll { $0.id == track.id }
        if updated.audioTracks?.isEmpty == true { updated.audioTracks = nil }
        // Die Datei nur löschen, wenn keine andere Spur sie noch nutzt
        if !(updated.allAudioTracks.contains { $0.filename == stored.filename }) {
            discardFile(stored.filename, of: updated)
        }
        save(updated)
    }

    /// Datei im Werkordner – nil, wenn der Name aus dem Ordner herausführen
    /// könnte. Vor jedem Löschen oder Verschieben benutzen.
    private func safeFileURL(_ name: String, in project: Project) -> URL? {
        WorkPackage.isSafe(name) ? directory(for: project).appendingPathComponent(name) : nil
    }

    /// Nicht mehr gebrauchte Ton- oder Hintergrunddatei in den Papierkorb
    /// des Werks legen statt zu löschen – „Rückgängig“ holt sie zurück, nach
    /// 30 Tagen räumt `purgeOldTrash` sie weg.
    private func discardFile(_ name: String, of project: Project) {
        guard let url = safeFileURL(name, in: project) else { return }
        let trashDir = directory(for: project).appendingPathComponent("trash", isDirectory: true)
        try? FileManager.default.createDirectory(at: trashDir, withIntermediateDirectories: true)
        let target = trashDir.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: target)
        try? FileManager.default.moveItem(at: url, to: target)
        // Zeitstempel = Wegwerfzeit, damit die 30 Tage ab jetzt zählen
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: target.path)
    }

    func url(for track: AudioTrack, in project: Project) -> URL {
        directory(for: project).appendingPathComponent(track.filename)
    }

    // MARK: Rückgängig

    /// Die Undo-Verwaltung des Fensters (⌘Z, Bearbeiten-Menü, Schütteln am
    /// iPhone). Gesetzt von der Oberfläche; ohne sie wird nichts vermerkt.
    weak var undoManager: UndoManager?
    private var lastUndoKey: (String, Date)?

    /// Stand des Werks vor einer Änderung vermerken. Mehrere schnelle
    /// Änderungen am selben Ding (Text tippen, Sprechblase ziehen) werden zu
    /// einem Schritt zusammengefasst.
    private func recordUndo(_ projectID: UUID, _ name: String, coalesce key: String? = nil) {
        guard let undoManager, let before = projects.first(where: { $0.id == projectID }) else { return }
        if let key, let last = lastUndoKey, last.0 == key, Date().timeIntervalSince(last.1) < 1.5 {
            lastUndoKey = (key, Date())
            return
        }
        lastUndoKey = key.map { ($0, Date()) }
        undoManager.registerUndo(withTarget: self) { store in
            MainActor.assumeIsolated { store.applyUndo(before) }
        }
        undoManager.setActionName(name)
    }

    /// Einen vermerkten Stand wiederherstellen – und den jetzigen für
    /// „Wiederholen“ vermerken. Bilddateien wandern dabei zwischen Werk und
    /// Papierkorb, damit Liste und Ordner zusammenpassen.
    private func applyUndo(_ snapshot: Project) {
        guard let current = projects.first(where: { $0.id == snapshot.id }) else { return }
        lastUndoKey = nil
        undoManager?.registerUndo(withTarget: self) { store in
            MainActor.assumeIsolated { store.applyUndo(current) }
        }
        let dir = directory(for: snapshot)
        let trashDir = dir.appendingPathComponent("trash", isDirectory: true)
        let fm = FileManager.default
        try? fm.createDirectory(at: trashDir, withIntermediateDirectories: true)
        for name in snapshot.frameFilenames where !fm.fileExists(atPath: dir.appendingPathComponent(name).path) {
            try? fm.moveItem(at: trashDir.appendingPathComponent(name), to: dir.appendingPathComponent(name))
        }
        for name in snapshot.trashFilenames ?? [] where !snapshot.frameFilenames.contains(name)
            && fm.fileExists(atPath: dir.appendingPathComponent(name).path) {
            try? fm.moveItem(at: dir.appendingPathComponent(name), to: trashDir.appendingPathComponent(name))
        }
        // Ton- und Hintergrunddateien, die der wiederhergestellte Stand
        // braucht, liegen inzwischen vielleicht im Papierkorb
        let needed = snapshot.allAudioTracks.map(\.filename) + [snapshot.greenScreen?.backgroundFilename].compactMap { $0 }
            + (snapshot.overlays ?? []).flatMap(\.fileNames)
        for name in needed where WorkPackage.isSafe(name) && !fm.fileExists(atPath: dir.appendingPathComponent(name).path) {
            try? fm.moveItem(at: trashDir.appendingPathComponent(name), to: dir.appendingPathComponent(name))
        }
        // Bilder, die erst nach dem Stand entstanden sind (Verdoppeln, Halten),
        // in den Papierkorb – sonst blieben sie verwaist im Ordner liegen
        let known = Set(snapshot.frameFilenames + (snapshot.trashFilenames ?? []))
        for name in current.frameFilenames where !known.contains(name) && WorkPackage.isSafe(name)
            && fm.fileExists(atPath: dir.appendingPathComponent(name).path) {
            try? fm.moveItem(at: dir.appendingPathComponent(name), to: trashDir.appendingPathComponent(name))
            try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: trashDir.appendingPathComponent(name).path)
        }
        var restored = snapshot
        // Fortlaufende Nummer nie zurückdrehen – sonst überschriebe das
        // nächste Bild eine Datei, die noch im Papierkorb liegt.
        restored.nextFrameNumber = max(snapshot.nextFrameNumber ?? 0, current.nextFrameNumber ?? 0)
        save(restored)
    }

    // MARK: Beispielwerk

    /// Beim allerersten Start ein kleines Beispielwerk anlegen (die Faltung
    /// aus dem Spot, 22 Bilder): So gibt es sofort etwas zum Abspielen,
    /// Exportieren und Ausprobieren. Nur einmal je Installation und nur, wenn
    /// noch kein Werk existiert.
    func createSampleIfNeeded() async {
        let key = "didCreateSample"
        guard !defaults.bool(forKey: key) else { return }
        defaults.set(true, forKey: key)
        guard projects.isEmpty else { return }
        // Bilder im Hintergrund vorbereiten – der allererste Start soll
        // nicht stocken
        let images: [Data] = await Task.detached(priority: .utility) {
            (1...22).compactMap { n in
                UIImage(named: String(format: "sample-%02d", n))?.jpegData(compressionQuality: 0.85)
            }
        }.value
        guard projects.isEmpty, !images.isEmpty else { return }
        var project = createProject(name: String(localized: "Beispiel: Faltung"))
        for data in images {
            guard let current = projects.first(where: { $0.id == project.id }) else { continue }
            appendFrame(jpegData: data, to: current)
        }
        if let current = projects.first(where: { $0.id == project.id }) { project = current }
        if project.frameCount == 0 { delete(project); return }
        project.isSample = true
        project.lastFrameAtISO = nil
        save(project)
    }

    /// Beispielwerk, auch aus Fassungen vor der Kennzeichnung: Name und
    /// Bildzahl wie mitgeliefert, und seither kein eigenes Bild dazu.
    private func isUntouchedSample(_ project: Project) -> Bool {
        if project.isSample == true { return true }
        return project.lastFrameAtISO == nil && project.frameCount == 22
            && project.name == String(localized: "Beispiel: Faltung")
    }

    /// Das eigene Werk, an dem zuletzt gedreht wurde – für „Weiterdrehen“.
    var continuableProject: Project? {
        projects
            .filter { $0.frameCount > 0 && !isUntouchedSample($0) }
            .max { ($0.lastFrameAtISO ?? $0.createdAtISO) < ($1.lastFrameAtISO ?? $1.createdAtISO) }
    }

    // MARK: Text, Sprechblasen, Zeichnungen

    /// Einblendung anlegen oder ändern (gleiche Kennung = ersetzen).
    func upsertOverlay(_ overlay: FrameOverlay, in projectID: UUID) {
        recordUndo(projectID, String(localized: "Text & Zeichnen"), coalesce: "overlay-\(overlay.id)")
        guard var updated = projects.first(where: { $0.id == projectID }) else { return }
        var all = updated.overlays ?? []
        if let i = all.firstIndex(where: { $0.id == overlay.id }) { all[i] = overlay } else { all.append(overlay) }
        updated.overlays = all
        save(updated, deferred: true)
    }

    func removeOverlay(id: UUID, in projectID: UUID) {
        guard var updated = projects.first(where: { $0.id == projectID }),
              let removed = updated.overlays?.first(where: { $0.id == id }) else { return }
        recordUndo(projectID, String(localized: "Text & Zeichnen"))
        updated.overlays?.removeAll { $0.id == id }
        if updated.overlays?.isEmpty == true { updated.overlays = nil }
        for name in removed.fileNames where !(updated.overlays ?? []).contains(where: { $0.fileNames.contains(name) }) {
            discardFile(name, of: updated)
        }
        save(updated)
    }

    /// Bild als Ebene über die Bilder ab `frame` legen (12 Bilder lang).
    @discardableResult
    func addImageOverlay(data: Data, at frame: Int, in projectID: UUID) -> FrameOverlay? {
        guard let project = projects.first(where: { $0.id == projectID }),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source) as String? else { return nil }
        let ext = type == "public.png" ? "png" : "jpg"
        let filename = "ebene-\(UUID().uuidString.prefix(8)).\(ext)"
        let stored: Data?
        if ext == "png" { stored = data }
        else {
            // Alles außer PNG als JPEG ablegen (HEIC, TIFF …)
            stored = UIImage.thumbnail(data: data, maxPixelSize: 4096)?.jpegData(compressionQuality: 0.9)
        }
        guard let stored, (try? stored.write(to: directory(for: project).appendingPathComponent(filename))) != nil else { return nil }
        let overlay = FrameOverlay(kind: .image, firstFrame: frame,
                                   lastFrame: min(max(frame, project.frameCount - 1), frame + 11),
                                   x: 0.5, y: 0.5, size: 0.4, imageFilename: filename)
        upsertOverlay(overlay, in: projectID)
        return overlay
    }

    /// Leeres Bild für die Retusche: Kopie eines Bilds des Werks (ohne Halterung).
    /// Als eigene Datei, damit das Bild danach aus dem Film entfernt werden kann.
    func makeRetouchPlate(fromFrame index: Int, in projectID: UUID) -> String? {
        guard let project = projects.first(where: { $0.id == projectID }) else { return nil }
        let urls = frameURLs(for: project)
        guard urls.indices.contains(index) else { return nil }
        let filename = "leer-\(UUID().uuidString.prefix(8)).jpg"
        let target = directory(for: project).appendingPathComponent(filename)
        guard (try? FileManager.default.copyItem(at: urls[index], to: target)) != nil else { return nil }
        return filename
    }

    /// Leeres Bild wieder weglegen, wenn keine Retusche es mehr verwendet.
    func releaseRetouchPlate(_ name: String, in projectID: UUID) {
        guard let project = projects.first(where: { $0.id == projectID }),
              !(project.overlays ?? []).contains(where: { $0.fileNames.contains(name) }) else { return }
        discardFile(name, of: project)
    }

    /// Ebene in der Reihenfolge verschieben (1 = nach vorn, −1 = nach hinten).
    func moveOverlay(id: UUID, by offset: Int, in projectID: UUID) {
        guard var updated = projects.first(where: { $0.id == projectID }),
              var all = updated.overlays, let i = all.firstIndex(where: { $0.id == id }) else { return }
        let target = min(max(0, i + offset), all.count - 1)
        guard target != i else { return }
        recordUndo(projectID, String(localized: "Ebene"))
        all.insert(all.remove(at: i), at: target)
        updated.overlays = all
        save(updated)
    }

    // MARK: Greenscreen, Titel

    /// Greenscreen-Farbe setzen (`.none` schaltet ab, der Hintergrund bleibt gemerkt).
    func setGreenScreenKey(_ key: ChromaKey, in projectID: UUID) {
        recordUndo(projectID, String(localized: "Greenscreen"))
        guard var updated = projects.first(where: { $0.id == projectID }) else { return }
        var green = updated.greenScreen ?? GreenScreen()
        green.key = key
        updated.greenScreen = green
        save(updated)
    }

    /// Hintergrundbild oder -film übernehmen (Kopie im Werkordner).
    @discardableResult
    func setGreenScreenBackground(from source: URL, in projectID: UUID) -> Bool {
        guard var updated = projects.first(where: { $0.id == projectID }) else { return false }
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let ext = source.pathExtension.isEmpty ? "jpg" : source.pathExtension.lowercased()
        let filename = "hintergrund-\(UUID().uuidString.prefix(8)).\(ext)"
        do {
            try FileManager.default.copyItem(at: source, to: directory(for: updated).appendingPathComponent(filename))
        } catch {
            return false
        }
        recordUndo(projectID, String(localized: "Greenscreen"))
        var green = updated.greenScreen ?? GreenScreen()
        if let old = green.backgroundFilename {
            discardFile(old, of: updated)
        }
        green.backgroundFilename = filename
        updated.greenScreen = green
        save(updated)
        return true
    }

    func greenScreenBackgroundURL(for project: Project) -> URL? {
        project.greenScreen?.backgroundFilename.map { directory(for: project).appendingPathComponent($0) }
    }

    /// Motion-Control-Schlüssel des Werks setzen.
    func setMotionKeys(_ keys: [MotionKey], smooth: Bool, in projectID: UUID) {
        recordUndo(projectID, String(localized: "Motion Control"), coalesce: "motion-\(projectID)")
        guard var updated = projects.first(where: { $0.id == projectID }) else { return }
        updated.motionKeys = keys.isEmpty ? nil : keys.sorted { $0.frame < $1.frame }
        updated.motionSmooth = smooth ? true : nil
        save(updated, deferred: true)
    }

    /// Lichtstimmungen des Werks setzen.
    func setLightCues(_ cues: [LightCue], fade: Bool, in projectID: UUID) {
        recordUndo(projectID, String(localized: "Licht"), coalesce: "light-\(projectID)")
        guard var updated = projects.first(where: { $0.id == projectID }) else { return }
        updated.lightCues = cues.isEmpty ? nil : cues.sorted { $0.frame < $1.frame }
        updated.lightFade = fade ? true : nil
        save(updated, deferred: true)
    }

    /// Kamerafahrten des Werks ersetzen (leer = keine).
    func setCameraMoves(_ moves: [CameraMove], in projectID: UUID) {
        recordUndo(projectID, String(localized: "Kamerafahrt"), coalesce: "moves-\(projectID)")
        guard var updated = projects.first(where: { $0.id == projectID }) else { return }
        updated.cameraMoves = moves.isEmpty ? nil : moves
        save(updated, deferred: true)
    }

    func setTitles(title: String?, credits: String?, in projectID: UUID) {
        guard var updated = projects.first(where: { $0.id == projectID }) else { return }
        recordUndo(projectID, String(localized: "Titel und Abspann"), coalesce: "titles-\(projectID)")
        updated.titleText = title
        updated.creditsText = credits
        save(updated, deferred: true)
    }

    // MARK: Dialog-Lesen

    /// Setzt (oder löscht mit `phoneme == nil`) den Eintrag einer Figur in einem Bild.
    func setDialogue(frame: Int, character: String, phoneme: Phoneme?, word: String?, in project: Project) {
        recordUndo(project.id, String(localized: "X-Sheet"), coalesce: "dialogue-\(frame)-\(character)")
        var updated = project
        var entries = updated.dialogue ?? []
        entries.removeAll { $0.frame == frame && $0.character == character }
        if let phoneme {
            let trimmed = word?.trimmingCharacters(in: .whitespacesAndNewlines)
            entries.append(DialogueEntry(frame: frame, character: character, phoneme: phoneme,
                                         word: trimmed?.isEmpty == false ? trimmed : nil))
        }
        updated.dialogue = entries.isEmpty ? nil : entries.sorted { ($0.frame, $0.character) < ($1.frame, $1.character) }
        save(updated, deferred: true)
    }

    /// Ersetzt alle Einträge einer Figur (automatisches Lesen).
    func replaceDialogue(of character: String, with entries: [DialogueEntry], in project: Project) {
        recordUndo(project.id, String(localized: "X-Sheet"))
        var updated = project
        var all = (updated.dialogue ?? []).filter { $0.character != character }
        all += entries
        updated.dialogue = all.isEmpty ? nil : all.sorted { ($0.frame, $0.character) < ($1.frame, $1.character) }
        save(updated)
    }

    /// Text, Sprechblasen, Zeichnungen, Ebenen und Kamerafahrten hängen an
    /// Bildern, gespeichert sind Bildnummern. Nach Entfernen, Verdoppeln,
    /// Halten, Umstellen oder Wiederherstellen ziehen sie hier mit – sonst
    /// läge die Zeichnung auf dem falschen Foto. Ton, Dialog, Licht und
    /// Motion Control bleiben, wo sie sind: Sie folgen der Zeit, nicht dem Bild.
    private func followFrames(_ project: inout Project, from old: [String],
                              moved: String? = nil, inserted: Bool = false) {
        let new = project.frameFilenames
        guard new != old else { return }
        if let overlays = project.overlays {
            var kept: [FrameOverlay] = []
            for var overlay in overlays {
                guard let range = FrameRanges.remap(first: overlay.firstFrame, last: overlay.lastFrame, old: old, new: new,
                                                    moved: moved, extendOverInserted: inserted) else { continue }
                overlay.firstFrame = range.first
                overlay.lastFrame = range.last
                kept.append(overlay)
            }
            for name in Set(overlays.flatMap(\.fileNames)) where !kept.contains(where: { $0.fileNames.contains(name) }) {
                discardFile(name, of: project)
            }
            project.overlays = kept.isEmpty ? nil : kept
        }
        if let moves = project.cameraMoves {
            let kept: [CameraMove] = moves.compactMap { move in
                guard let range = FrameRanges.remap(first: move.firstFrame, last: move.lastFrame, old: old, new: new,
                                                    moved: moved, extendOverInserted: inserted) else { return nil }
                var move = move
                move.firstFrame = range.first
                move.lastFrame = range.last
                return move
            }
            project.cameraMoves = kept.isEmpty ? nil : kept
        }
    }

    /// Ordner mit den Bildern des Werks (für „Im Finder zeigen“).
    func folderURL(for project: Project) -> URL { directory(for: project) }

    func audioURL(for project: Project) -> URL? {
        project.audioFilename.map { directory(for: project).appendingPathComponent($0) }
    }

    /// Verdoppelt ein Bild direkt hinter sich – so steht eine Pose länger im
    /// Film. Eine eigene Datei statt eines Verweises, damit Papierkorb und
    /// „Neu aufnehmen“ jedes Exemplar einzeln behandeln können.
    @discardableResult
    func duplicateFrame(named name: String, in project: Project) -> String? {
        guard let index = project.frameFilenames.firstIndex(of: name) else { return nil }
        recordUndo(project.id, String(localized: "Verdoppeln"))
        var updated = project
        let number = nextNumber(for: updated)
        let filename = String(format: "%06d.jpg", number)
        let dir = directory(for: updated)
        do {
            try FileManager.default.copyItem(at: dir.appendingPathComponent(name),
                                             to: dir.appendingPathComponent(filename))
        } catch {
            return nil
        }
        updated.frameFilenames.insert(filename, at: index + 1)
        updated.nextFrameNumber = number + 1
        followFrames(&updated, from: project.frameFilenames, inserted: true)
        save(updated)
        return filename
    }

    /// Ein Bild insgesamt `frames` Bilder lang stehen lassen – wie „auf
    /// Zweien“ animieren, aber nur für diese Pose. Ein Schritt zum Zurücknehmen.
    func holdFrame(named name: String, frames: Int, in project: Project) {
        guard frames > 1, let index = project.frameFilenames.firstIndex(of: name) else { return }
        recordUndo(project.id, String(localized: "Halten"))
        var updated = project
        let dir = directory(for: updated)
        var inserted: [String] = []
        for _ in 1..<frames {
            let number = nextNumber(for: updated)
            let filename = String(format: "%06d.jpg", number)
            guard (try? FileManager.default.copyItem(at: dir.appendingPathComponent(name),
                                                     to: dir.appendingPathComponent(filename))) != nil else { break }
            inserted.append(filename)
            updated.nextFrameNumber = number + 1
        }
        updated.frameFilenames.insert(contentsOf: inserted, at: index + 1)
        followFrames(&updated, from: project.frameFilenames, inserted: true)
        save(updated)
    }

    /// Verschiebt ein Bild um `offset` Plätze (negativ = nach vorn).
    func moveFrame(named name: String, by offset: Int, in project: Project) {
        guard let index = project.frameFilenames.firstIndex(of: name) else { return }
        let target = min(max(index + offset, 0), project.frameFilenames.count - 1)
        guard target != index else { return }
        recordUndo(project.id, String(localized: "Verschieben"))
        var updated = project
        updated.frameFilenames.remove(at: index)
        updated.frameFilenames.insert(name, at: target)
        followFrames(&updated, from: project.frameFilenames, moved: name)
        save(updated)
    }

    /// Verschiebt genau diese Frames in den Papierkorb – für Verwerfen und
    /// Zurücknehmen einer Sitzung, damit nie Bilder älterer Sitzungen
    /// mitgehen.
    func removeFrames(named filenames: [String], from project: Project) {
        let offsets = IndexSet(project.frameFilenames.indices.filter { filenames.contains(project.frameFilenames[$0]) })
        guard !offsets.isEmpty else { return }
        removeFrames(at: offsets, from: project)
    }

    /// Verschiebt Frames in den Papierkorb (30 Tage wiederherstellbar).
    func removeFrames(at offsets: IndexSet, from project: Project) {
        recordUndo(project.id, String(localized: "Bild entfernen"))
        var updated = project
        let dir = directory(for: updated)
        let trashDir = dir.appendingPathComponent("trash", isDirectory: true)
        try? FileManager.default.createDirectory(at: trashDir, withIntermediateDirectories: true)

        var trash = updated.trashFilenames ?? []
        var after = updated.trashAfter ?? [:]
        for index in offsets {
            guard updated.frameFilenames.indices.contains(index) else { continue }
            let filename = updated.frameFilenames[index]
            after[filename] = index > 0 ? updated.frameFilenames[index - 1] : ""
            let target = trashDir.appendingPathComponent(filename)
            try? FileManager.default.moveItem(
                at: dir.appendingPathComponent(filename), to: target)
            // Die 30 Tage zählen ab dem Entfernen. Verschieben behält das
            // Aufnahmedatum der Datei – ohne neuen Zeitstempel wären Bilder
            // älterer Werke beim nächsten Start endgültig gelöscht.
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: target.path)
            trash.append(filename)
        }
        updated.frameFilenames.remove(atOffsets: offsets)
        updated.trashFilenames = trash
        updated.trashAfter = after
        followFrames(&updated, from: project.frameFilenames)
        updated.nextFrameNumber = nextNumber(for: updated) // für alte Manifeste fixieren
        save(updated)
    }

    /// Holt alle Frames aus dem Papierkorb zurück – jedes an die Stelle, an
    /// der es stand. Die Reihenfolge der übrigen Bilder bleibt unberührt.
    func restoreTrash(in project: Project) {
        guard let trash = project.trashFilenames, !trash.isEmpty else { return }
        recordUndo(project.id, String(localized: "Wiederherstellen"))
        var updated = project
        let dir = directory(for: updated)
        let trashDir = dir.appendingPathComponent("trash", isDirectory: true)
        let after = updated.trashAfter ?? [:]

        // Zuletzt Entferntes zuerst: So findet jedes Bild seinen Vorgänger
        // wieder, auch wenn der selbst im Papierkorb lag.
        var pending = Array(trash.reversed()).filter {
            FileManager.default.fileExists(atPath: trashDir.appendingPathComponent($0).path)
        }
        func place(_ filename: String, at index: Int) {
            try? FileManager.default.moveItem(at: trashDir.appendingPathComponent(filename),
                                              to: dir.appendingPathComponent(filename))
            updated.frameFilenames.insert(filename, at: min(max(0, index), updated.frameFilenames.count))
        }
        var progressed = true
        while progressed {
            progressed = false
            for filename in pending {
                guard let previous = after[filename] else { continue }
                if previous.isEmpty {
                    place(filename, at: 0)
                } else if let index = updated.frameFilenames.firstIndex(of: previous) {
                    place(filename, at: index + 1)
                } else {
                    continue
                }
                pending.removeAll { $0 == filename }
                progressed = true
                break
            }
        }
        // Ohne bekannten Platz (ältere Werke, Vorgänger endgültig gelöscht):
        // nach Aufnahme-Nummer einreihen, vor das erste spätere Bild.
        for filename in pending.sorted() {
            place(filename, at: updated.frameFilenames.firstIndex { $0 > filename } ?? updated.frameFilenames.count)
        }
        updated.trashFilenames = nil
        updated.trashAfter = nil
        followFrames(&updated, from: project.frameFilenames)
        save(updated)
    }

    /// Entfernt Papierkorb-Dateien, die älter als 30 Tage sind.
    func purgeOldTrash() {
        let cutoff = Date().addingTimeInterval(-30 * 24 * 3600)
        for project in projects {
            let trashDir = directory(for: project).appendingPathComponent("trash", isDirectory: true)
            // Weggelegte Ton-, Hintergrund- und Bilddateien ohne Eintrag
            let listed = Set(project.trashFilenames ?? [])
            let referenced = Set(project.frameFilenames + project.allAudioTracks.map(\.filename)
                                 + (project.overlays ?? []).flatMap(\.fileNames))
            for name in (try? FileManager.default.contentsOfDirectory(atPath: trashDir.path)) ?? []
                where !listed.contains(name) && !referenced.contains(name) && WorkPackage.isSafe(name) {
                let url = trashDir.appendingPathComponent(name)
                if let modified = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date,
                   modified < cutoff {
                    try? FileManager.default.removeItem(at: url)
                }
            }
            guard var trash = project.trashFilenames, !trash.isEmpty else { continue }
            var positions = project.trashAfter ?? [:]
            var changed = false
            for filename in trash {
                let url = trashDir.appendingPathComponent(filename)
                let modified = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? nil
                if let modified, modified < cutoff {
                    try? FileManager.default.removeItem(at: url)
                    trash.removeAll { $0 == filename }
                    positions[filename] = nil
                    changed = true
                }
            }
            if changed {
                var updated = project
                updated.trashFilenames = trash.isEmpty ? nil : trash
                updated.trashAfter = trash.isEmpty || positions.isEmpty ? nil : positions
                save(updated)
            }
        }
    }

    /// Die Ansichten fragen sehr oft (das Studio mehrmals je Neuzeichnen) –
    /// darum zwischengespeichert, solange sich die Bildliste nicht ändert.
    func frameURLs(for project: Project) -> [URL] {
        if let cached = urlCache[project.id], cached.names == project.frameFilenames { return cached.urls }
        let dir = directory(for: project)
        let urls = project.frameFilenames.map { dir.appendingPathComponent($0, isDirectory: false) }
        urlCache[project.id] = (project.frameFilenames, urls)
        return urls
    }
    private var urlCache: [UUID: (names: [String], urls: [URL])] = [:]

    /// Klein gerechnete Vorschaubilder, gecacht pro Projekt – vorher wurde
    /// bei jedem Listen-Render das volle 1080p-JPEG neu dekodiert.
    private var thumbnailCache: [UUID: (first: String, image: UIImage)] = [:]
    private var thumbnailLoading: Set<UUID> = []

    /// Titelbild eines Werks. Wird im Hintergrund gerechnet – bis dahin
    /// liefert es das vorige Bild oder nil, danach zeichnen die Ansichten neu.
    func thumbnail(for project: Project) -> UIImage? {
        guard let firstName = project.frameFilenames.first else { return nil }
        if let cached = thumbnailCache[project.id], cached.first == firstName { return cached.image }
        guard !thumbnailLoading.contains(project.id), let url = frameURLs(for: project).first else {
            return thumbnailCache[project.id]?.image
        }
        thumbnailLoading.insert(project.id)
        let id = project.id
        Task.detached(priority: .userInitiated) {
            let small = UIImage.thumbnail(at: url, maxPixelSize: 640)
            await MainActor.run {
                self.thumbnailLoading.remove(id)
                if let small {
                    self.objectWillChange.send()
                    self.thumbnailCache[id] = (firstName, small)
                }
            }
        }
        return thumbnailCache[project.id]?.image
    }

    /// Rotoskopie: ein Video in fester Bildrate als Bilder anhängen (höchstens
    /// `limit` Bilder). Dekodiert und kodiert im Hintergrund in einem Durchlauf.
    func importVideoFrames(from videoURL: URL, fps: Int, limit: Int = 1500, into project: Project,
                           progress: @escaping @MainActor (Double) -> Void = { _ in }) async -> Int {
        let scoped = videoURL.startAccessingSecurityScopedResource()
        defer { if scoped { videoURL.stopAccessingSecurityScopedResource() } }
        let asset = AVURLAsset(url: videoURL)
        guard let duration = try? await asset.load(.duration).seconds, duration.isFinite, duration > 0 else { return 0 }
        let count = min(limit, max(1, Int(duration * Double(fps))))
        let times = (0..<count).map { CMTime(seconds: Double($0) / Double(fps), preferredTimescale: 600) }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 3840, height: 3840)
        generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 60)
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 60)
        var saved = 0
        for await result in generator.images(for: times) {
            guard let cgImage = try? result.image else { continue }
            let data = await Task.detached(priority: .userInitiated) {
                UIImage(cgImage: cgImage).jpegData(compressionQuality: 0.9)
            }.value
            if let data, let current = projects.first(where: { $0.id == project.id }),
               appendFrame(jpegData: data, to: current) != nil {
                saved += 1
            }
            progress(Double(saved) / Double(count))
        }
        return saved
    }

    /// Sichert die Keyframes eines verarbeiteten Videos als Projekt-Session
    /// (volle Auflösung, nacheinander – speicherschonend).
    /// Gibt zurück, wie viele Bilder tatsächlich im Werk gelandet sind.
    @discardableResult
    func importKeyframes(
        from videoURL: URL, times: [Double],
        into project: Project
    ) async -> Int {
        var saved = 0
        let asset = AVURLAsset(url: videoURL)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero

        for seconds in times {
            let time = CMTime(seconds: seconds, preferredTimescale: 600)
            guard let cgImage = try? await generator.image(at: time).image else { continue }
            // JPEG im Hintergrund kodieren – bei 4K-Videos sonst spürbar im Hauptthread
            let encoded = await Task.detached(priority: .userInitiated) {
                UIImage(cgImage: cgImage).jpegData(compressionQuality: 0.9)
            }.value
            if let data = encoded {
                // save() in appendFrame aktualisiert das Projekt im Speicher;
                // Projekt-Objekt jeweils frisch holen:
                if let current = projects.first(where: { $0.id == project.id }),
                   appendFrame(jpegData: data, to: current) != nil {
                    saved += 1
                }
            }
        }
        return saved
    }
}

/// Bildbereiche `first…last` (0-basiert) auf eine geänderte Bildliste
/// umrechnen. Maßgeblich sind die Bilder selbst (Dateinamen), nicht ihre
/// alten Nummern.
enum FrameRanges {
    /// - Parameters:
    ///   - moved: Ein umgestelltes Bild zählt nicht zum Bereich, außer der
    ///     Bereich besteht nur aus ihm – sonst zöge ein einzelnes Bild den
    ///     ganzen Text mit.
    ///   - extendOverInserted: Neue Bilder direkt hinter dem Ende gehören
    ///     dazu (Verdoppeln, Halten: dieselbe Pose).
    /// - Returns: nil, wenn kein Bild des Bereichs mehr im Werk ist.
    static func remap(first: Int, last: Int, old: [String], new: [String],
                      moved: String? = nil, extendOverInserted: Bool = false) -> (first: Int, last: Int)? {
        // Liegt ganz hinter dem Film (für Bilder, die noch kommen): unverändert
        guard last >= first, first < old.count else { return (first, last) }
        let low = max(0, first), high = min(last, old.count - 1)
        let beyond = last - high
        var position: [String: Int] = [:]
        for (index, name) in new.enumerated() { position[name] = index }
        var members = Array(old[low...high])
        if let moved, members.count > 1 { members.removeAll { $0 == moved } }
        let indices = members.compactMap { position[$0] }
        guard let newFirst = indices.min(), var newLast = indices.max() else { return nil }
        if extendOverInserted {
            let known = Set(old)
            while newLast + 1 < new.count, !known.contains(new[newLast + 1]) { newLast += 1 }
        }
        return (newFirst, beyond > 0 ? new.count - 1 + beyond : newLast)
    }
}

extension UIImage {
    /// Liest eine kleine Vorschau direkt aus der Bilddatei, ohne das volle
    /// Foto zu dekodieren – deutlich schneller und sparsamer, wenn ein
    /// Kontaktbogen Hunderte Kacheln zeigt. Thread-sicher.
    nonisolated static func thumbnail(at url: URL, maxPixelSize: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return thumbnail(from: source, maxPixelSize: maxPixelSize)
    }

    /// Wie oben, aus Bytes im Speicher (etwa das frisch aufgenommene Foto).
    nonisolated static func thumbnail(data: Data, maxPixelSize: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return thumbnail(from: source, maxPixelSize: maxPixelSize)
    }

    /// Foto aus der Mediathek fürs Werk. Ein JPEG in passender Größe
    /// behält seine Bilddaten unverändert: Neu zu kodieren machte die Datei rund ein
    /// Drittel größer (Apple meldete 1,1 GB Schreibmenge bei einem langen
    /// Import). Alles andere wird JPEG mit höchstens `maxPixelSize` an der
    /// langen Kante. Aufnahmeort und übrige Angaben kommen nie mit ins Werk,
    /// denn ein Werk lässt sich als Datei weitergeben.
    nonisolated static func importedPhoto(_ data: Data, maxPixelSize: Int = 4096) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        if let kept = strippedJPEG(from: source, maxPixelSize: maxPixelSize) { return kept }
        return thumbnail(from: source, maxPixelSize: maxPixelSize)?.jpegData(compressionQuality: 0.92)
    }

    /// Dieselben Bilddaten ohne Metadaten, nur die Drehung bleibt. nil, wenn
    /// das Foto kein passendes RGB- oder Graustufen-JPEG ist.
    nonisolated private static func strippedJPEG(from source: CGImageSource, maxPixelSize: Int) -> Data? {
        guard CGImageSourceGetType(source) as String? == "public.jpeg",
              CGImageSourceGetStatus(source) == .statusComplete,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int,
              let height = info[kCGImagePropertyPixelHeight] as? Int,
              max(width, height) <= maxPixelSize,
              let model = info[kCGImagePropertyColorModel] as? String,
              model == kCGImagePropertyColorModelRGB as String || model == kCGImagePropertyColorModelGray as String
        else { return nil }
        let output = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(output, "public.jpeg" as CFString, 1, nil) else { return nil }
        // Neue Angaben ersetzen die alten vollständig, daher steht hier nur die Drehung
        let metadata = CGImageMetadataCreateMutable()
        let orientation = info[kCGImagePropertyOrientation] as? Int ?? 1
        guard CGImageMetadataSetValueMatchingImageProperty(metadata, kCGImagePropertyTIFFDictionary,
                                                           kCGImagePropertyTIFFOrientation, orientation as CFNumber) else { return nil }
        let options: [CFString: Any] = [
            kCGImageDestinationMetadata: metadata,
            kCGImageDestinationMergeMetadata: false,
        ]
        guard CGImageDestinationCopyImageSource(target, source, options as CFDictionary, nil), output.length > 0 else { return nil }
        return output as Data
    }

    /// Der JPEG-Decoder rechnet dabei gleich beim Dekodieren klein – viel
    /// schneller, als erst das ganze Foto zu entpacken.
    nonisolated private static func thumbnail(from source: CGImageSource, maxPixelSize: Int) -> UIImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
}
