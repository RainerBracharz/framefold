import SwiftUI
import AVFoundation
import UIKit

/// „FrameFold im Studio": Hängt ein Monitor oder Beamer am iPhone (HDMI-Adapter
/// oder AirPlay), zeigt der externe Bildschirm NUR das Kamerabild mit einer
/// Katalogzeile — ohne Bedienelemente. Die Bedienung bleibt auf dem iPhone,
/// alle im Raum sehen das Werk.
///
/// Ohne laufende Aufnahme zeigt der Monitor einen Galerie-Standby mit Signet —
/// besser als ein gespiegelter Homescreen.
@MainActor
final class StudioMonitorHub: ObservableObject {
    static let shared = StudioMonitorHub()

    /// Die gerade aktive Aufnahme-Session (schwach – der Sucher besitzt sie).
    @Published private(set) var controller: LiveCaptureController?
    /// Name des Werks für die Katalogzeile am Monitor.
    @Published var projectName: String?
    /// Ist gerade ein externer Bildschirm verbunden?
    @Published private(set) var isConnected = false
    /// Studio (Mac): Bild, das der Betrachter gerade zeigt (nil = Live-Bild).
    /// Die Vorschau auf dem zweiten Bildschirm zeigt dasselbe wie das Studio.
    @Published var studioFrameURL: URL?

    private var windows: [String: UIWindow] = [:]
    private var didActivate = false
    private var observers: [NSObjectProtocol] = []

    func register(_ controller: LiveCaptureController, projectName: String?) {
        self.controller = controller
        self.projectName = projectName
    }

    func unregister(_ controller: LiveCaptureController) {
        if self.controller === controller {
            self.controller = nil
            self.projectName = nil
        }
    }

    /// Einmal beim App-Start aufrufen – ab dann kümmert sich der Hub selbst
    /// um auftauchende und verschwindende externe Bildschirme.
    func activate() {
        // Mehrfaches Aufrufen (neue Szene, neu aufgebaute View) würde sonst
        // doppelte Fenster erzeugen.
        guard !didActivate else { return }
        didActivate = true

        // Hängt der Beamer beim App-Start schon dran, ist die Benachrichtigung
        // längst durch – diese Displays müssen wir selbst einsammeln.
        for scene in UIApplication.shared.connectedScenes {
            if let ws = scene as? UIWindowScene,
               ws.session.role == .windowExternalDisplayNonInteractive {
                attach(to: ws)
            }
        }

        observers.append(NotificationCenter.default.addObserver(
            forName: UIScene.willConnectNotification, object: nil, queue: .main
        ) { note in
            Task { @MainActor in
                guard let scene = note.object as? UIWindowScene,
                      scene.session.role == .windowExternalDisplayNonInteractive
                else { return }
                StudioMonitorHub.shared.attach(to: scene)
            }
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: UIScene.didDisconnectNotification, object: nil, queue: .main
        ) { note in
            Task { @MainActor in
                guard let scene = note.object as? UIWindowScene else { return }
                StudioMonitorHub.shared.windows
                    .removeValue(forKey: scene.session.persistentIdentifier)
                StudioMonitorHub.shared.isConnected =
                    !StudioMonitorHub.shared.windows.isEmpty
            }
        })
    }

    /// Ein Fenster auf dem externen Bildschirm öffnen.
    private func attach(to scene: UIWindowScene) {
        let id = scene.session.persistentIdentifier
        guard windows[id] == nil else { return }
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: StudioMonitorView())
        window.isHidden = false
        windows[id] = window
        isConnected = true
    }
}

// MARK: Die Ansicht auf dem Monitor

struct StudioMonitorView: View {
    @ObservedObject private var hub = StudioMonitorHub.shared
    /// Mac: eigenes Fenster, das auf den zweiten Bildschirm wandert
    var isMacWindow = false

    var body: some View {
        ZStack {
            (isMacWindow ? Color.black : Theme.darkroom).ignoresSafeArea()
            if isMacWindow, let url = hub.studioFrameURL {
                // Studio zeigt ein aufgenommenes Bild (Blättern, Abspielen)
                MonitorFrame(url: url)
            } else if let controller = hub.controller {
                StudioLiveView(controller: controller, projectName: hub.projectName, bare: isMacWindow)
            } else {
                standby
            }
        }
        #if targetEnvironment(macCatalyst)
        .background(MonitorWindowPlacer(active: isMacWindow))
        #endif
    }

    /// Galerie-Standby: das Signet atmet leise, mehr nicht.
    private var standby: some View {
        VStack(spacing: 22) {
            FoldMark(size: 72, color: Theme.paperOnDark)
            Text("FrameFold")
                .font(Theme.serif(34, .light))
                .foregroundStyle(Theme.paperOnDark)
            CatalogLabel("Studio-Monitor · bereit",
                         color: Theme.paperOnDark.opacity(0.65), size: 12)
        }
    }
}

/// Live-Bild plus Katalogzeile – beobachtet den Aufnahme-Controller direkt,
/// damit der Zähler auf dem Monitor mitläuft.
private struct StudioLiveView: View {
    @ObservedObject var controller: LiveCaptureController
    let projectName: String?
    /// Mac-Vorschaufenster: nur das Bild, bildschirmfüllend – wie die
    /// Vollbild-Vorschau in Studio-Programmen
    var bare = false

    var body: some View {
        if bare {
            cameraLayer
        } else {
            gallery
        }
    }

    private var gallery: some View {
        ZStack(alignment: .bottom) {
            // Ab dem zweiten Bild steht neben dem Kamerabild der Film, der
            // gerade entsteht: links die Hände bei der Arbeit, rechts das
            // Werk, das daraus wird.
            if controller.loopFrames.count >= 2 {
                HStack(spacing: 0) {
                    cameraLayer
                    Rectangle().fill(Theme.paperOnDark.opacity(0.25)).frame(width: 1)
                    VStack(spacing: 14) {
                        LiveLoopView(frames: controller.loopFrames)
                            .padding(.horizontal, 28)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        CatalogLabel("Der Film bisher",
                                     color: Theme.paperOnDark.opacity(0.6), size: 12)
                            .padding(.bottom, 76)
                    }
                    .padding(.top, 28)
                }
            } else {
                cameraLayer
            }

            // Katalogzeile wie unter einem gehängten Werk
            HStack(spacing: 14) {
                FoldMark(size: 22, color: Theme.paperOnDark)
                if let projectName, !projectName.isEmpty {
                    Text(projectName)
                        .font(Theme.serif(19, .light))
                        .foregroundStyle(Theme.paperOnDark)
                }
                Spacer()
                CatalogLabel(
                    verbatim: String(format: String(localized: "Blatt %02d"),
                                     controller.capturedCount),
                    color: Theme.paperOnDark, size: 13)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 16)
            .background(Theme.darkroom.opacity(0.85))
        }
    }
}

extension StudioLiveView {
    @ViewBuilder
    fileprivate var cameraLayer: some View {
        #if targetEnvironment(simulator)
        if let preview = controller.simulatedPreview {
            Image(uiImage: preview)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        #else
        if Platform.simulatedCamera {
            // Testläufe am Mac mit Ersatzkamera (FF_SIM_FRAMES)
            if let preview = controller.simulatedPreview {
                Image(uiImage: preview).resizable().scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            MonitorPreview(session: controller.session)
                .ignoresSafeArea()
        }
        #endif
    }
}

/// Zweite Vorschau-Ebene derselben Kamera-Session – eine AVCaptureSession
/// kann beliebig viele Preview-Layer speisen.
private struct MonitorPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> CameraPreview.PreviewView {
        let view = CameraPreview.PreviewView()
        view.videoPreviewLayer.session = session
        // Ganzes Bild zeigen (Balken statt Beschnitt) – am Monitor soll
        // nichts vom Werk fehlen.
        view.videoPreviewLayer.videoGravity = .resizeAspect
        // Am iPhone wie im Aufnahmeweg (Hochformat); die Kamera über dem
        // Mac-Tisch liefert ihr Bild schon richtig herum (Querformat).
        if !Platform.isMac, let conn = view.videoPreviewLayer.connection,
           conn.isVideoRotationAngleSupported(90) {
            conn.videoRotationAngle = 90
        }
        return view
    }

    func updateUIView(_ uiView: CameraPreview.PreviewView, context: Context) {
        // Wechselt die Session (zweite Aufnahme), muss der Layer nachziehen.
        if uiView.videoPreviewLayer.session !== session {
            uiView.videoPreviewLayer.session = session
        }
    }
}

/// Ein aufgenommenes Bild des Werks, bildschirmfüllend.
private struct MonitorFrame: View {
    let url: URL
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: url) {
            let url = url
            let loaded = await Task.detached(priority: .userInitiated) {
                UIImage.thumbnail(at: url, maxPixelSize: 3840)
            }.value
            if !Task.isCancelled, let loaded { image = loaded }
        }
    }
}

#if targetEnvironment(macCatalyst)
/// Schiebt das Vorschaufenster auf einen zweiten Bildschirm und schaltet es
/// dort auf Vollbild. Mac Catalyst kennt keine Bildschirmliste; die kommt
/// aus AppKit (öffentliche Klassen, zur Laufzeit angesprochen). Gibt es nur
/// einen Bildschirm, bleibt es ein normales Fenster.
private struct MonitorWindowPlacer: UIViewRepresentable {
    let active: Bool

    static let windowTitle = "FrameFold – Vorschau"

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        guard active else { return view }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            guard let scene = view.window?.windowScene else { return }
            scene.title = Self.windowTitle
            scene.titlebar?.titleVisibility = .hidden
            guard let target = Self.secondScreenFrame() else { return }
            scene.requestGeometryUpdate(.Mac(systemFrame: target)) { _ in }
            // Nach dem Umzug Vollbild (wie der grüne Knopf)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { Self.toggleFullScreen() }
        }
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {}

    /// Rahmen des ersten Bildschirms, der nicht der Hauptbildschirm ist –
    /// umgerechnet in die Koordinaten von UIKit (Ursprung oben links).
    private static func secondScreenFrame() -> CGRect? {
        guard let screenClass = NSClassFromString("NSScreen") as? NSObject.Type,
              let screens = screenClass.value(forKey: "screens") as? [NSObject],
              screens.count > 1,
              let main = (screens[0].value(forKey: "frame") as? NSValue)?.cgRectValue,
              let other = (screens[1].value(forKey: "frame") as? NSValue)?.cgRectValue
        else { return nil }
        let y = main.height - (other.origin.y + other.height)
        return CGRect(x: other.origin.x, y: y, width: other.width, height: other.height)
    }

    private static func toggleFullScreen() {
        guard let appClass = NSClassFromString("NSApplication") as? NSObject.Type,
              let app = appClass.value(forKey: "sharedApplication") as? NSObject,
              let windows = app.value(forKey: "windows") as? [NSObject],
              let window = windows.first(where: { ($0.value(forKey: "title") as? String) == windowTitle })
        else { return }
        let selector = NSSelectorFromString("toggleFullScreen:")
        if window.responds(to: selector) { window.perform(selector, with: nil) }
    }
}
#endif
