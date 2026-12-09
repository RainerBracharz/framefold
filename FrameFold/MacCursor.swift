import SwiftUI

/// Zeigerformen des Mac (Hand, Fadenkreuz, Doppelpfeil) für die Mac-Fassung.
///
/// SwiftUIs `pointerStyle` gibt es unter Mac Catalyst nicht (nur iOS-SDK),
/// und `UIPointerStyle` kennt dort nur Strahl und Standardpfeil. AppKit ist
/// in einer Catalyst-App aber geladen; `NSCursor` wird deshalb über die
/// Laufzeit angesprochen. Auf iPhone und iPad tut der Modifier nichts – dort
/// passt das System den Zeiger selbst an.
enum MacCursor: String {
    case openHand = "openHandCursor"
    case closedHand = "closedHandCursor"
    case crosshair = "crosshairCursor"
    case resizeLeftRight = "resizeLeftRightCursor"
    case pointingHand = "pointingHandCursor"

#if targetEnvironment(macCatalyst)
    /// Das `NSCursor`-Objekt, falls AppKit es liefert.
    fileprivate var cursor: NSObject? {
        guard let cls = NSClassFromString("NSCursor") as? NSObject.Type else { return nil }
        let sel = NSSelectorFromString(rawValue)
        guard cls.responds(to: sel) else { return nil }
        return cls.perform(sel)?.takeUnretainedValue() as? NSObject
    }

    fileprivate func push() { _ = cursor?.perform(NSSelectorFromString("push")) }

    fileprivate static func pop() {
        guard let cls = NSClassFromString("NSCursor") as? NSObject.Type else { return }
        _ = cls.perform(NSSelectorFromString("pop"))
    }
#endif
}

private struct MacCursorModifier: ViewModifier {
    let hover: MacCursor
    let active: MacCursor?
    let isActive: Bool
    let enabled: Bool

    func body(content: Content) -> some View {
#if targetEnvironment(macCatalyst)
        content.modifier(Tracker(hover: hover, active: active, isActive: isActive, enabled: enabled))
#else
        content
#endif
    }

#if targetEnvironment(macCatalyst)
    /// Legt beim Hineinfahren genau eine Form auf den Stapel und nimmt sie
    /// beim Hinausfahren oder Verschwinden wieder herunter, damit der Pfeil
    /// nie „hängen“ bleibt.
    private struct Tracker: ViewModifier {
        let hover: MacCursor
        let active: MacCursor?
        let isActive: Bool
        let enabled: Bool
        @State private var pushed: MacCursor?
        @State private var inside = false

        private var wanted: MacCursor? {
            guard enabled, inside || (isActive && pushed != nil) else { return nil }
            return isActive ? (active ?? hover) : hover
        }

        func body(content: Content) -> some View {
            content
                .onHover { inside = $0; sync() }
                .onChange(of: hover) { sync() }
                .onChange(of: isActive) { sync() }
                .onChange(of: enabled) { sync() }
                .onDisappear { if pushed != nil { MacCursor.pop(); pushed = nil } }
        }

        private func sync() {
            let target = wanted
            guard target != pushed else { return }
            if pushed != nil { MacCursor.pop() }
            target?.push()
            pushed = target
        }
    }
#endif
}

extension View {
    /// Zeigt auf dem Mac `hover`, solange der Zeiger über der Ansicht ist,
    /// und `active` (falls angegeben), solange `isActive` gilt – etwa beim Ziehen.
    func macCursor(_ hover: MacCursor, active: MacCursor? = nil, isActive: Bool = false,
                   enabled: Bool = true) -> some View {
        modifier(MacCursorModifier(hover: hover, active: active, isActive: isActive, enabled: enabled))
    }
}
