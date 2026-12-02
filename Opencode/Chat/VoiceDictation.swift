import AVFoundation
import Speech
import SwiftUI

/// Dictation for the composer: the agent is asked out loud, without leaving
/// the chat.
///
/// What is said is written in the composer as text, so it can be read and
/// changed before it is sent. The audio stays on the iPhone when the recognizer
/// can work on the device (`supportsOnDeviceRecognition`), which is asked for
/// first; otherwise iOS transcribes it with its own service.
@MainActor
final class VoiceDictation: ObservableObject {
    enum State: Equatable {
        case idle
        case starting
        case listening
        case unavailable(String)
    }

    @Published private(set) var state: State = .idle
    /// What the recognizer has heard so far. It is drawn while the voice
    /// arrives and it is what goes into the composer when dictation ends.
    @Published private(set) var transcript = ""
    /// Level of the voice, from 0 to 1, for the waveform.
    @Published private(set) var level: CGFloat = 0

    private let recognizer: SFSpeechRecognizer?
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    /// A single prompt does not need a minute: dictation stops on its own, as
    /// the system's does, so the microphone is never left open.
    private var limitTask: Task<Void, Never>?

    init() {
        // The app's language, which is also the one the agent is asked in.
        let language = AppLanguage.current.isEnglish ? "en-US" : "es-ES"
        recognizer = SFSpeechRecognizer(locale: Locale(identifier: language))
    }

    var isListening: Bool { state == .listening }
    var isBusy: Bool { state == .listening || state == .starting }

    /// Where a failure is said, or `nil` when dictation is going well.
    var failure: String? {
        if case .unavailable(let message) = state { return message }
        return nil
    }

    // MARK: - Starting and stopping

    /// Starts dictating. The composer is not touched: what was written stays
    /// and the transcript is added to it when dictation ends.
    func start() {
        guard state == .idle || failure != nil else { return }

        transcript = ""
        level = 0
        state = .starting

        Task {
            do {
                try await authorize()
                try begin()
            } catch {
                finish(with: error.localizedDescription)
            }
        }
    }

    /// Ends dictating and returns what was heard, ready for the composer.
    @discardableResult
    func stop() -> String {
        let value = VoiceText.cleaned(transcript)
        finish(with: nil)
        return value
    }

    /// Puts the notice away after a failure.
    func dismiss() {
        if failure != nil {
            state = .idle
        }
    }

    // MARK: - Permissions and audio

    private func authorize() async throws {
        if SFSpeechRecognizer.authorizationStatus() != .authorized {
            let status = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { status in
                    continuation.resume(returning: status)
                }
            }

            guard status == .authorized else {
                throw VoiceDictationError.denied(
                    "El dictado necesita el reconocimiento de voz. Actívalo en Ajustes › Privacidad › Reconocimiento de voz."
                )
            }
        }

        if AVAudioApplication.shared.recordPermission != .granted {
            let granted = await AVAudioApplication.requestRecordPermission()
            guard granted else {
                throw VoiceDictationError.denied(
                    "El dictado necesita el micrófono. Actívalo en Ajustes › Privacidad › Micrófono."
                )
            }
        }
    }

    private func begin() throws {
        guard let recognizer, recognizer.isAvailable else {
            throw VoiceDictationError.unavailable(
                "El dictado no está disponible ahora mismo. Inténtalo en un momento."
            )
        }

        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement, options: [.duckOthers])
        try session.setActive(true, options: .notifyOthersOnDeactivation)

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        // It stays on the iPhone when the recognizer can: what is said to the
        // agent is not sent anywhere to be transcribed.
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        self.request = request

        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)

        // The tap runs on the audio thread: it feeds the recognizer and reads
        // the level there, and only the level hops to the main actor.
        let sink = request
        input.installTap(onBus: 0, bufferSize: 1_024, format: format) { buffer, _ in
            sink.append(buffer)

            let value = VoiceDictation.level(of: buffer)
            Task { @MainActor [weak self] in
                self?.level = value
            }
        }

        self.engine = engine
        try engine.start()
        state = .listening

        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor [weak self] in
                guard let self else { return }

                if let result {
                    self.transcript = result.bestTranscription.formattedString
                    if result.isFinal {
                        self.stop()
                    }
                }

                if error != nil, self.isListening {
                    self.stop()
                }
            }
        }

        limitTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            guard let self, !Task.isCancelled, self.isListening else { return }
            self.stop()
        }
    }

    private func finish(with failure: String?) {
        limitTask?.cancel()
        limitTask = nil
        task?.cancel()
        task = nil
        request?.endAudio()
        request = nil

        if let engine {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        engine = nil

        try? AVAudioSession.sharedInstance().setActive(
            false,
            options: .notifyOthersOnDeactivation
        )

        level = 0
        state = failure.map(State.unavailable) ?? .idle
    }

    /// Level of the buffer, from 0 to 1: its RMS over the range a voice
    /// occupies, so a silent room stays at 0 and a closed microphone is not
    /// mistaken for a working one.
    nonisolated static func level(of buffer: AVAudioPCMBuffer) -> CGFloat {
        guard let channel = buffer.floatChannelData?[0] else { return 0 }

        let count = Int(buffer.frameLength)
        guard count > 0 else { return 0 }

        var sum: Float = 0
        for index in 0..<count {
            let sample = channel[index]
            sum += sample * sample
        }

        let rms = sqrt(sum / Float(count))
        return CGFloat(max(0, min(1, (rms - 0.004) / 0.12)))
    }
}

enum VoiceDictationError: LocalizedError {
    case denied(String)
    case unavailable(String)

    var errorDescription: String? {
        switch self {
        case .denied(let message), .unavailable(let message):
            return message
        }
    }
}

/// The voice's level as five bars. It moves with what the microphone hears,
/// so a silent room is not taken for a closed microphone.
struct VoiceWaveform: View {
    let level: CGFloat

    /// Middle bars taller than the outer ones, as a voice looks on a meter.
    private let weights: [CGFloat] = [0.45, 0.78, 1, 0.7, 0.5]

    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(weights.indices, id: \.self) { index in
                Capsule()
                    .fill(OCTheme.accent)
                    .frame(width: 2, height: height(for: weights[index]))
            }
        }
        .frame(width: 18, height: 14)
        .animation(.easeOut(duration: 0.12), value: level)
        .accessibilityHidden(true)
    }

    private func height(for weight: CGFloat) -> CGFloat {
        let base: CGFloat = 3
        let top: CGFloat = 13
        return base + (top - base) * max(0.1, min(1, level * weight))
    }
}
