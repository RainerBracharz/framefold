import Foundation
import Combine
import MetricKit

/// Absturzberichte ohne Server: Das System übergibt der App beim nächsten
/// Start, was zuletzt schiefging (MetricKit). FrameFold legt daraus einen
/// kurzen Text auf dem Gerät ab und fragt einmal, ob er per Mail an den
/// Entwickler gehen soll. Ohne Zustimmung verlässt nichts das Gerät.
/// Anlass: vier Abstürze am Mac (28.11. und 06.12.2026), zu denen Apple nur
/// die Anzahl nannte.
final class CrashReporter: NSObject, ObservableObject, @unchecked Sendable {
    static let shared = CrashReporter()

    /// Bericht, nach dem gefragt werden soll. Nur auf dem Hauptthread ändern.
    @Published private(set) var pending: String?

    private let file: URL

    init(file: URL? = nil) {
        self.file = file ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("last-crash.txt")
        super.init()
    }

    @MainActor
    func start() {
        #if DEBUG
        // Testläufe: FF_CRASH_JSON=<Datei> tut so, als käme dieser Bericht vom System
        if let path = ProcessInfo.processInfo.environment["FF_CRASH_JSON"],
           let data = FileManager.default.contents(atPath: path) {
            receive(json: data)
        }
        #endif
        pending = try? String(contentsOf: file, encoding: .utf8)
        MXMetricManager.shared.add(self)
    }

    /// Nimmt einen Bericht im JSON-Format von MetricKit an. Gibt `true`
    /// zurück, wenn ein Absturz darin war und gesichert wurde.
    @discardableResult
    func receive(json: Data) -> Bool {
        guard let text = Self.summary(json: json) else { return false }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        return (try? text.write(to: file, atomically: true, encoding: .utf8)) != nil
    }

    /// Gefragt ist gefragt: Der Bericht wird danach nicht noch einmal angeboten.
    @MainActor
    func clear() {
        pending = nil
        try? FileManager.default.removeItem(at: file)
    }

    // MARK: Kurzfassung

    /// So viele Zeilen des Aufrufstapels gehen mit. Eine Mail-Adresse
    /// (`mailto:`) verträgt keine ganzen Berichte.
    static let maxFrames = 30

    /// Die wichtigsten Angaben in lesbarer Form, ohne persönliche Daten:
    /// Version, System, Gerätetyp, Art des Absturzes und der Aufrufstapel des
    /// abgestürzten Threads. UUID und Versatz je Zeile reichen, um die Stelle
    /// mit den dSYM-Dateien der Version wiederzufinden (`atos`).
    static func summary(json: Data) -> String? {
        guard let root = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any],
              let crash = (root["crashDiagnostics"] as? [[String: Any]])?.last else { return nil }
        let meta = crash["diagnosticMetaData"] as? [String: Any] ?? [:]
        func value(_ key: String) -> String? {
            guard let v = meta[key] else { return nil }
            let s = String(describing: v)
            return s.isEmpty ? nil : s
        }
        var lines: [String] = []
        lines.append("FrameFold \(value("appVersion") ?? "?") (\(value("appBuildVersion") ?? "?"))"
                     + " · \(value("deviceType") ?? "?") · \(value("osVersion") ?? "?")")
        if let time = root["timeStampEnd"] as? String { lines.append("Zeit: \(time)") }
        lines.append("Typ \(value("exceptionType") ?? "-"), Code \(value("exceptionCode") ?? "-"), Signal \(value("signal") ?? "-")")
        if let reason = value("terminationReason") { lines.append(String(reason.prefix(200))) }
        if let reason = meta["objectiveCexceptionReason"] as? [String: Any] {
            // Nur Klasse und Name: Der Meldungstext könnte Dateinamen enthalten
            let parts = ["className", "exceptionName"].compactMap { reason[$0] as? String }
            if !parts.isEmpty { lines.append(String(parts.joined(separator: " ").prefix(200))) }
        }

        let tree = crash["callStackTree"] as? [String: Any]
        let stacks = tree?["callStacks"] as? [[String: Any]] ?? []
        let stack = stacks.first { $0["threadAttributed"] as? Bool == true } ?? stacks.first
        var frame = (stack?["callStackRootFrames"] as? [[String: Any]])?.first
        var uuids: [(name: String, uuid: String)] = []
        var count = 0
        while let current = frame, count < maxFrames {
            let name = current["binaryName"] as? String ?? "?"
            let offset = (current["offsetIntoBinaryTextSegment"] as? NSNumber)?.uint64Value ?? 0
            lines.append("\(count) \(name) +0x\(String(offset, radix: 16))")
            if let uuid = current["binaryUUID"] as? String, name.hasPrefix("FrameFold"),
               !uuids.contains(where: { $0.name == name }) {
                uuids.append((name, uuid))
            }
            count += 1
            frame = (current["subFrames"] as? [[String: Any]])?.first
        }
        lines += uuids.map { "\($0.name) = \($0.uuid)" }
        return lines.joined(separator: "\n")
    }
}

extension CrashReporter: MXMetricManagerSubscriber {
    #if os(iOS)
    func didReceive(_ payloads: [MXMetricPayload]) {}   // Messwerte brauchen wir nicht
    #endif

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        // Der jüngste Bericht mit einem Absturz zählt
        for payload in payloads.sorted(by: { $0.timeStampEnd > $1.timeStampEnd })
        where !(payload.crashDiagnostics ?? []).isEmpty {
            guard receive(json: payload.jsonRepresentation()) else { continue }
            Task { @MainActor in
                self.pending = try? String(contentsOf: self.file, encoding: .utf8)
            }
            return
        }
    }
}
