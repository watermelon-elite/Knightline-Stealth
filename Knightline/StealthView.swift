import SwiftUI

struct StealthSetup: View {
    let study: Study
    let start: (StealthMode.Settings) -> Void
    @State private var settings = StealthMode.Settings()

    var body: some View {
        SheetPanel(title: "Stealth Mode") {
            HStack(spacing: 12) {
                PieceMark(piece: Piece(side: study.playerSide, kind: .king))
                    .frame(width: 46, height: 46)
                    .background(Studio.darkSquare, in: .rect(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Playing as \(study.playerSide.name)").font(.headline)
                    Text(firstTurn).font(.subheadline).foregroundStyle(Studio.muted)
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                Toggle(isOn: $settings.voice) { Label("Voice input", systemImage: "mic") }
                Text(settings.voice
                     ? "Describe their reply in English, like “Your king pawn’s in the center.” If two moves fit, add a detail like “the bigger jump forward.”"
                     : "Tap or drag their reply on the board. The microphone stays off.")
                    .font(.subheadline).foregroundStyle(Studio.muted)
                Divider().overlay(Studio.line)
                Toggle(isOn: $settings.headphones) { Label("Headphone audio", systemImage: "headphones") }
                Text(settings.headphones
                     ? "Check your wired or Bluetooth output. Audio pauses if it disconnects."
                     : "Moves and choices appear on screen only.")
                    .font(.subheadline).foregroundStyle(Studio.muted)
                if settings.voice && settings.headphones {
                    Toggle("Read short choices aloud", isOn: $settings.spokenChoices)
                        .font(.subheadline)
                }
            }
            .modifier(Surface())
            if let issue = study.position.issue {
                Text(issue).foregroundStyle(Studio.amber)
            } else {
                Text(settings.voice
                     ? "Speech stays on this device. First use may need a download. The screen stays awake until you pause or stop."
                     : "The screen stays awake until you pause or stop.")
                    .font(.footnote).foregroundStyle(Studio.muted).fixedSize(horizontal: false, vertical: true)
            }
            Button {
                start(settings)
            } label: {
                Label(settings.voice ? "Start listening" : "Start session",
                      systemImage: settings.voice ? "waveform" : "hand.tap")
            }
            .buttonStyle(FilledButton())
            .disabled(study.position.issue != nil)
        }
    }

    private var firstTurn: String {
        let opening = !study.isScan && !study.canUndo && study.position.board == Position.initial.board
        let turn = opening ? Side.white : study.position.turn
        return turn == study.playerSide ? "Play the suggested move first." : "Start with \(turn.name)’s move."
    }
}

struct StealthSessionView: View {
    let mode: StealthMode
    let study: Study
    @State private var selection: Square?
    @State private var compact = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(compact ? "Knightline" : "Stealth Mode")
                    .font(.system(.title2, design: .serif, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if mode.settings.voice && mode.settings.headphones && mode.phase != .paused {
                    Button {
                        compact.toggle()
                    } label: {
                        Image(systemName: compact ? "eye" : "eye.slash").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(compact ? "Show board" : "Hide board and moves")
                }
                Button { mode.stop() } label: {
                    Label(mode.phase == .completed ? "Done" : "Stop",
                          systemImage: mode.phase == .completed ? "checkmark" : "stop.fill")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12).frame(minHeight: 44)
                        .background(Studio.raised, in: .rect(cornerRadius: 12))
                }
            }
            .padding(.vertical, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    sessionStatus
                    if mode.phase == .paused {
                        Button(mode.pendingOutput.map { "Use " + $0 } ?? "Resume", action: mode.resume).buttonStyle(FilledButton())
                        if mode.settings.voice || mode.settings.headphones {
                            Button("Continue with touch only", action: mode.resumeWithoutAudio)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .foregroundStyle(Studio.green)
                        }
                    } else if !compact {
                        if let instruction = mode.turn?.instruction {
                            VStack(alignment: .leading, spacing: 5) {
                                Text("Play as \(study.playerSide.name)")
                                    .font(.footnote.weight(.medium)).foregroundStyle(Studio.green)
                                Text(instruction).font(.system(.title2, design: .serif, weight: .semibold))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        if mode.phase == .completed {
                            BoardView(position: study.position, facing: study.facing, best: study.recentMoves.last?.move)
                        } else if let turn = mode.turn, !turn.endsGame {
                            choices(turn)
                            if let last = study.lastOpponentMove {
                                Text("Last reply  ·  \(last.piece.kind.name.capitalized)  \(last.move.label)")
                                    .font(.footnote).foregroundStyle(Studio.muted)
                            }
                            replyBoard(turn)
                        }
                    }
                }
                .padding(.bottom, 18)
            }
            if mode.phase == .completed {
                if mode.canUndoReply {
                    Button(action: mode.undoReply) {
                        Label(compact ? "Undo" : "Undo last move", systemImage: "arrow.uturn.backward")
                            .frame(maxWidth: .infinity, minHeight: 50)
                    }
                    .foregroundStyle(Studio.green)
                }
            } else if mode.phase != .paused {
                controls
            }
        }
        .frame(maxWidth: 500)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
        .buttonStyle(.plain)
        .foregroundStyle(Studio.ink)
        .onChange(of: study.position) { selection = nil }
        .onChange(of: mode.settings.voice) { _, voice in if !voice { compact = false } }
    }

    private var sessionStatus: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: statusIcon)
                .font(.title3)
                .foregroundStyle(mode.phase == .paused ? Studio.amber : Studio.green)
                .frame(width: 36, height: 36)
                .background(Studio.raised, in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                Text(statusTitle)
                    .font(.subheadline.weight(.semibold))
                if !compact, !mode.detail.isEmpty && mode.phase != .speaking {
                    Text(mode.detail).font(.footnote).foregroundStyle(Studio.muted)
                }
                if !mode.outputName.isEmpty && mode.phase != .paused {
                    Label(mode.outputName, systemImage: "headphones")
                        .font(.caption).foregroundStyle(Studio.muted)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .modifier(Surface(padding: 12))
    }

    private var statusTitle: String {
        guard compact else { return mode.phase.title }
        return switch mode.phase {
        case .completed: "Session ended"
        case .listening: "Listening"
        case .thinking, .interpreting: "Processing"
        default: mode.phase.title
        }
    }

    private var statusIcon: String {
        switch mode.phase {
        case .completed: "checkmark"
        case .paused: "pause.fill"
        case .waiting: "hand.tap"
        case .listening: "mic.fill"
        case .speaking: "waveform"
        default: "ellipsis"
        }
    }

    @ViewBuilder
    private func choices(_ turn: StealthTurn) -> some View {
        if mode.question != nil || mode.suggestion != nil {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(mode.suggestion == nil || mode.question != nil ? "Add a detail or tap" : "Possible reply")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Button("Clear", action: mode.clearChoice)
                        .font(.footnote.weight(.medium)).foregroundStyle(Studio.muted).frame(minHeight: 36)
                }
                if let question = mode.question, !question.options.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 106))], spacing: 8) {
                        ForEach(question.options, id: \.label) { option in
                            Button { mode.choose(option) } label: {
                                choice(option.label.capitalized)
                            }
                        }
                    }
                }
                if let move = mode.suggestion {
                    Button { mode.selectSuggestion(move) } label: {
                        choice(VoiceMove.instruction(move, in: turn.context.position, facing: study.facing) + "  " + move.label)
                    }
                } else if mode.question?.options.isEmpty == true {
                    Text("Try a different description or move the piece below.")
                        .font(.footnote).foregroundStyle(Studio.muted)
                }
            }
            .disabled(!mode.acceptsInput)
        }
    }

    private func choice(_ text: String) -> some View {
        Text(text)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Studio.green)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(Studio.raised, in: .rect(cornerRadius: 11))
    }

    private func replyBoard(_ turn: StealthTurn) -> some View {
        let position = turn.context.position
        let targets = selection.map { square in
            Set(position.legalMoves().filter { $0.from == square }.map(\.to))
        } ?? []
        return VStack(alignment: .leading, spacing: 7) {
            Text(turn.recommendation == nil ? "\(position.turn.name) to play" : "After your move  ·  \(position.turn.name) to play")
                .font(.caption.weight(.medium)).foregroundStyle(Studio.muted)
            BoardView(position: position, facing: study.facing, best: mode.suggestion ?? turn.recommendation,
                      selection: selection, uncertain: targets, onSquare: { square in
                if let from = selection, targets.contains(square) {
                    selection = nil
                    mode.enter(from: from, to: square)
                } else {
                    selection = selection != square && position[square]?.side == position.turn ? square : nil
                }
            }, onDrag: { from, to in
                selection = nil
                mode.enter(from: from, to: to)
            })
            .disabled(!mode.acceptsInput)
        }
    }

    private var controls: some View {
        HStack(spacing: 12) {
            Button(action: mode.undoReply) {
                Label("Undo", systemImage: "arrow.uturn.backward").frame(maxWidth: .infinity, minHeight: 50)
            }
            .disabled(!mode.canUndoReply)
            .opacity(mode.canUndoReply ? 1 : 0.42)
            if mode.settings.headphones {
                Button(action: mode.replay) {
                    Label("Replay", systemImage: "repeat").frame(maxWidth: .infinity, minHeight: 50)
                }
                .disabled(!mode.canReplay)
                .opacity(mode.canReplay ? 1 : 0.42)
            }
            Button(action: mode.pauseSession) {
                Label("Pause", systemImage: "pause.fill").frame(maxWidth: .infinity, minHeight: 50)
            }
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(Studio.green)
        .padding(.vertical, 4)
        .overlay(alignment: .top) { Divider().overlay(Studio.line) }
    }
}
