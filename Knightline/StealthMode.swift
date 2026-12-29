import AVFoundation
import Combine
import Observation
import UIKit

@Observable @MainActor
final class StealthMode {
    enum Phase: Equatable {
        case off, starting, thinking, speaking, listening, interpreting, waiting, paused, completed

        var title: String {
            switch self {
            case .off: "Stealth Mode"
            case .starting: "Preparing voice"
            case .thinking: "Analyzing position"
            case .speaking: "Speaking"
            case .listening: "Listening for the opponent"
            case .interpreting: "Interpreting move"
            case .waiting: "Your board"
            case .paused: "Session paused"
            case .completed: "Game complete"
            }
        }
    }

    private enum PauseReason { case background, interruption, readyToResume, manual }

    struct Settings {
        var voice = true
        var headphones = true
        var spokenChoices = true
    }

    static let audioEvents: Publishers.MergeMany<NotificationCenter.Publisher> = {
        var names: [Notification.Name] = [
            AVAudioSession.routeChangeNotification, AVAudioSession.mediaServicesWereResetNotification,
            .AVAudioEngineConfigurationChange
        ]
        if #available(iOS 27, *) {
            names += [AVAudioSession.didBecomeInactiveNotification, AVAudioSession.resumptionRecommendationNotification]
        } else {
            names += [AVAudioSession.interruptionNotification]
        }
        return .init(names.map { NotificationCenter.default.publisher(for: $0) })
    }()

    private(set) var phase = Phase.off
    private(set) var detail = ""
    var isOn: Bool { phase != .off }

    @ObservationIgnored private var audio = StealthAudio()
    @ObservationIgnored private var study: Study?
    private(set) var turn: StealthTurn?
    private(set) var suggestion: Move?
    private(set) var question: VoiceMove.Question?
    private(set) var settings = Settings()
    private(set) var outputName = ""
    private(set) var pendingOutput: String?
    @ObservationIgnored private var pendingIDs: [String] = []
    var acceptsInput: Bool { turn != nil && (phase == .listening || phase == .waiting || phase == .speaking || phase == .interpreting) }
    var canUndoReply: Bool {
        if phase == .completed, turn?.completion != nil { return study?.canUndo == true }
        return study?.lastOpponentMove != nil
    }
    var canReplay: Bool {
        guard acceptsInput, settings.headphones else { return false }
        if let question, settings.voice, settings.spokenChoices, !question.options.isEmpty { return true }
        return turn?.instruction != nil
    }

    @ObservationIgnored private var position: Position?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var settle: Task<Void, Never>?
    @ObservationIgnored private var rollover: Task<Void, Never>?
    @ObservationIgnored private var latestTranscript: StealthAudio.Transcript?
    @ObservationIgnored private var captureStarted = ContinuousClock.now
    @ObservationIgnored private var shortFailures = 0
    @ObservationIgnored private var prepared = false
    @ObservationIgnored private var foreground = true
    @ObservationIgnored private var pauseReason: PauseReason?
    @ObservationIgnored private var cueDelivered = false
    @ObservationIgnored private var previousIdleSetting: Bool?
    @ObservationIgnored private var outputIDs: [String] = []
    @ObservationIgnored private var routePorts: [String] = []

    func start(with study: Study, settings: Settings) {
        stop()
        self.settings = settings
        self.study = study
        prepareAndActivate()
    }

    func stop(message: String = "") {
        phase = .off
        detail = message
        releaseAudio()
        outputName = ""
        outputIDs = []
        pendingIDs = []
        pendingOutput = nil
        study = nil
        position = nil
        turn = nil
        suggestion = nil
        question = nil
        pauseReason = nil
        cueDelivered = false
    }

    func resume() {
        guard phase == .paused, foreground else { return }
        if pendingOutput != nil {
            outputIDs = pendingIDs
            pendingOutput = nil
            pendingIDs = []
        }
        prepareAndActivate()
    }

    func setForeground(_ foreground: Bool) {
        self.foreground = foreground
        guard phase != .completed else { return }
        if foreground, pauseReason == .background || pauseReason == .readyToResume {
            resume()
        } else if !foreground, isOn, phase != .paused {
            pause("Return to the board to resume Stealth Mode.", reason: .background)
        }
    }

    func sync() {
        guard let study, phase != .off, phase != .paused, phase != .starting, phase != .completed else { return }
        if study.position != position {
            cancelWork()
            audio.stopListening()
            audio.stopSpeaking()
            position = study.position
            turn = nil
            suggestion = nil
            question = nil
            cueDelivered = false
            phase = .thinking
            detail = ""
        }

        guard phase == .thinking, turn == nil else { return }
        if let issue = study.position.issue {
            pause(issue)
            return
        }
        if study.failed {
            pause("Analysis couldn’t finish. Adjust the board, then resume.")
            return
        }
        guard let analysis = study.analysis else { return }
        if let result = analysis.result {
            speak(ending(result), result: result)
            return
        }
        let recommendation = study.position.turn == study.playerSide ? analysis.best : nil
        turn = StealthTurn(position: study.position, recommendation: recommendation, recentMoves: study.recentMoves,
                           facing: study.facing)
        announceTurn()
    }

    func handleAudioEvent(_ event: Notification) {
        guard isOn, phase != .completed, settings.voice || settings.headphones else { return }
        if event.name == AVAudioSession.mediaServicesWereResetNotification {
            guard isOn else { return }
            pause("Audio services restarted. Tap Resume to reconnect.")
            audio = StealthAudio()
            prepared = false
        } else if event.name == AVAudioSession.routeChangeNotification {
            guard acceptsInput || phase == .thinking || phase == .speaking else { return }
            let current = AVAudioSession.sharedInstance().currentRoute
            guard routePorts != Self.ports(current) else { return }
            guard checkOutput(current) else { return }
            rememberRoute()
            recoverRoute()
        } else if event.name == .AVAudioEngineConfigurationChange {
            guard let engine = event.object as? AVAudioEngine, engine === audio.engine else { return }
            recoverRoute()
        } else if #available(iOS 27, *) {
            if let context = event.userInfo?[AVAudioSession.deactivationContextKey] as? AVAudioSession.DeactivationContext,
               context.source == .system {
                interruptionBegan()
            } else if let context = event.userInfo?[AVAudioSession.resumptionContextKey] as? AVAudioSession.ResumptionContext {
                interruptionEnded(shouldResume: context.recommendation == .shouldResume)
            }
        } else if let value = event.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: value) {
            if type == .began {
                interruptionBegan()
            } else if type == .ended {
                let options = AVAudioSession.InterruptionOptions(
                    rawValue: event.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
                interruptionEnded(shouldResume: options.contains(.shouldResume))
            }
        }
    }

    private func prepareAndActivate() {
        phase = .starting
        detail = settings.voice ? "First use may download Apple’s on-device speech model." : ""
        pauseReason = nil
        shortFailures = 0
        work = Task { [weak self] in
            guard let self, !Task.isCancelled, phase == .starting else { return }
            do {
                if settings.voice && !prepared {
                    try await audio.prepare()
                    try Task.checkCancellation()
                    prepared = true
                }
                try Task.checkCancellation()
                if settings.voice || settings.headphones {
                    try audio.activate(voice: settings.voice)
                    guard checkOutput(AVAudioSession.sharedInstance().currentRoute, starting: true) else { return }
                    rememberRoute()
                }
                previousIdleSetting = UIApplication.shared.isIdleTimerDisabled
                UIApplication.shared.isIdleTimerDisabled = true
                study?.prepareVoiceOpening()
                phase = .thinking
                detail = ""
                if let study, let turn, turn.position == study.position {
                    resumeTurn()
                } else {
                    position = nil
                    sync()
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                pause(error is StealthAudio.Failure ? error.localizedDescription :
                    "Couldn’t prepare voice audio. Check your connection and tap Resume.")
            }
        }
    }

    private func resumeTurn() {
        // Hearing the same instruction after a call or a change of microphone
        // can sound like a new move. Replay only cues interrupted mid-delivery.
        if cueDelivered { listen() }
        else { announceTurn() }
    }

    private func announceTurn(replay: Bool = false) {
        guard let turn else { return }
        if let question, !question.options.isEmpty, settings.voice && settings.spokenChoices {
            speak(question.prompt)
        } else if !replay && (suggestion != nil || question != nil) {
            listen()
        } else if let result = turn.completion, let instruction = turn.instruction {
            speak(instruction + " " + ending(result), result: result)
        } else if let instruction = turn.instruction {
            speak(instruction)
        } else {
            listen()
        }
    }

    private func ending(_ result: GameResult) -> String {
        switch result {
        case .checkmate: "Checkmate."
        case .stalemate: "Stalemate."
        case .insufficientMaterial: "Draw by insufficient material."
        case .moveLimit: "Draw by the seventy-five move rule."
        }
    }

    private func completeGame(_ result: GameResult) {
        guard let study, study.position == position else { sync(); return }
        // Only the player's final recommendation is provisional. A winning
        // opponent reply (or terminal scan) has already reached the board.
        if let turn, !turn.finish(in: study) {
            pause("The position changed. Review the board before resuming.")
            return
        }
        phase = .completed
        detail = ending(result)
        outputName = ""
        releaseAudio()
    }

    private func speak(_ message: String, result: GameResult? = nil) {
        guard settings.headphones else {
            if let result { completeGame(result) }
            else { listen() }
            return
        }
        cueDelivered = false
        guard checkOutput(AVAudioSession.sharedInstance().currentRoute) else { return }
        cancelWork()
        phase = .speaking
        detail = message
        audio.speak(message) { [weak self] delivered in
            guard let self, phase == .speaking else { return }
            guard delivered, foreground else {
                pause("Audio was interrupted. Resume to hear the move again.")
                return
            }
            guard checkOutput(AVAudioSession.sharedInstance().currentRoute) else { return }
            if let result {
                completeGame(result)
            } else {
                cueDelivered = true
                work = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(170))
                    guard !Task.isCancelled else { return }
                    self?.listen()
                }
            }
        }
    }

    private func listen() {
        guard let turn else { return }
        cancelWork()
        cueDelivered = true
        if !settings.voice {
            audio.resetCaptureEngine()
            phase = .waiting
            detail = "Enter their reply on the board."
            return
        }
        phase = .listening
        detail = "Connecting the microphone…"
        captureStarted = .now
        work = Task { [weak self] in
            guard let self, !Task.isCancelled, phase == .listening else { return }
            do {
                let hints = (question?.options.map(\.label) ?? []) + VoiceMove.hints(for: turn.context.position)
                try await audio.listen(hints: hints) { [weak self] event in
                    self?.receive(event)
                }
                guard !Task.isCancelled, phase == .listening else { return }
                detail = "Describe their move or enter it below."
                if audio.usesLegacyRecognition {
                    rollover = Task { [weak self] in
                        try? await Task.sleep(for: .seconds(45))
                        guard let self, !Task.isCancelled else { return }
                        if latestTranscript == nil { listen() }
                        else if latestTranscript?.final == false { finishLegacyWindow() }
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                pause(error is StealthAudio.Failure ? error.localizedDescription : "Couldn’t start the microphone. Tap Resume to reconnect.")
            }
        }
    }

    private func receive(_ event: StealthAudio.Recognition) {
        guard phase == .listening else { return }
        switch event {
        case .transcript(let transcript):
            guard transcript != latestTranscript else { return }
            latestTranscript = transcript
            shortFailures = 0
            settle?.cancel()
            // Volatile text can still be replaced. Keep capture running until a final
            // result or the recognition window ends, even after a long pause.
            guard transcript.final else {
                if audio.usesLegacyRecognition {
                    settle = Task { [weak self] in
                        try? await Task.sleep(for: .milliseconds(1_150))
                        guard !Task.isCancelled else { return }
                        self?.finishLegacyWindow()
                    }
                }
                return
            }
            settle = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(360))
                guard !Task.isCancelled, let self else { return }
                process(transcript)
            }
        case .ended:
            guard latestTranscript?.final != true else { return }
            shortFailures = captureStarted.duration(to: .now) < .seconds(3) ? shortFailures + 1 : 0
            if shortFailures >= 3 {
                pause("Speech recognition stopped. Tap Resume to reconnect.")
            } else {
                listen()
            }
        }
    }

    private func finishLegacyWindow() {
        audio.finishLegacyInput()
        rollover?.cancel()
        rollover = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, !Task.isCancelled, latestTranscript?.final != true else { return }
            listen()
        }
    }

    private func process(_ transcript: StealthAudio.Transcript) {
        guard let study, let turn, phase == .listening, turn.position == study.position else { return }
        let action = turn.action(text: transcript.text, alternatives: transcript.alternatives,
                                 final: transcript.final, question: question)
        switch action {
        case .stop: stop()
        case .replay: replay()
        case .clear: clearChoice()
        case .undo:
            if suggestion != nil { clearChoice() }
            else if canUndoReply { undoReply() }
            else { listen() }
        case .correct:
            study.correctReply(transcript.text, alternatives: transcript.alternatives)
            if study.position == turn.position { listen() } else { sync() }
        case .played: finishRecommendation()
        case .resolve(let result): handle(result, transcript: transcript.text, turn: turn)
        case .wait: listen()
        }
    }

    func replay() {
        guard acceptsInput else { return }
        if canReplay { announceTurn(replay: true) }
        else { listen() }
    }

    func clearChoice() {
        guard acceptsInput else { return }
        question = nil
        suggestion = nil
        audio.stopSpeaking()
        listen()
    }

    func choose(_ option: VoiceMove.Option) {
        guard acceptsInput, let turn, question?.options.contains(option) == true else { return }
        handle(VoiceMove.choose(option, in: turn.context), turn: turn)
    }

    func selectSuggestion(_ move: Move) {
        guard acceptsInput, suggestion == move, let turn else { return }
        handle(.move(move), turn: turn)
    }

    func enter(from: Square, to: Square) {
        guard acceptsInput, let turn else { return }
        let result = turn.boardInput(from: from, to: to)
        guard result != .unrelated else { return }
        handle(result, turn: turn)
    }

    private func finishRecommendation() {
        guard acceptsInput, let turn, let move = turn.recommendation else { return }
        apply(recommendation: move, reply: nil, to: turn.position)
    }

    func undoReply() {
        guard canUndoReply, phase != .paused, phase != .starting else { return }
        study?.undo()
        if phase == .completed {
            // Returning to analysis avoids an automatic replay of the same
            // terminal recommendation after the user intentionally undid it.
            stop()
            return
        }
        sync()
    }

    func pauseSession() {
        guard phase != .completed else { return }
        pause("Tap Resume when you’re ready.")
    }

    func resumeWithoutAudio() {
        guard phase == .paused else { return }
        settings.headphones = false
        settings.voice = false
        outputName = ""
        resume()
    }

    private func handle(_ result: VoiceMove.Resolution, transcript: String = "", turn: StealthTurn) {
        guard study?.position == turn.position else { sync(); return }
        switch result {
        case .move(let move):
            apply(recommendation: turn.recommendation, reply: move, to: turn.position)
        case .suggest(let move):
            suggestion = move
            if question?.moves.contains(move) != true { question = nil }
            listen()
        case .clarify(let next):
            offer(next)
        case .interpret(let candidates):
            interpret(transcript, candidates: candidates, turn: turn)
        case .unrelated: listen()
        }
    }

    // A model's guess is only a tappable preview. Keep the legal choices
    // available for natural follow-up speech regardless of model availability.
    private func offer(_ next: VoiceMove.Question, preview: Move? = nil) {
        let unchanged = question == next
        question = next.options.isEmpty && preview != nil ? nil : next
        suggestion = preview
        if unchanged || next.options.isEmpty { listen() }
        else { announceTurn() }
    }

    private func interpret(_ text: String, candidates: [Move], turn: StealthTurn) {
        suggestion = nil
        let followUp = VoiceMove.clarify(candidates, in: turn.context)
        guard #available(iOS 26, *), VoiceMoveInterpreter.isAvailable, !candidates.isEmpty else {
            offer(followUp)
            return
        }
        cancelWork()
        audio.stopListening()
        phase = .interpreting
        detail = ""
        settle = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard let self, !Task.isCancelled, phase == .interpreting, study?.position == turn.position else { return }
            offer(followUp)
        }
        work = Task { [weak self] in
            let move = await VoiceMoveInterpreter.propose(text, from: candidates, in: turn.context)
            guard let self, !Task.isCancelled, phase == .interpreting, study?.position == turn.position else { return }
            offer(followUp, preview: move)
        }
    }

    private func apply(recommendation: Move?, reply: Move?, to snapshot: Position) {
        guard study?.playVoiceLine(from: snapshot, recommendation: recommendation, reply: reply) == true else {
            sync()
            return
        }
        sync()
    }

    private func recoverRoute() {
        guard acceptsInput || phase == .thinking || phase == .speaking else { return }
        cancelWork()
        audio.resetCaptureEngine()
        audio.stopSpeaking()
        phase = .thinking
        detail = "Reconnecting audio…"
        work = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(380))
            guard !Task.isCancelled, let self else { return }
            if turn != nil { resumeTurn() }
            else { sync() }
        }
    }

    private func interruptionBegan() {
        guard acceptsInput || phase == .thinking || phase == .speaking else { return }
        pause("Another app interrupted the audio.", reason: .interruption)
    }

    private func interruptionEnded(shouldResume: Bool) {
        guard pauseReason == .interruption else { return }
        pauseReason = shouldResume ? .readyToResume : .manual
        detail = "Tap Resume to reconnect voice audio."
        if shouldResume, foreground { resume() }
    }

    private func pause(_ message: String, reason: PauseReason = .manual) {
        phase = .paused
        detail = message
        pauseReason = reason
        releaseAudio()
    }

    private func releaseAudio() {
        cancelWork()
        audio.deactivate()
        if let previousIdleSetting {
            UIApplication.shared.isIdleTimerDisabled = previousIdleSetting
            self.previousIdleSetting = nil
        }
    }

    private func cancelWork() {
        work?.cancel()
        work = nil
        settle?.cancel()
        settle = nil
        rollover?.cancel()
        rollover = nil
        latestTranscript = nil
    }

    private func rememberRoute() {
        let route = AVAudioSession.sharedInstance().currentRoute
        routePorts = Self.ports(route)
        outputIDs = route.outputs.map(\.uid)
        outputName = settings.headphones ? route.outputs.map(\.portName).joined(separator: ", ") : ""
    }

    private static func ports(_ route: AVAudioSessionRouteDescription) -> [String] {
        (route.inputs + route.outputs).map(\.uid)
    }

    private func checkOutput(_ route: AVAudioSessionRouteDescription, starting: Bool = false) -> Bool {
        guard settings.headphones else { return true }
        let supported: Set<AVAudioSession.Port> = [.headphones, .bluetoothHFP, .bluetoothA2DP, .bluetoothLE]
        guard !route.outputs.isEmpty, route.outputs.allSatisfy({ supported.contains($0.portType) }),
              starting || outputIDs == route.outputs.map(\.uid) else {
            outputName = ""
            pause("Audio output changed or unavailable. Connect headphones and resume, or continue with touch only.")
            return false
        }
        // A Bluetooth profile can also be a speaker or a car. Require one
        // deliberate selection of the named route before sending any speech.
        let ids = route.outputs.map(\.uid)
        if starting, ids != outputIDs, !outputIDs.isEmpty || route.outputs.contains(where: { $0.portType != .headphones }) {
            pendingIDs = ids
            pendingOutput = route.outputs.map(\.portName).joined(separator: ", ")
            pause("Check that this is your headset before playing audio.")
            return false
        }
        return true
    }
}
