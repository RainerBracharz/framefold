import Foundation

/// Eine kleine nächste Aufgabe nach einem fertigen Film (nur Modus Einfach).
/// Stand 12/2026 kam am Tag nach dem ersten Film nur rund jeder Achte wieder;
/// danach schlug die App nichts mehr vor. Höchstens eine Zeile, keine Serien,
/// keine Mitteilungen, und nach dem vierten Film ist Schluss.
enum NextStep: Equatable {
    /// Noch so viele Bilder, dann ist der Film doppelt so lang.
    case double(frames: Int)
    case vanish
    case fold
    case sound

    /// Verdoppeln lohnt sich als Vorschlag nur bei kurzen Filmen.
    static let doubleRange = 2...12

    /// Die Aufgabe nach dem `finishedFilms`-ten Film, oder nil.
    /// `frames`: Bilder des Werks, an dem zuletzt gedreht wurde (nil = keines).
    static func after(finishedFilms: Int, frames: Int?, hasSound: Bool = false) -> NextStep? {
        switch finishedFilms {
        case 1:
            if let frames, doubleRange.contains(frames) { return .double(frames: frames) }
            return .vanish
        case 2: return .vanish
        case 3: return .fold
        case 4: return frames == nil || hasSound ? nil : .sound
        default: return nil
        }
    }

    var text: String {
        switch self {
        case .double(let frames):
            return String(localized: "Noch \(frames) Bilder, dann läuft dein Film doppelt so lang.")
        case .vanish:
            return String(localized: "Lass etwas verschwinden: Nimm es zwischen zwei Bildern weg.")
        case .fold:
            return String(localized: "Lass ein Blatt Papier sich selbst falten: ein Knick, ein Bild.")
        case .sound:
            return String(localized: "Gib deinem Film einen Ton.")
        }
    }

    var actionTitle: String {
        switch self {
        case .double: return String(localized: "Weiterdrehen")
        case .vanish, .fold: return String(localized: "Neues Werk")
        case .sound: return String(localized: "Werk öffnen")
        }
    }
}
