import AVFoundation
import CoreAudio
import CoreMedia
import IOKit
import CParakeet
import Foundation

/// Homebrew's ggml ships Metal/CPU as dynamically loaded backends. Every model init must touch this first
/// (Swift runs global initializers exactly once, thread-safely).
let ggmlBackends: Void = ggml_backend_load_all()

/// On-device speech-to-text: Parakeet TDT via whisper.cpp's libparakeet (Metal). The model stays loaded.
final class Parakeet {
    private let ctx: OpaquePointer
    private let queue = DispatchQueue(label: "murmur.parakeet", qos: .userInitiated)

    init(modelPath: String) throws {
        ggmlBackends
        var params = parakeet_context_default_params()
        params.use_gpu = true
        guard let ctx = parakeet_init_from_file_with_params(modelPath, params) else {
            throw MurmurError.message("Could not load speech model at \(modelPath)")
        }
        self.ctx = ctx
    }

    deinit { parakeet_free(ctx) }



    /// Transcribes 16 kHz mono float samples.
    func transcribe(_ samples: [Float]) async -> String {
        await withCheckedContinuation { cont in
            queue.async { [ctx] in
                // A short tail of silence keeps the last word from being clipped.
                let padded = samples + [Float](repeating: 0, count: 4800)
                var p = parakeet_full_default_params(PARAKEET_SAMPLING_GREEDY)
                p.n_threads = 4
                p.no_context = true
                let rc = padded.withUnsafeBufferPointer { buf in
                    parakeet_full(ctx, p, buf.baseAddress, Int32(buf.count))
                }
                guard rc == 0 else { return cont.resume(returning: "") }
                var parts: [String] = []
                for i in 0..<parakeet_full_n_segments(ctx) {
                    if let c = parakeet_full_get_segment_text(ctx, i) { parts.append(String(cString: c)) }
                }
                let text = parts.joined(separator: " ")
                    .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                cont.resume(returning: text)
            }
        }
    }

    /// Runs one tiny inference so the first real dictation doesn't pay Metal warm-up cost.
    func warmUp() async { _ = await transcribe([Float](repeating: 0, count: 8000)) }
}

/// Captures the microphone as 16 kHz mono floats. Call from the main thread.
/// AVCaptureSession, not AVAudioEngine: the engine's input format follows the output device, so with Bluetooth
/// headphones it often started on a stale format and delivered nothing, then reconfigured and stopped.
final class Recorder: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    private var session: AVCaptureSession?
    private var device: AVCaptureDevice?
    private let queue = DispatchQueue(label: "murmur.recorder", qos: .userInitiated)
    private var samples: [Float] = []
    private let lock = NSLock()
    private var observers: [NSObjectProtocol] = []
    /// Capture delivers ~10 ms blocks; level and VAD callbacks get ~21 ms batches so the main thread isn't
    /// re-rendering the waveform 100 times a second. Touched only on `queue`.
    private var pending: [Float] = []
    private static let batch = 336

    /// Called on the audio thread with a 0...1 loudness value.
    var onLevel: ((Float) -> Void)?
    /// Called on the audio thread with each new block of 16 kHz mono samples.
    var onSamples: (([Float]) -> Void)?
    /// Called on the main thread when the mic went away mid-recording and could not be reopened.
    var onInterrupted: (() -> Void)?
    /// Times the mic was reopened during this recording (device unplugged, capture error).
    private(set) var restarts = 0

    /// The mic to record from: the system default, except Bluetooth headphones when the Mac has its own mic
    /// (their mic forces the headset into low-quality call mode and is slow to start).
    static func chooseMic() -> AVCaptureDevice? {
        let fallback = AVCaptureDevice.default(for: .audio)
        // With the lid shut the built-in mic is cut off in hardware and would record silence.
        guard Prefs.preferBuiltInMic, let fallback, isBluetooth(fallback), !lidClosed else { return fallback }
        let mics = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified).devices
        return mics.first { $0.transportType == Int32(bitPattern: kAudioDeviceTransportTypeBuiltIn) } ?? fallback
    }

    static var lidClosed: Bool {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        defer { IOObjectRelease(root) }
        return IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Bool ?? false
    }

    static func isBluetooth(_ d: AVCaptureDevice) -> Bool {
        [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE].contains(UInt32(bitPattern: d.transportType))
    }

    func start() throws {
        close()
        queue.sync { pending.removeAll(keepingCapacity: true) }
        lock.withLock { samples.removeAll(keepingCapacity: true) }
        restarts = 0
        try open()
    }

    func stop() -> [Float] {
        close()
        queue.sync {} // let any buffer already being processed land
        return lock.withLock { samples }
    }

    var deviceName: String? { device?.localizedName }

    private func open() throws {
        guard let mic = Self.chooseMic() else { throw MurmurError.message("No microphone available") }
        let session = AVCaptureSession()
        let input = try AVCaptureDeviceInput(device: mic)
        let output = AVCaptureAudioDataOutput()
        output.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddInput(input), session.canAddOutput(output) else {
            throw MurmurError.message("Could not open \(mic.localizedName)")
        }
        session.addInput(input)
        session.addOutput(output)
        self.session = session
        device = mic
        let nc = NotificationCenter.default
        observers = [
            nc.addObserver(forName: .AVCaptureDeviceWasDisconnected, object: mic, queue: .main) { [weak self, weak session] _ in
                self?.reopen(ifStill: session)
            },
            nc.addObserver(forName: .AVCaptureSessionRuntimeError, object: session, queue: .main) { [weak self, weak session] _ in
                self?.reopen(ifStill: session)
            },
        ]
        session.startRunning()
        guard session.isRunning else { close(); throw MurmurError.message("Could not start \(mic.localizedName)") }
    }

    private func close() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        session?.stopRunning()
        session = nil
        device = nil
    }

    /// The mic went away mid-recording: switch to whatever is available now and keep the samples so far.
    /// Gives up after a few tries so a flapping device can't loop forever.
    private func reopen(ifStill old: AVCaptureSession?) {
        guard let old, session === old else { return } // stale: already stopped or reopened
        close()
        restarts += 1
        do {
            guard restarts <= 3 else { throw MurmurError.message("Microphone keeps disconnecting") }
            try open()
        } catch {
            NSLog("Murmur: could not reopen microphone: \(error.localizedDescription)")
            onInterrupted?()
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        var list = AudioBufferList()
        var block: CMBlockBuffer?
        guard CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            buffer, bufferListSizeNeededOut: nil, bufferListOut: &list, bufferListSize: MemoryLayout<AudioBufferList>.size,
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, blockBufferOut: &block) == noErr,
            let data = list.mBuffers.mData else { return }
        let chunk = withExtendedLifetime(block) {
            Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: Float.self),
                                      count: Int(list.mBuffers.mDataByteSize) / MemoryLayout<Float>.size))
        }
        guard !chunk.isEmpty else { return }
        lock.withLock { samples.append(contentsOf: chunk) }
        pending.append(contentsOf: chunk)
        guard pending.count >= Self.batch else { return }
        var sum: Float = 0
        for x in pending { sum += x * x }
        let db = 20 * log10(max(sqrt(sum / Float(pending.count)), 1e-7))
        onLevel?(min(max((db + 55) / 45, 0), 1))
        onSamples?(pending)
        pending.removeAll(keepingCapacity: true)
    }
}

/// Streaming voice-activity detection with Silero (whisper.cpp). Reports one speech probability per 32 ms frame.
final class VoiceDetector {
    static let frame = 512 // samples per probability at 16 kHz
    private let ctx: OpaquePointer
    private let queue = DispatchQueue(label: "murmur.vad", qos: .userInitiated)
    private var pending: [Float] = []

    init(modelPath: String) throws {
        ggmlBackends
        var params = whisper_vad_default_context_params()
        params.n_threads = 1
        params.use_gpu = false // tiny model; CPU avoids contending with Parakeet on the GPU
        guard let ctx = whisper_vad_init_from_file_with_params(modelPath, params) else {
            throw MurmurError.message("Could not load voice detector at \(modelPath)")
        }
        self.ctx = ctx
    }

    deinit { whisper_vad_free(ctx) }

    /// Clears the LSTM state between recordings.
    private var generation = 0

    func reset() {
        queue.async { [self] in
            generation += 1
            pending.removeAll()
            whisper_vad_reset_state(ctx)
        }
    }

    /// Buffers samples and calls `onProbs` (off the main thread) with probabilities for each complete frame.
    func feed(_ samples: [Float], onProbs: @escaping (_ probs: [Float], _ generation: Int) -> Void) {
        queue.async { [self] in
            pending.append(contentsOf: samples)
            let usable = pending.count / Self.frame * Self.frame
            guard usable > 0 else { return }
            let ok = pending.withUnsafeBufferPointer { whisper_vad_detect_speech_no_reset(ctx, $0.baseAddress, Int32(usable)) }
            pending.removeFirst(usable)
            guard ok, let probs = whisper_vad_probs(ctx) else { return }
            onProbs(Array(UnsafeBufferPointer(start: probs, count: Int(whisper_vad_n_probs(ctx)))), generation)
        }
    }
}

/// Minimal client for the local Ollama server.
struct Ollama {
    var base = URL(string: "http://127.0.0.1:11434")!

    struct Message: Codable { var role: String; var content: String }

    func isUp() async -> Bool {
        var req = URLRequest(url: base.appendingPathComponent("api/tags"))
        req.timeoutInterval = 1.5
        return (try? await URLSession.shared.data(for: req)).map { ($0.1 as? HTTPURLResponse)?.statusCode == 200 } ?? false
    }

    func chat(model: String, messages: [Message], temperature: Double = 0.2) async throws -> String {
        var text = ""
        for try await piece in stream(model: model, messages: messages, temperature: temperature) { text += piece }
        return text
    }

    func stream(model: String, messages: [Message], temperature: Double = 0.5, contextTokens: Int? = nil) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var req = URLRequest(url: base.appendingPathComponent("api/chat"))
                    req.httpMethod = "POST"
                    req.timeoutInterval = 120
                    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    let body: [String: Any] = [
                        "model": model,
                        "stream": true,
                        "keep_alive": "30m",
                        // One fixed window for every call, so Ollama never reloads the model between cleanup and Ask.
                        "options": ["temperature": temperature, "num_ctx": contextTokens ?? 16_384],
                        "messages": messages.map { ["role": $0.role, "content": $0.content] },
                    ]
                    req.httpBody = try JSONSerialization.data(withJSONObject: body)
                    let (bytes, response) = try await URLSession.shared.bytes(for: req)
                    guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                        throw MurmurError.message("Ollama returned an error. Is \(model) pulled?")
                    }
                    for try await line in bytes.lines {
                        guard let data = line.data(using: .utf8),
                              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                        if let err = obj["error"] as? String { throw MurmurError.message(err) }
                        if let msg = obj["message"] as? [String: Any], let c = msg["content"] as? String, !c.isEmpty {
                            continuation.yield(c)
                        }
                        if obj["done"] as? Bool == true { break }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Loads the model into memory so the first request is fast.
    func warm(model: String) async {
        _ = try? await chat(model: model, messages: [.init(role: "user", content: "hi")])
    }
}

enum MurmurError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let m) = self { return m }; return nil }
}
