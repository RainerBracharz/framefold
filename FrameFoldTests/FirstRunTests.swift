//
//  FirstRunTests.swift
//  FrameFoldTests
//
//  Beispielwerk beim ersten Start und Zeitpunkt der Bewertungsabfrage.
//

import XCTest
@testable import FrameFold

final class FirstRunTests: XCTestCase {

    func testReviewAsksAtFirstFilmOncePerVersion() throws {
        let suite = "ff-review-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let asks = (1...12).map { _ in ReviewPrompt.noteFinishedFilm(defaults: defaults, version: "2.6") }
        XCTAssertEqual(asks.enumerated().filter(\.element).map { $0.offset + 1 }, [1],
                       "in derselben Version nur einmal")
        // neue Version, Zählung läuft weiter: der nächste Meilenstein ist der 15. Film
        let next = (1...10).map { _ in ReviewPrompt.noteFinishedFilm(defaults: defaults, version: "2.7") }
        XCTAssertEqual(next.enumerated().filter(\.element).map { $0.offset + 13 }, [15])
    }

    func testReviewPromptAsksOnFullFilmOncePerVersion() throws {
        let suite = "ff-review24-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        // erster Film (Meilenstein) fragt, kurze Filme danach nicht
        XCTAssertTrue(ReviewPrompt.noteFinishedFilm(frames: 8, defaults: defaults, version: "2.15"))
        XCTAssertFalse(ReviewPrompt.noteFinishedFilm(frames: 30, defaults: defaults, version: "2.15"),
                       "in derselben Version nur einmal")
        // neue Version: kurzer Film fragt nicht, der erste ab 24 Bildern schon, dann Ruhe
        XCTAssertFalse(ReviewPrompt.noteFinishedFilm(frames: 23, defaults: defaults, version: "2.16"))
        XCTAssertTrue(ReviewPrompt.noteFinishedFilm(frames: 24, defaults: defaults, version: "2.16"))
        XCTAssertFalse(ReviewPrompt.noteFinishedFilm(frames: 40, defaults: defaults, version: "2.16"))
    }

    @MainActor
    func testSampleWorkIsCreatedOnceAndOnlyWhenEmpty() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ff-sample-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "ff-sample-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = ProjectStore(root: root, defaults: defaults)
        await store.createSampleIfNeeded()
        XCTAssertEqual(store.projects.count, 1)
        XCTAssertEqual(store.projects.first?.frameCount, 22)
        // Gelöscht bleibt gelöscht – kein neues Beispiel beim nächsten Start
        store.delete(store.projects[0])
        await store.createSampleIfNeeded()
        XCTAssertTrue(store.projects.isEmpty)

        // Wer schon Werke hat, bekommt keins
        let suite2 = "ff-sample2-\(UUID().uuidString)"
        let defaults2 = try XCTUnwrap(UserDefaults(suiteName: suite2))
        defer { defaults2.removePersistentDomain(forName: suite2) }
        let store2 = ProjectStore(root: root.appendingPathComponent("b"), defaults: defaults2)
        _ = store2.createProject(name: "Eigenes")
        await store2.createSampleIfNeeded()
        XCTAssertEqual(store2.projects.map(\.name), ["Eigenes"])
    }
}
