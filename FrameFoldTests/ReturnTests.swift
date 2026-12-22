//
//  ReturnTests.swift
//  FrameFoldTests
//
//  Weiterdrehen auf der Startseite, die kleine nächste Aufgabe und der
//  Absturzbericht.
//

import XCTest
@testable import FrameFold

@MainActor
final class ReturnTests: XCTestCase {
    private var root: URL!
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("ff-return-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        suite = "ff-return-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
        defaults.removePersistentDomain(forName: suite)
    }

    private let jpeg = Data([0xFF, 0xD8, 1, 0xFF, 0xD9])

    private func current(_ store: ProjectStore, _ id: UUID) throws -> Project {
        try XCTUnwrap(store.projects.first { $0.id == id })
    }

    /// Ändert ein Feld in der gespeicherten Beschreibung eines Werks (nil entfernt es).
    private func patch(_ id: UUID, _ key: String, _ value: Any?) throws {
        let url = root.appendingPathComponent(id.uuidString).appendingPathComponent("manifest.json")
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        json[key] = value
        try JSONSerialization.data(withJSONObject: json).write(to: url)
    }

    // MARK: Weiterdrehen

    func testSampleAndEmptyWorksDoNotCount() async throws {
        let store = ProjectStore(root: root, defaults: defaults)
        await store.createSampleIfNeeded()
        XCTAssertEqual(store.projects.count, 1)
        XCTAssertNil(store.continuableProject, "das Beispiel ist kein eigenes Werk")
        _ = store.createProject(name: "Leer")
        XCTAssertNil(store.continuableProject, "ohne Bild gibt es nichts weiterzudrehen")
        XCTAssertNil(ProjectStore(root: root, defaults: defaults).continuableProject, "auch nach Neustart")
    }

    func testContinuedSampleBecomesOwnWork() async throws {
        let store = ProjectStore(root: root, defaults: defaults)
        await store.createSampleIfNeeded()
        let sample = store.projects[0]
        store.appendFrame(jpegData: jpeg, to: sample)
        XCTAssertEqual(store.continuableProject?.id, sample.id)
    }

    /// Fassungen bis 2.18 haben das Beispiel ohne Kennzeichnung angelegt.
    func testSampleFromOlderVersionIsRecognised() async throws {
        let store = ProjectStore(root: root, defaults: defaults)
        await store.createSampleIfNeeded()
        try patch(store.projects[0].id, "isSample", nil)
        let reloaded = ProjectStore(root: root, defaults: defaults)
        XCTAssertEqual(reloaded.projects.count, 1)
        XCTAssertNil(reloaded.projects[0].isSample)
        XCTAssertNil(reloaded.continuableProject)
    }

    func testLastShotWorkWinsOverLastCreated() throws {
        let store = ProjectStore(root: root, defaults: defaults)
        let first = store.createProject(name: "Erstes")
        let second = store.createProject(name: "Zweites")
        store.appendFrame(jpegData: jpeg, to: try current(store, first.id))
        store.appendFrame(jpegData: jpeg, to: try current(store, second.id))
        try patch(first.id, "lastFrameAtISO", "2026-12-20T10:00:00Z")
        try patch(second.id, "lastFrameAtISO", "2026-12-19T10:00:00Z")
        XCTAssertEqual(ProjectStore(root: root, defaults: defaults).continuableProject?.name, "Erstes")
    }

    // MARK: Nächste Aufgabe

    func testNextStepSequence() {
        XCTAssertNil(NextStep.after(finishedFilms: 0, frames: 6))
        XCTAssertEqual(NextStep.after(finishedFilms: 1, frames: 6), .double(frames: 6))
        XCTAssertEqual(NextStep.after(finishedFilms: 1, frames: 1), .vanish)
        XCTAssertEqual(NextStep.after(finishedFilms: 1, frames: 80), .vanish, "80 weitere Bilder sind keine kleine Aufgabe")
        XCTAssertEqual(NextStep.after(finishedFilms: 2, frames: 6), .vanish)
        XCTAssertEqual(NextStep.after(finishedFilms: 3, frames: 6), .fold)
        XCTAssertEqual(NextStep.after(finishedFilms: 4, frames: 6), .sound)
        XCTAssertNil(NextStep.after(finishedFilms: 4, frames: 6, hasSound: true))
        XCTAssertNil(NextStep.after(finishedFilms: 5, frames: 6))
    }

    // MARK: Absturzbericht

    private let crashJSON = Data("""
    {"timeStampBegin":"2026-12-06 10:00:00","timeStampEnd":"2026-12-06 11:00:00",
     "crashDiagnostics":[{"version":"1.0.0",
       "diagnosticMetaData":{"appVersion":"2.16","appBuildVersion":"28","deviceType":"Mac15,3",
         "osVersion":"macOS 26.7 (25H1)","exceptionType":1,"exceptionCode":0,"signal":11,
         "objectiveCexceptionReason":{"className":"NSException","exceptionName":"NSRangeException",
           "composedMessage":"/Users/geheim/Werk"}},
       "callStackTree":{"callStackPerThread":true,"callStacks":[
         {"threadAttributed":false,"callStackRootFrames":[{"binaryName":"falsch","offsetIntoBinaryTextSegment":1}]},
         {"threadAttributed":true,"callStackRootFrames":[
           {"binaryUUID":"AAAA-BBBB","offsetIntoBinaryTextSegment":4096,"binaryName":"FrameFold",
            "subFrames":[{"binaryName":"UIKitCore","offsetIntoBinaryTextSegment":255}]}]}]}}]}
    """.utf8)

    func testCrashSummaryKeepsStackAndDropsMessages() throws {
        let text = try XCTUnwrap(CrashReporter.summary(json: crashJSON))
        XCTAssertTrue(text.contains("FrameFold 2.16 (28) · Mac15,3"))
        XCTAssertTrue(text.contains("0 FrameFold +0x1000"))
        XCTAssertTrue(text.contains("1 UIKitCore +0xff"))
        XCTAssertTrue(text.contains("FrameFold = AAAA-BBBB"))
        XCTAssertTrue(text.contains("NSRangeException"))
        XCTAssertFalse(text.contains("falsch"), "nur der abgestürzte Thread")
        XCTAssertFalse(text.contains("geheim"), "keine Meldungstexte mit Dateinamen")
    }

    func testCrashReportIsKeptUntilAnswered() throws {
        let file = root.appendingPathComponent("last-crash.txt")
        let reporter = CrashReporter(file: file)
        XCTAssertFalse(reporter.receive(json: Data("{}".utf8)), "ohne Absturz kein Bericht")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertTrue(reporter.receive(json: crashJSON))
        reporter.start()
        XCTAssertNotNil(reporter.pending)
        reporter.clear()
        XCTAssertNil(reporter.pending)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    /// Lange Stapel werden gekürzt, damit die Mail-Adresse öffnet.
    func testCrashMailStaysShort() throws {
        var frame: [String: Any] = ["binaryName": "FrameFold", "offsetIntoBinaryTextSegment": 123_456_789, "binaryUUID": UUID().uuidString]
        for _ in 0..<200 { frame = ["binaryName": "FrameFold", "offsetIntoBinaryTextSegment": 123_456_789, "subFrames": [frame]] }
        let json = try JSONSerialization.data(withJSONObject: ["crashDiagnostics": [["callStackTree": ["callStacks": [["threadAttributed": true, "callStackRootFrames": [frame]]]]]]])
        let text = try XCTUnwrap(CrashReporter.summary(json: json))
        XCTAssertTrue(text.contains("29 FrameFold"))
        XCTAssertFalse(text.contains("30 FrameFold"))
        let url = try XCTUnwrap(FeedbackButton.mailURL(subject: "Test", body: text))
        XCTAssertLessThan(url.absoluteString.count, 4000)
    }
}
