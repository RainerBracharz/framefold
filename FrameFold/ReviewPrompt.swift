import Foundation

/// Wann FrameFold um eine Bewertung bittet: nach einem fertigen Film, nie
/// mitten in der Arbeit, höchstens einmal je App-Version. Gefragt wird beim
/// ersten, fünften und fünfzehnten Film und außerdem bei jedem Film ab 24
/// Bildern, solange in dieser Version noch nicht gefragt wurde: ein Film mit
/// 24 Bildern ist eine volle Sekunde echte Arbeit, da ist die Freude am
/// größten. Stand 12/2026 gab es nur vier Bewertungen bei rund 200
/// Installationen; nur Meilensteine erreichten nach dem ersten Film kaum
/// jemanden mehr. Apple begrenzt die Abfrage ohnehin auf dreimal im Jahr.
enum ReviewPrompt {
    static let milestones: Set<Int> = [1, 5, 15]
    /// Ab so vielen Bildern gilt ein Film als „richtiger“ Film.
    static let fullFilmFrames = 24

    /// Einen fertigen Film zählen; `true`, wenn jetzt gefragt werden soll.
    static func noteFinishedFilm(frames: Int = 0,
                                 defaults: UserDefaults = .standard,
                                 version: String = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") -> Bool {
        // UI-Tests und Screenshot-Läufe: nie fragen, der Dialog läge über allem
        #if DEBUG
        if CommandLine.arguments.contains("--ff-fresh-start") { return false }
        #endif
        if Platform.autostart { return false }
        let count = defaults.integer(forKey: "finishedFilms") + 1
        defaults.set(count, forKey: "finishedFilms")
        guard milestones.contains(count) || frames >= fullFilmFrames,
              defaults.string(forKey: "reviewAskedVersion") != version else { return false }
        defaults.set(version, forKey: "reviewAskedVersion")
        return true
    }
}
