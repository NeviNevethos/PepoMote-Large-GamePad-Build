import AVFoundation
import Foundation
import Network

final class GamePadAudioClient {
    private static let frames: AVAudioFrameCount = 576
    private static let packetBytes = 4 + Int(frames) * 4
    private static let startBuffers = 5 // 60 ms to absorb Wi-Fi jitter
    private static let maxBuffers = 12  // 144 ms cap to limit audio lag
    private let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
    private let queue = DispatchQueue(label: "pepomote.gamepad-audio")
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let host: String
    private let port: Int
    private let sessionID: UInt32

    private var connection: NWConnection?
    private var received = Data()
    private var accepted = false
    private var closed = false
    private var pendingBuffers = 0
    private var playbackGeneration = 0
    private var timeout: DispatchWorkItem?

    init(host: String, port: Int, sessionID: UInt32) {
        self.host = host
        self.port = port
        self.sessionID = sessionID
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
    }

    func start() {
        queue.async { self.connect() }
    }

    func close() {
        queue.async {
            self.closed = true
            self.disconnect()
        }
    }

    private func connect() {
        guard !closed, connection == nil, let rawPort = UInt16(exactly: port),
              let nwPort = NWEndpoint.Port(rawValue: rawPort) else { return }
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let socket = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: NWParameters(tls: nil, tcp: tcp))
        connection = socket
        socket.start(queue: queue)
        let request = Data("{\"m\":\"gamepad_audio\",\"session_id\":\(sessionID)}\n".utf8)
        socket.send(content: request, completion: .contentProcessed { [weak self, weak socket] error in
            guard let self, let socket, self.connection === socket else { return }
            if error == nil { self.receive(from: socket) } else { self.retry(socket) }
        })
        armTimeout(socket)
    }

    private func receive(from socket: NWConnection) {
        socket.receive(minimumIncompleteLength: 1, maximumLength: 8_192) { [weak self, weak socket] data, _, finished, error in
            guard let self, let socket, self.connection === socket else { return }
            if let data, !data.isEmpty {
                self.received.append(data)
                guard self.consume() else {
                    self.retry(socket)
                    return
                }
                self.armTimeout(socket)
            }
            if error != nil || finished { self.retry(socket) } else { self.receive(from: socket) }
        }
    }

    private func consume() -> Bool {
        if !accepted {
            guard let newline = received.firstIndex(of: 10) else { return received.count < 512 }
            guard newline - received.startIndex < 512,
                  let reply = (try? JSONSerialization.jsonObject(with: Data(received[..<newline]))) as? [String: Any],
                  reply["m"] as? String == "gamepad_audio", reply["ok"] as? Bool == true else { return false }
            received.removeFirst(newline - received.startIndex + 1)
            accepted = true
        }
        let audioMagic = Data([80, 77, 65, 49])
        let keepaliveMagic = Data([80, 77, 65, 48])
        while received.count >= Self.packetBytes {
            let magic = received.prefix(4)
            if magic == audioMagic {
                enqueue(received.dropFirst(4).prefix(Self.packetBytes - 4))
            } else if magic != keepaliveMagic {
                return false
            }
            received.removeFirst(Self.packetBytes)
        }
        return true
    }

    private func enqueue(_ pcm: Data) {
        if !engine.isRunning {
            resetPlayback()
            do { try engine.start() } catch { return }
        }
        guard pendingBuffers < Self.maxBuffers,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: Self.frames),
              let channels = buffer.floatChannelData else { return }
        buffer.frameLength = Self.frames
        pcm.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            for frame in 0..<Int(Self.frames) {
                for channel in 0..<2 {
                    let i = frame * 4 + channel * 2
                    let sample = UInt16(bytes[i]) | (UInt16(bytes[i + 1]) << 8)
                    channels[channel][frame] = Float(Int16(bitPattern: sample)) / 32_768
                }
            }
        }
        pendingBuffers += 1
        let generation = playbackGeneration
        // Count queued audio at the player, before downstream and hardware latency.
        player.scheduleBuffer(buffer, completionCallbackType: .dataRendered) { [weak self] _ in
            guard let self else { return }
            self.queue.async {
                guard self.playbackGeneration == generation else { return }
                self.pendingBuffers -= 1
                // After an underrun, collect another group before resuming.
                if self.pendingBuffers == 0 { self.player.pause() }
            }
        }
        if !player.isPlaying && pendingBuffers >= Self.startBuffers { player.play() }
    }

    private func armTimeout(_ socket: NWConnection) {
        timeout?.cancel()
        let deadline = DispatchWorkItem { [weak self, weak socket] in
            guard let self, let socket else { return }
            self.retry(socket)
        }
        timeout = deadline
        queue.asyncAfter(deadline: .now() + 4, execute: deadline)
    }

    private func retry(_ socket: NWConnection) {
        guard connection === socket else { return }
        disconnect()
        queue.asyncAfter(deadline: .now() + 5) { [weak self] in self?.connect() }
    }

    private func disconnect() {
        timeout?.cancel()
        timeout = nil
        connection?.cancel()
        connection = nil
        received.removeAll()
        accepted = false
        resetPlayback()
        engine.stop()
    }

    private func resetPlayback() {
        playbackGeneration += 1
        pendingBuffers = 0
        player.stop()
    }
}
