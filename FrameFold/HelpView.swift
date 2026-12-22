import SwiftUI

/// Kurze Anleitungen in der App – nach Themen, jeweils wenige Schritte.
struct HelpView: View {
    @Environment(\.dismiss) private var dismiss

    struct Topic: Identifiable {
        let id: String
        let symbol: String
        let title: LocalizedStringKey
        let steps: [LocalizedStringKey]
    }

    static let topics: [Topic] = [
        Topic(id: "start", symbol: "sparkles", title: "Erste Schritte", steps: [
            "Im Tab „Kamera“ ein Werk anlegen und das Gerät aufs Stativ stellen.",
            "Ein kleines Stück bewegen und die Hände aus dem Bild nehmen. FrameFold löst von selbst aus.",
            "„Fertig“ zeigt den Film. Im Tab „Werke“ geht es weiter: exportieren, Ton, Titel.",
            "Das Beispielwerk „Faltung“ zeigt, wie ein fertiges Werk aussieht.",
        ]),
        Topic(id: "camera", symbol: "camera.aperture", title: "Kamera und Auslöser", steps: [
            "Der Auto-Auslöser wartet, bis die Szene ruhig ist und keine Hände zu sehen sind.",
            "Auslösen geht auch von Hand: großer Knopf, Lautstärketasten, Apple Watch, Klatschen.",
            "Gedrückt halten startet einen Selbstauslöser von 3 Sekunden.",
            "„Kamera verrutscht?“ erscheint, wenn das Stativ angestoßen wurde. Das erste Bild hilft beim Ausrichten.",
        ]),
        Topic(id: "set", symbol: "lightbulb", title: "Tipps fürs Set", steps: [
            "Nutze gleichmäßiges Raumlicht. Licht vom Fenster mit ziehenden Wolken lässt den Film flackern.",
            "Kleine Schritte machen weiche, große Schritte schnelle Bewegung.",
            "10 Bilder sind eine Sekunde Film bei 10 Bildern pro Sekunde.",
            "Die Zwiebelhaut zeigt das vorige Bild durchscheinend. So sieht man den letzten Schritt.",
            "In den Kamera-Einstellungen (ab „Erweitert“) blendet „Nächsten Schritt zeigen“ in Amber ein, wohin sich das Bewegte als Nächstes schiebt.",
        ]),
        Topic(id: "works", symbol: "square.grid.3x3", title: "Werke und Kontaktbogen", steps: [
            "Ein Bild lange drücken: neu aufnehmen, verdoppeln, verschieben, Text & Zeichnen, Geräusch.",
            "Bilder per Ziehen umordnen; entfernte Bilder liegen 30 Tage im Papierkorb.",
            "Alles lässt sich mit den Pfeil-Knöpfen oder ⌘Z rückgängig machen.",
            "Fotos aus der Mediathek lassen sich als Bilder anhängen.",
            "In der Werkliste ein Werk lange drücken und „Als Datei teilen …“ wählen. So kommt es per AirDrop oder „Dateien“ auf ein anderes Gerät. Dort öffnet FrameFold eine Kopie.",
        ]),
        Topic(id: "export", symbol: "square.and.arrow.up", title: "Exportieren", steps: [
            "Bildrate, Format und Look wählen, dann „Stop-Motion exportieren“.",
            "Titel und Abspann eintragen. Sie kommen vor und hinter den Film.",
            "Greenscreen ersetzt Grün oder Blau durch ein Bild oder einen Film.",
            "Daumenkino und Kontaktbogen gibt es als PDF zum Drucken.",
            "Kamerafahrt (ab „Erweitert“) erzeugt Schwenk und Zoom über einen Bildbereich.",
        ]),
        Topic(id: "sound", symbol: "waveform", title: "Ton", steps: [
            "Musik oder Ton aus Dateien hinzufügen, Stimme direkt aufnehmen oder Text sprechen lassen.",
            "Geräusche wie Plopp, Wusch oder Tadaa lassen sich an jedes Bild hängen.",
            "Fünf Musikstücke von „Fröhlich“ bis „Verfolgung“ und Stimmeffekte (hoch, tief, Roboter) findest du im Studio unter „Ton“. Jede Spur lässt sich kürzen und blenden.",
            "Im Studio hat jede Spur ein Startbild und eine Lautstärke; die Wellenform liegt unter der Zeitleiste.",
            "Im X-Sheet werden Mundformen den Bildern zugeordnet. Das geht auf Wunsch auch automatisch.",
        ]),
        Topic(id: "studio", symbol: "slider.horizontal.below.rectangle", title: "Studio", steps: [
            "Ab „Erweitert“ zeigt die Kamera am Mac und iPad die Studio-Arbeitsfläche, am iPhone nach Einschalten in den Kamera-Einstellungen.",
            "Zeitleiste, Abspielen, Umschalten zwischen Live-Bild und Aufnahme, Zwiebelhaut über mehrere Bilder.",
            "Masken, Raster, Lupe, Referenzbild mit Chroma-Key, Differenz- und Belichtungsansicht.",
            "Alle Tastaturbefehle stehen im Menü „Studio“.",
            "Für Profi-Sets steuert FrameFold eine Spiegelreflex per USB (Mac), Licht über Art-Net und Motion Control per Bluetooth. Die Werte stellst du je Bild ein, sie werden vor dem Auslösen gesetzt.",
        ]),
        Topic(id: "drawing", symbol: "pencil.and.scribble", title: "Text & Zeichnen", steps: [
            "Ein Bild lange drücken und „Text & Zeichnen …“ wählen.",
            "Ins Bild tippen setzt Text oder Sprechblase; sie gelten für mehrere Bilder.",
            "Mit dem Stift auf genau dieses Bild zeichnen.",
            "Im Export wird alles in den Film eingebrannt.",
            "Bild-Ebene legt eigene Bilder (auch mit Transparenz) über den Film. Für Rotoskopie wählst du „Video als Bilder …“, zeichnest darüber und ersetzt das Foto durch Papier.",
        ]),
        Topic(id: "foldtemplate", symbol: "arrow.triangle.turn.up.right.diamond", title: "Faltvorlagen", steps: [
            "Im Werk „Faltvorlage“ tippen und ein Muster wählen. Das erste Bild des Werks wird mit dem Muster gedruckt.",
            "Hypar, Kreisfalte und Miura-ori haben Bergfalten (rot, Strich-Punkt) und Talfalten (blau, gestrichelt).",
            "Ausdrucken, falten und jeden Faltschritt mit FrameFold aufnehmen.",
            "Im Sucher kann das Muster als Hilfslinie mitlaufen (Kamera-Einstellungen, auf dem Mac unter Hilfslinien). Es legt sich auf das flache Blatt und zeigt mit jedem Bild die nächste Falte. Wölbt sich das Papier, blendet es aus.",
            "Hypar und Kreisfalte folgen dem Origami Simulator von Amanda Ghassaei, entstanden mit Erik Demaine und Tomohiro Tachi (MIT-Lizenz).",
        ]),
        Topic(id: "foldsequence", symbol: "square.stack.3d.down.right", title: "Faltfolgen", steps: [
            "In den Kamera-Einstellungen (auf dem Mac unter Hilfslinien) bietet „Faltmuster“ die Faltfolgen Brief, Hundekopf und Becher.",
            "Lege ein flaches Blatt auf einen Tisch in anderer Farbe und nimm es als erstes Bild auf.",
            "Der Sucher zeigt den nächsten Schritt mit dem Umriss nach der Faltung, der Faltlinie und einem Pfeil. Der Balken unter dem Blatt füllt sich, während du faltest.",
            "Mit „Automatik (Hände weg)“ nimmt die Kamera das Bild auf, sobald der Schritt gefaltet ist. Der Auslöser von Hand geht immer.",
            "Manche Schritte prüft die Kamera nicht, etwa wenn die Faltung den Umriss nicht ändert oder Papier und Tisch fast dieselbe Farbe haben. Das steht dann beim Schritt, und die Kamera löst wie gewohnt aus.",
        ]),
        Topic(id: "siri", symbol: "mic", title: "Siri und Kurzbefehle", steps: [
            "Sag während der Aufnahme zu Siri „Auslösen in FrameFold“, und die Kamera nimmt ein Bild auf.",
            "Ebenso gehen „Letztes Bild zurücknehmen in FrameFold“, „Aufnahme beenden in FrameFold“, „Aufnahme starten in FrameFold“ und „Stop-Motion exportieren in FrameFold“.",
            "Die fünf Befehle stehen auch in der App „Kurzbefehle“ und lassen sich dort zu eigenen Abläufen verbinden.",
        ]),
        Topic(id: "privacy", symbol: "lock", title: "Datenschutz", steps: [
            "Kein Konto, keine Werbung, keine Verbindung ins Internet. Licht (Art-Net) und Motion Control (Bluetooth) verbinden sich nur, wenn du sie einschaltest, und nur mit deinem eigenen Gerät.",
            "Bilder, Ton und Werke bleiben auf dem Gerät.",
            "Das Mikrofon wird nur auf Wunsch für Sprachaufnahmen und das Auslösen per Klatschen genutzt.",
            "Spracherkennung und Sprachausgabe laufen auf dem Gerät.",
        ]),
    ]

    var body: some View {
        NavigationStack {
            List(Self.topics) { topic in
                Section {
                    ForEach(Array(topic.steps.enumerated()), id: \.offset) { i, step in
                        HStack(alignment: .top, spacing: 10) {
                            Text("\(i + 1)").font(Theme.mono(11, .bold)).foregroundStyle(Theme.amber)
                                .frame(width: 16, alignment: .trailing)
                            Text(step).font(Theme.body).foregroundStyle(Theme.ink)
                        }
                        .padding(.vertical, 2)
                    }
                } header: {
                    Label(topic.title, systemImage: topic.symbol)
                        .font(Theme.caption(11)).tracking(1.2).textCase(.uppercase)
                        .foregroundStyle(Theme.graphite)
                }
                .listRowBackground(Theme.paperShade.opacity(0.5))
            }
            .safeAreaInset(edge: .bottom) { FeedbackButton() }
            .scrollContentBackground(.hidden)
            .background(Theme.paper)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    CatalogLabel("Hilfe", color: Theme.ink, size: 12)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }.foregroundStyle(Theme.ink)
                }
            }
        }
    }
}

/// Knopf „Hilfe“ für Einstellungen und Inspektor.
struct HelpButton: View {
    var dark = false
    @State private var shown = false
    var body: some View {
        Button { shown = true } label: {
            Label("Hilfe", systemImage: "questionmark.circle")
                .font(dark ? Theme.mono(11) : Theme.body)
                .foregroundStyle(dark ? Theme.paperOnDark : Theme.ink)
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $shown) { HelpView() }
    }
}

/// Rückmeldung an den Entwickler: öffnet eine Mail mit App-Version, Gerät und
/// System, damit Probleme nicht nur als Sterne ohne Text ankommen. Ohne
/// eingerichtete Mail öffnet sich die Support-Seite. Die Bewertungsfrage
/// bleibt davon unberührt (keine Umleitung Unzufriedener).
struct FeedbackButton: View {
    @Environment(\.openURL) private var openURL

    static let address = "rainer@bracharz.com"
    /// Deutsche Support-Seite für Deutsch, sonst die englische.
    static var supportPage: URL {
        let german = Locale.preferredLanguages.first?.hasPrefix("de") == true
        return URL(string: german ? "https://www.bracharz.com/framefold-support/"
                                  : "https://www.bracharz.com/en/framefold-support/")!
    }

    static var deviceLine: String {
        var info = utsname()
        uname(&info)
        let machine = withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "FrameFold \(v) (\(b)) · \(machine) · \(os)"
    }

    static var mailURL: URL? { mailURL(subject: "FrameFold", body: "\n\n\n" + deviceLine) }

    static func mailURL(subject: String, body: String) -> URL? {
        var c = URLComponents()
        c.scheme = "mailto"
        c.path = address
        c.queryItems = [
            URLQueryItem(name: "subject", value: subject),
            URLQueryItem(name: "body", value: body),
        ]
        return c.url
    }

    var body: some View {
        VStack(spacing: 4) {
            Button {
                guard let mail = Self.mailURL else { openURL(Self.supportPage); return }
                openURL(mail) { accepted in
                    if !accepted { openURL(Self.supportPage) }
                }
            } label: {
                Label("Problem melden oder Idee schicken", systemImage: "envelope")
                    .lineLimit(2).minimumScaleFactor(0.75)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(InkButtonStyle())
            Text("Öffnet eine Mail an den Entwickler. App-Version und Gerät stehen schon drin.")
                .font(Theme.caption(10)).foregroundStyle(Theme.graphite)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
        .background(Theme.paper)
    }
}
