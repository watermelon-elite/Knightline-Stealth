import Foundation
import Observation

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

extension StealthTurn {
    /// Only the delivery path for a terminal recommendation can finish without a reply.
    @MainActor
    func finish(in study: Study) -> Bool {
        guard endsGame, let recommendation else { return false }
        return study.playVoiceLine(from: position, recommendation: recommendation, reply: nil)
    }
}
