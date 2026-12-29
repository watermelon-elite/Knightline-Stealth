import SwiftUI

@Observable @MainActor
final class Study {
    private struct Snapshot {
        let position: Position
        let uncertain: Set<Square>
        let recentMoves: [PlayedMove]
    }

    private(set) var position: Position
    private(set) var recentMoves: [PlayedMove] = []
    private(set) var analysis: Analysis?
    private(set) var uncertain: Set<Square>
    private(set) var failed = false
    private var history: [Snapshot] = []
    var facing: Side
    var selection: Square?
    let isScan: Bool
    let playerSide: Side

    init(position: Position, side: Side, uncertain: Set<Square> = [], isScan: Bool = false) {
        var start = position
        start.setTurn(side)
        self.position = start
        self.facing = side
        self.uncertain = uncertain
        self.isScan = isScan
        self.playerSide = side
    }

    var canUndo: Bool { !history.isEmpty }

    var lastOpponentMove: PlayedMove? {
        guard let last = recentMoves.last, last.piece.side == playerSide.other,
              let prior = history.last, prior.position.after(last.move) == position,
              prior.position != position else { return nil }
        return last
    }

    func correctReply(_ text: String, alternatives: [String]) {
        guard let last = lastOpponentMove, let prior = history.last else { return }
        let context = VoiceMove.Context(position: prior.position, recentMoves: prior.recentMoves, facing: facing)
        guard let replacement = StealthTurn.correction(text, previous: last, in: context),
              !alternatives.compactMap({ StealthTurn.correction($0, previous: last, in: context) })
                .contains(where: { $0 != replacement }) else { return }
        undo()
        play(replacement)
    }

    func tap(_ square: Square) {
        if let source = selection, source != square, position[source] != nil {
            reposition(from: source, to: square)
        } else {
            selection = selection == square ? nil : square
        }
    }

    func reposition(from: Square, to: Square) {
        var next = position
        next.reposition(from: from, to: to)
        update(next, reviewed: [from, to])
    }

    func place(_ piece: Piece?, at square: Square) {
        var next = position
        next.place(piece, at: square)
        update(next, reviewed: [square])
    }

    func setTurn(_ side: Side) {
        var next = position
        next.setTurn(side)
        update(next)
    }

    func setCastling(_ enabled: Bool, for side: Side, short: Bool) {
        var next = position
        next.setCastling(enabled, for: side, short: short)
        update(next)
    }

    func setEnPassant(_ target: Square?) {
        var next = position
        next.setEnPassant(target)
        update(next)
    }

    func playBest() {
        guard let best = analysis?.best else { return }
        play(best)
    }

    func prepareVoiceOpening() {
        guard !isScan, history.isEmpty, position.board == Position.initial.board, position.turn == .black else { return }
        position.setTurn(.white)
        analysis = nil
        failed = false
    }

    func playVoiceLine(from snapshot: Position, recommendation: Move?, reply: Move?) -> Bool {
        guard position == snapshot, snapshot.issue == nil else { return false }
        if let recommendation {
            guard snapshot.turn == playerSide, snapshot.legalMoves().contains(recommendation) else { return false }
        }
        let afterRecommendation = recommendation.map { snapshot.after($0) } ?? snapshot
        if let reply {
            guard afterRecommendation.turn == playerSide.other, afterRecommendation.legalMoves().contains(reply) else {
                return false
            }
        }
        if let recommendation { play(recommendation) }
        if let reply { play(reply) }
        return recommendation != nil || reply != nil
    }

    func undo() {
        guard let snapshot = history.popLast() else { return }
        if position != snapshot.position {
            analysis = nil
            failed = false
        }
        position = snapshot.position
        uncertain = snapshot.uncertain
        recentMoves = snapshot.recentMoves
        selection = nil
    }

    func rotateScan() {
        func rotated(_ square: Square) -> Square {
            Square(square.file * 8 + (7 - square.row))
        }
        var rotatedBoard = Position.empty.board
        for index in 0..<64 {
            rotatedBoard[rotated(Square(index)).index] = position.board[index]
        }
        let rotatedFlags = Set(uncertain.map(rotated))
        update(Position(board: rotatedBoard, turn: position.turn), keeping: rotatedFlags)
    }

    func clearFlags() { update(position, keeping: []) }

    private func play(_ move: Move) {
        update(position.after(move), reviewed: [move.from, move.to], played: PlayedMove(move, in: position))
    }

    private func update(
        _ next: Position, reviewed: Set<Square> = [], keeping: Set<Square>? = nil, played: PlayedMove? = nil
    ) {
        let remaining = keeping ?? uncertain.subtracting(reviewed)
        guard next != position || remaining != uncertain else { return }
        history.append(Snapshot(position: position, uncertain: uncertain, recentMoves: recentMoves))
        if history.count > 75 { history.removeFirst() }
        if next != position {
            analysis = nil
            failed = false
            if let played {
                recentMoves = Array(recentMoves.suffix(3)) + [played]
            } else {
                recentMoves = []
            }
        }
        position = next
        uncertain = remaining
        selection = nil
    }

    func refresh(_ snapshot: Position) async {
        guard position == snapshot, !Task.isCancelled else { return }
        guard snapshot.issue == nil else { return }
        let search = Task.detached(priority: .userInitiated) {
            try await Task.sleep(for: .milliseconds(115))
            return try ChessEngine.analyze(snapshot)
        }
        do {
            let result = try await withTaskCancellationHandler {
                try await search.value
            } onCancel: {
                search.cancel()
            }
            guard position == snapshot && !Task.isCancelled else { return }
            analysis = result
        } catch is CancellationError {
            return
        } catch {
            guard position == snapshot && !Task.isCancelled else { return }
            failed = true
        }
    }
}

struct StudyView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Bindable var study: Study
    @State private var squareToEdit: Square?
    @State private var showOptions = false
    @State private var confirmStealth = false
    @State private var stealth = StealthMode()

    init(study: Study, startInStealth: Bool = false) {
        self.study = study
        _confirmStealth = State(initialValue: startInStealth)
    }

    var body: some View {
        let position = study.position
        Group {
            if stealth.isOn {
                StealthSessionView(mode: stealth, study: study)
            } else {
                analysisBoard
            }
        }
        .background(Studio.canvas.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $confirmStealth) {
            StealthSetup(study: study) { settings in
                confirmStealth = false
                stealth.start(with: study, settings: settings)
            }
        }
        .sheet(isPresented: $showOptions) { positionOptions }
        .sheet(item: Binding(get: { squareToEdit.map(SquareItem.init) }, set: { squareToEdit = $0?.square })) { item in
            piecePicker(for: item.square)
        }
        .task(id: position) { await study.refresh(position) }
        .onChange(of: position) { stealth.sync() }
        .onChange(of: study.analysis) { stealth.sync() }
        .onChange(of: study.failed) { stealth.sync() }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase != .inactive { stealth.setForeground(phase == .active) }
        }
        .onReceive(StealthMode.audioEvents.receive(on: RunLoop.main)) { stealth.handleAudioEvent($0) }
        .onDisappear { stealth.stop() }
    }

    private var analysisBoard: some View {
        let position = study.position
        return ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                header
                if !stealth.detail.isEmpty { status(stealth.detail, detail: nil, icon: "flag", color: Studio.green) }
                odds
                controls
                BoardView(position: position, facing: study.facing, best: study.analysis?.best,
                          selection: study.selection, uncertain: study.uncertain, onSquare: study.tap,
                          onDrag: study.reposition, onEdit: { squareToEdit = $0 })
                    .shadow(color: .black.opacity(0.22), radius: 15, x: 0, y: 7)
                suggestion
                if !study.uncertain.isEmpty {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "viewfinder").foregroundStyle(Studio.amber)
                        Text("Review the \(study.uncertain.count) marked squares from your scan.")
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button("Clear marks", action: study.clearFlags).foregroundStyle(Studio.green)
                    }
                    .font(.footnote)
                    .foregroundStyle(Studio.muted)
                }
                Text("Tap two squares or drag a piece to reposition it. Select a square, then tap Edit to add, replace, or remove a piece.")
                    .font(.footnote)
                    .foregroundStyle(Studio.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 520)
            .padding(.horizontal, 20)
            .padding(.top, 9)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let move = study.analysis?.best {
                Button(action: study.playBest) {
                    Label("Play move", systemImage: "play.fill")
                }
                .buttonStyle(FilledButton())
                .accessibilityHint("Plays the suggested move: \(move.label)")
                .frame(maxWidth: 520)
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity)
                .background(Studio.canvas)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 11) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 42, height: 42)
                    .background(Studio.raised, in: .rect(cornerRadius: 12))
            }
            .accessibilityLabel("Back")
            Text("Analysis")
                .font(.system(size: 28, weight: .semibold, design: .serif))
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button { confirmStealth = true } label: {
                Image(systemName: "headphones")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .foregroundStyle(Studio.green)
                    .background(Studio.raised, in: .rect(cornerRadius: 12))
            }
            .accessibilityLabel("Set up Stealth Mode")
            Menu {
                Button("Flip board", systemImage: "arrow.up.arrow.down") { study.facing = study.facing.other }
                if study.isScan {
                    Button("Rotate scanned pieces 90°", systemImage: "rotate.right") { study.rotateScan() }
                }
                Button("Position settings", systemImage: "slider.horizontal.3") { showOptions = true }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 42, height: 42)
                    .background(Studio.raised, in: .rect(cornerRadius: 12))
            }
            .accessibilityLabel("Board options")
        }
        .foregroundStyle(Studio.ink)
        .buttonStyle(.plain)
    }

    private var odds: some View {
        let estimate = study.analysis?.odds
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Estimated outcomes")
                    .font(.system(.caption, design: .monospaced, weight: .semibold))
                    .foregroundStyle(Studio.muted)
                Spacer()
                if let depth = study.analysis?.depth, depth > 0 {
                    Text("Depth \(depth)")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(Studio.muted)
                        .accessibilityLabel("Search depth \(depth)")
                }
            }
            HStack(spacing: 5) {
                oddsLabel("White win", estimate?.white, dot: Studio.ink)
                Spacer(minLength: 3)
                oddsLabel("Draw", estimate?.draw, dot: Studio.muted)
                Spacer(minLength: 3)
                oddsLabel("Black win", estimate?.black, dot: Studio.darkSquare)
            }
            GeometryReader { geometry in
                if let estimate {
                    HStack(spacing: 0) {
                        Studio.ink.frame(width: geometry.size.width * CGFloat(estimate.white) / 100)
                        Studio.muted.opacity(0.70).frame(width: geometry.size.width * CGFloat(estimate.draw) / 100)
                        Studio.darkSquare.frame(width: geometry.size.width * CGFloat(estimate.black) / 100)
                    }
                } else {
                    Studio.line
                }
            }
            .frame(height: 6)
            .clipShape(Capsule())
            .accessibilityHidden(true)
        }
        .modifier(Surface(padding: 12))
    }

    private func oddsLabel(_ title: String, _ value: Int?, dot: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Label {
                Text(title).lineLimit(1)
            } icon: {
                Circle().fill(dot).frame(width: 6, height: 6)
            }
            .font(.caption2)
            .foregroundStyle(Studio.muted)
            Text(value.map { "\($0)%" } ?? "—")
                .font(.system(.title3, design: .monospaced, weight: .semibold))
                .foregroundStyle(Studio.ink)
        }
        .accessibilityElement(children: .combine)
    }

    private var controls: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(Side.allCases) { side in
                    Button { study.setTurn(side) } label: {
                        if side == study.position.turn { Label(side.name, systemImage: "checkmark") }
                        else { Text(side.name) }
                    }
                }
            } label: {
                HStack(spacing: 7) {
                    Circle().fill(study.position.turn == .white ? Studio.ink : Studio.darkSquare)
                        .frame(width: 8, height: 8)
                    Text("\(study.position.turn.name) to move")
                    Image(systemName: "chevron.down").font(.caption2)
                }
                .padding(.horizontal, 10)
                .frame(minHeight: 38)
                .background(Studio.raised, in: .rect(cornerRadius: 9))
            }
            Spacer(minLength: 0)
            Button {
                if let selected = study.selection { squareToEdit = selected }
            } label: {
                Label("Edit", systemImage: "pencil").padding(.horizontal, 8).frame(minHeight: 38)
            }
            .disabled(study.selection == nil)
            .opacity(study.selection == nil ? 0.52 : 1)
            Button(action: study.undo) {
                Image(systemName: "arrow.uturn.backward").frame(width: 39, height: 38)
            }
            .disabled(!study.canUndo)
            .opacity(study.canUndo ? 1 : 0.52)
            .accessibilityLabel("Undo board change")
        }
        .font(.system(.subheadline, weight: .semibold))
        .foregroundStyle(Studio.ink)
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var suggestion: some View {
        if let issue = study.position.issue {
            status("Fix the position", detail: issue, icon: "exclamationmark.circle", color: Studio.amber)
        } else if let analysis = study.analysis {
            VStack(alignment: .leading, spacing: 9) {
                if let move = analysis.best {
                    HStack(spacing: 11) {
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(Studio.amber)
                            .frame(width: 36, height: 38)
                            .background(Studio.amber.opacity(0.12), in: .rect(cornerRadius: 9))
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Best for \(study.position.turn.name)")
                                .font(.caption)
                                .foregroundStyle(Studio.muted)
                            Text(move.label)
                                .font(.system(.body, design: .monospaced, weight: .semibold))
                                .foregroundStyle(Studio.ink)
                        }
                        Spacer(minLength: 4)
                    }
                    .modifier(Surface(padding: 11))
                }
                if let mate = analysis.mate {
                    status("\(mate.winner.name) has mate in \(mate.moves)", detail: nil, icon: "flag.checkered", color: Studio.amber)
                }
                if let result = analysis.result {
                    switch result {
                    case .checkmate(let winner): status("\(winner.name) wins by checkmate", detail: nil, icon: "flag.checkered", color: Studio.amber)
                    case .stalemate: status("Draw by stalemate", detail: nil, icon: "equal.circle", color: Studio.muted)
                    case .insufficientMaterial: status("Draw by insufficient material", detail: nil, icon: "equal.circle", color: Studio.muted)
                    case .moveLimit: status("Draw by the 75-move rule", detail: nil, icon: "equal.circle", color: Studio.muted)
                    }
                }
            }
        } else if study.failed {
            status("Analysis couldn’t finish", detail: "Edit the board to try again.", icon: "exclamationmark.circle", color: Studio.amber)
        } else {
            HStack(spacing: 10) {
                ProgressView().tint(Studio.green)
                Text("Analyzing position…").font(.subheadline).foregroundStyle(Studio.muted)
            }
            .frame(minHeight: 36)
            .modifier(Surface(padding: 11))
        }
    }

    private func status(_ title: String, detail: String?, icon: String, color: Color) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: icon).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(.subheadline, weight: .semibold)).foregroundStyle(Studio.ink)
                if let detail { Text(detail).font(.footnote).foregroundStyle(Studio.muted) }
            }
        }
        .modifier(Surface(padding: 12))
    }

    private struct SquareItem: Identifiable {
        let square: Square
        var id: Square { square }
    }

    private func piecePicker(for square: Square) -> some View {
        SheetPanel(title: "Edit \(square.name)") {
            ForEach(Side.allCases) { side in
                Text(side.name)
                    .font(.subheadline.bold())
                    .foregroundStyle(Studio.muted)
                HStack(spacing: 5) {
                    ForEach(PieceKind.allCases) { kind in
                        let piece = Piece(side: side, kind: kind)
                        Button {
                            study.place(piece, at: square)
                            squareToEdit = nil
                        } label: {
                            PieceMark(piece: piece)
                                .frame(minWidth: 32, maxWidth: 53)
                                .aspectRatio(1, contentMode: .fit)
                                .background(Studio.raised, in: .rect(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(piece.name)
                    }
                }
            }
            Button {
                study.place(nil, at: square)
                squareToEdit = nil
            } label: {
                Label("Clear square", systemImage: "eraser").frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Studio.green)
        }
        .presentationDetents([.medium, .large])
    }

    private var positionOptions: some View {
        SheetPanel(title: "Position settings") {
            Text("Set castling rights and en passant if you know the move history.")
                .font(.subheadline)
                .foregroundStyle(Studio.muted)
            ForEach(Side.allCases) { side in
                VStack(alignment: .leading, spacing: 7) {
                    Text(side.name).font(.subheadline.bold()).foregroundStyle(Studio.ink)
                    ForEach([true, false], id: \.self) { short in
                        Toggle(short ? "Castle kingside" : "Castle queenside", isOn: Binding(
                            get: { study.position.castling.contains(.right(for: side, short: short)) },
                            set: { study.setCastling($0, for: side, short: short) }
                        ))
                        .disabled(!study.position.canEnableCastling(for: side, short: short))
                    }
                }
                .modifier(Surface())
            }
            let targets = study.position.enPassantOptions
            if !targets.isEmpty {
                HStack {
                    Text("En passant").foregroundStyle(Studio.ink)
                    Spacer()
                    Menu {
                        ForEach(targets, id: \.self) { target in
                            Button {
                                study.setEnPassant(target)
                            } label: {
                                if target == study.position.enPassant { Label(target.name, systemImage: "checkmark") }
                                else { Text(target.name) }
                            }
                        }
                        if study.position.enPassant != nil {
                            Divider()
                            Button("Clear en passant") { study.setEnPassant(nil) }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(study.position.enPassant?.name ?? "Choose square")
                            Image(systemName: "chevron.up.chevron.down").font(.caption2)
                        }
                    }
                }
                .modifier(Surface())
            }
        }
    }
}

struct SheetPanel<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text(title).font(.system(.title2, design: .serif, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 36, height: 36)
                            .background(Studio.raised, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close")
                }
                content
            }
            .frame(maxWidth: 520)
            .padding(20)
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(Studio.ink)
        .tint(Studio.green)
        .background(Studio.canvas.ignoresSafeArea())
        .presentationDragIndicator(.visible)
    }
}
