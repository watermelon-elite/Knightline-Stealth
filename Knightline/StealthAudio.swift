import AVFoundation
import Speech

@MainActor
final class StealthAudio: NSObject, AVSpeechSynthesizerDelegate {
    enum Failure: LocalizedError {
        case microphonePermission, speechPermission, unavailable, inputUnavailable

        var errorDescription: String? {
            switch self {
            case .microphonePermission: "Allow microphone access for Knightline in Settings."
            case .speechPermission: "Allow Speech Recognition for Knightline in Settings."
            case .unavailable: "On-device English speech recognition is unavailable on this device."
            case .inputUnavailable: "No microphone is available. Check your audio connection."
            }
        }
    }

    struct Transcript: Equatable {
        let text: String
        let alternatives: [String]
        let final: Bool
    }

    enum Recognition {
        case transcript(Transcript)
        case ended
    }

    private let session = AVAudioSession.sharedInstance()
    private let synthesizer = AVSpeechSynthesizer()
    private let locale = Locale(identifier: "en-US")
    private var modernLocale: Locale?
    private var legacy: SFSpeechRecognizer?
    private var legacyRequest: SFSpeechAudioBufferRecognitionRequest?
    private(set) var engine: AVAudioEngine?
    private var hasTap = false
    private var analysisTask: Task<Void, Never>?
    private var cancelAnalysis: (() -> Void)?
    private var captureID = UUID()
    private var speakingID: ObjectIdentifier?
    private var didFinishSpeaking: ((Bool) -> Void)?
    private var sessionActive = false

    override init() {
        super.init()
        synthesizer.delegate = self
        synthesizer.usesApplicationAudioSession = true
    }

    var usesLegacyRecognition: Bool { legacy != nil }

    func prepare() async throws {
        try Task.checkCancellation()
        guard await AVAudioApplication.requestRecordPermission() else { throw Failure.microphonePermission }
        try Task.checkCancellation()

        if #available(iOS 26, *), SpeechTranscriber.isAvailable,
           let supportedLocale = await SpeechTranscriber.supportedLocale(equivalentTo: locale) {
            let transcriber = SpeechTranscriber(locale: supportedLocale, preset: .progressiveTranscription)
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                try await request.downloadAndInstall()
            }
            try Task.checkCancellation()
            modernLocale = supportedLocale
            return
        }

        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.supportsOnDeviceRecognition else {
            throw Failure.unavailable
        }
        let authorization = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        try Task.checkCancellation()
        guard authorization == .authorized else { throw Failure.speechPermission }
        legacy = recognizer
    }

    func activate(voice: Bool) throws {
        guard !sessionActive else { return }
        if voice {
            try session.setCategory(.playAndRecord, mode: .default, options: [.allowBluetoothHFP])
        } else {
            try session.setCategory(.playback)
        }
        try session.setActive(true)
        sessionActive = true
    }

    func deactivate() {
        resetCaptureEngine()
        stopSpeaking()
        guard sessionActive else { return }
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        sessionActive = false
    }

    func speak(_ text: String, finished: @escaping (Bool) -> Void) {
        stopListening()
        stopSpeaking()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: locale.identifier)
        utterance.rate = 0.46
        speakingID = ObjectIdentifier(utterance)
        didFinishSpeaking = finished
        synthesizer.speak(utterance)
    }

    func stopSpeaking() {
        speakingID = nil
        didFinishSpeaking = nil
        synthesizer.stopSpeaking(at: .immediate)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        completeSpeech(ObjectIdentifier(utterance), delivered: true)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        completeSpeech(ObjectIdentifier(utterance), delivered: false)
    }

    private nonisolated func completeSpeech(_ id: ObjectIdentifier, delivered: Bool) {
        Task { @MainActor in
            guard speakingID == id else { return }
            speakingID = nil
            let finished = didFinishSpeaking
            didFinishSpeaking = nil
            finished?(delivered)
        }
    }

    func listen(hints: [String], onResult: @escaping (Recognition) -> Void) async throws {
        try Task.checkCancellation()
        stopListening()
        let id = captureID
        let engine = self.engine ?? AVAudioEngine()
        self.engine = engine
        let node = engine.inputNode
        let source = node.outputFormat(forBus: 0)
        guard source.sampleRate > 0, source.channelCount > 0, session.isInputAvailable else {
            throw Failure.inputUnavailable
        }

        if #available(iOS 26, *), let modernLocale {
            try await listenWithAnalyzer(locale: modernLocale, source: source, hints: hints, id: id, onResult: onResult)
        } else if let legacy, legacy.isAvailable, legacy.supportsOnDeviceRecognition {
            let request = SFSpeechAudioBufferRecognitionRequest()
            legacyRequest = request
            request.requiresOnDeviceRecognition = true
            request.shouldReportPartialResults = true
            request.taskHint = .dictation
            request.contextualStrings = hints
            let task = legacy.recognitionTask(with: request) { [weak self] result, error in
                let transcript = result?.bestTranscription.formattedString
                let alternatives = result?.transcriptions.dropFirst().prefix(2).map(\.formattedString) ?? []
                let final = result?.isFinal == true
                let ended = final || error != nil
                Task { @MainActor in
                    guard self?.captureID == id else { return }
                    if let transcript, !transcript.isEmpty {
                        onResult(.transcript(Transcript(text: transcript, alternatives: alternatives, final: final)))
                    }
                    if ended { onResult(.ended) }
                }
            }
            cancelAnalysis = { task.cancel() }
            let input = LegacySpeechInput(request: request)
            node.installTap(onBus: 0, bufferSize: 1_024, format: nil) { @Sendable buffer, _ in
                input.append(buffer)
            }
            hasTap = true
        } else {
            throw Failure.unavailable
        }
        try checkCapture(id)
        if !engine.isRunning {
            engine.prepare()
            try engine.start()
        }
    }

    // End the input stream without cancelling the recognition task. Some legacy
    // recognizers need the end-of-audio signal to deliver a final result.
    func finishLegacyInput() {
        guard let request = legacyRequest else { return }
        if hasTap { engine?.inputNode.removeTap(onBus: 0) }
        hasTap = false
        legacyRequest = nil
        request.endAudio()
    }

    func stopListening() {
        captureID = UUID()
        legacyRequest = nil
        if hasTap { engine?.inputNode.removeTap(onBus: 0) }
        hasTap = false
        analysisTask?.cancel()
        analysisTask = nil
        cancelAnalysis?()
        cancelAnalysis = nil
    }

    func resetCaptureEngine() {
        stopListening()
        engine?.stop()
        engine = nil
    }

    private func checkCapture(_ id: UUID) throws {
        try Task.checkCancellation()
        guard captureID == id else { throw CancellationError() }
    }

    @available(iOS 26, *)
    private func listenWithAnalyzer(
        locale: Locale, source: AVAudioFormat, hints: [String], id: UUID,
        onResult: @escaping (Recognition) -> Void
    ) async throws {
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [],
                                            reportingOptions: [.volatileResults, .alternativeTranscriptions, .fastResults],
                                            attributeOptions: [])
        let analyzer = SpeechAnalyzer(modules: [transcriber], options: .init(priority: .userInitiated, modelRetention: .lingering))
        let context = AnalysisContext()
        context.contextualStrings = [.general: hints]
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber], considering: source),
              let converter = SpeechAudioConverter(from: source, to: format) else { throw Failure.inputUnavailable }
        try checkCapture(id)
        let (buffers, input) = AsyncStream.makeStream(of: AnalyzerInput.self, bufferingPolicy: .bufferingNewest(32))
        cancelAnalysis = {
            input.finish()
            Task { await analyzer.cancelAndFinishNow() }
        }
        try await analyzer.setContext(context)
        try await analyzer.prepareToAnalyze(in: format)
        try checkCapture(id)

        analysisTask = Task { [weak self] in
            var finalized = ""
            do {
                for try await result in transcriber.results {
                    guard self?.captureID == id, !Task.isCancelled else { return }
                    let segment = String(result.text.characters)
                    let prefix = finalized.isEmpty ? "" : finalized + " "
                    let transcript = prefix + segment
                    let alternatives = result.alternatives.map { String($0.characters) }
                        .filter { !$0.isEmpty && $0 != segment }.prefix(2).map { prefix + $0 }
                    if result.isFinal { finalized = transcript }
                    if !segment.isEmpty {
                        onResult(.transcript(Transcript(text: transcript, alternatives: alternatives, final: result.isFinal)))
                    }
                }
            } catch {
                // The coordinator retries a listening window that ends unexpectedly.
            }
            if self?.captureID == id, !Task.isCancelled { onResult(.ended) }
        }
        try await analyzer.start(inputSequence: buffers)
        try checkCapture(id)
        engine?.inputNode.installTap(onBus: 0, bufferSize: 1_024, format: nil) { @Sendable buffer, _ in
            if let pcm = converter.convert(buffer) { input.yield(AnalyzerInput(buffer: pcm)) }
        }
        hasTap = true
    }
}

// Audio taps invoke the converter serially. The analyzer owns each converted buffer after it is yielded.
private final class SpeechAudioConverter: @unchecked Sendable {
    private let converter: AVAudioConverter
    private let sourceFormat: AVAudioFormat
    private let format: AVAudioFormat

    init?(from source: AVAudioFormat, to format: AVAudioFormat) {
        guard let converter = AVAudioConverter(from: source, to: format) else { return nil }
        self.converter = converter
        sourceFormat = source
        self.format = format
    }

    func convert(_ source: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard source.format == sourceFormat, source.frameLength > 0 else { return nil }
        let capacity = AVAudioFrameCount(ceil(Double(source.frameLength) * format.sampleRate / sourceFormat.sampleRate)) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var pending = true
        let status = converter.convert(to: output, error: nil) { _, inputStatus in
            inputStatus.pointee = pending ? .haveData : .noDataNow
            defer { pending = false }
            return pending ? source : nil
        }
        return status != .error && output.frameLength > 0 ? output : nil
    }
}

// The request is configured before installing the tap, which is the only caller of append.
private struct LegacySpeechInput: @unchecked Sendable {
    let request: SFSpeechAudioBufferRecognitionRequest

    func append(_ buffer: AVAudioPCMBuffer) {
        request.append(buffer)
    }
}
