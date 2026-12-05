import Foundation

/// Canal de pantalla del GamePad (doble pantalla): una sola instancia viva de
/// `ScreenClient`, y solo mientras coinciden tres cosas: hay enlace (el
/// servicio lo enlaza con host, puerto y sesión del `ok`), la pantalla
/// GamePad la pide con el tamaño de su zona táctil en píxeles, y la app está
/// en primer plano. Cada cambio recalcula: abrir y cerrar son idempotentes.
final class ScreenLink: ObservableObject {
    static let shared = ScreenLink()

    private struct Endpoint: Equatable {
        let host: String
        let port: Int
        let sessionId: UInt32
    }

    struct Request: Equatable {
        let width: Int
        let height: Int
        let quality: Int
    }

    private struct Live: Equatable {
        let endpoint: Endpoint
        let request: Request
    }

    /// Cliente vivo (la pantalla GamePad pinta sus flujos), o nil.
    @Published private(set) var client: ScreenClient?

    private var endpoint: Endpoint?
    private var request: Request?
    private var foreground = false
    private var live: Live?
    private var wantsAudio = false
    private var audioEndpoint: Endpoint?
    private var audioClient: GamePadAudioClient?

    /// El servicio, con el `ok` de un mando (un Nunchuk no tiene pantalla).
    func bind(host: String, port: Int, sessionId: UInt32) {
        endpoint = Endpoint(host: host, port: port, sessionId: sessionId)
        reconcile()
    }

    /// El servicio, al cerrar el enlace.
    func unbind() {
        endpoint = nil
        reconcile()
    }

    /// La pantalla GamePad operativa y como GamePad: tamaño máximo que quiere (píxeles).
    func request(_ settings: Request) {
        request = settings
        reconcile()
    }

    func requestAudio(_ enabled: Bool) {
        wantsAudio = enabled
        reconcileAudio()
    }

    /// La pantalla GamePad se va (o deja de ser GamePad).
    func release() {
        request = nil
        wantsAudio = false
        reconcile()
    }

    /// La escena: activa → true; inactiva/segundo plano → false.
    func setForeground(_ value: Bool) {
        foreground = value
        reconcile()
    }

    private func reconcileAudio() {
        let wanted = foreground && wantsAudio ? endpoint : nil
        guard wanted != audioEndpoint else { return }
        audioClient?.close()
        audioClient = nil
        audioEndpoint = wanted
        if let wanted {
            let client = GamePadAudioClient(host: wanted.host, port: wanted.port, sessionID: wanted.sessionId)
            audioClient = client
            client.start()
        }
    }

    private func reconcile() {
        reconcileAudio()
        var wanted: Live?
        if let ep = endpoint, let req = request, foreground { wanted = Live(endpoint: ep, request: req) }
        if wanted == live { return }
        client?.close()
        client = nil
        live = wanted
        if let w = wanted {
            let c = ScreenClient(
                host: w.endpoint.host, port: w.endpoint.port, sessionId: w.endpoint.sessionId,
                maxWidth: w.request.width, maxHeight: w.request.height, quality: w.request.quality
            )
            c.start()
            client = c
        }
    }
}
