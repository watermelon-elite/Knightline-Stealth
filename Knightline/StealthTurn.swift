import Foundation

/// The suggested move stays provisional until we can validate the whole exchange.
struct StealthTurn {
    let position: Position
    let recommendation: Move?
    let context: VoiceMove.Context
    let completion: GameResult?
    var endsGame: Bool { completion != nil }

    init(position: Position, recommendation: Move?, recentMoves: [PlayedMove], facing: Side) {
        self.position = position
        self.recommendation = recommendation
        let reply = recommendation.map { position.after($0) } ?? position
        completion = ChessEngine.result(in: reply, legalMoves: reply.legalMoves())
        let suggested = recommendation.flatMap { PlayedMove($0, in: position) }
        context = VoiceMove.Context(position: reply, recentMoves: recentMoves + (suggested.map { [$0] } ?? []),
                                    facing: facing)
    }

    var instruction: String? {
        recommendation.map { VoiceMove.instruction($0, in: position, facing: context.facing) }
    }

    func boardInput(from: Square, to: Square) -> VoiceMove.Resolution {
        guard !endsGame else { return .unrelated }
        let legal = context.position.legalMoves().filter { $0.from == from && $0.to == to }
        guard let first = legal.first else { return .unrelated }
        return legal.count == 1 ? .move(first) : .clarify(VoiceMove.clarify(legal, in: context))
    }

    enum Action: Equatable {
        case stop, replay, undo, clear, played, wait, correct
        case resolve(VoiceMove.Resolution)
    }

    func action(text: String, alternatives: [String], final: Bool, question: VoiceMove.Question?) -> Action {
        // Punctuation is lost in word tokenization. A question must never
        // turn into an instruction to undo, stop or advance the position.
        guard final, !text.contains("?") else { return .wait }
        let words = VoiceMove.words(text)
        if question == nil && Self.correctionPrefixes.contains(where: { words.starts(with: $0) }) {
            return .correct
        }
        switch words.joined(separator: " ") {
        case "repeat", "repeat that", "say it again": return .replay
        case "stop listening", "stop stealth mode": return .stop
        case "undo that", "undo last move", "take that back": return question == nil ? .undo : .clear
        case "scratch that", "start over", "that's wrong": return .clear
        case "played", "i played it", "i made the move": return recommendation == nil ? .wait : .played
        case "yes", "yeah", "correct", "no", "okay": return .wait
        default:
            guard !endsGame else { return .wait }
            let result = VoiceMove.resolve(text, alternatives: alternatives, in: context, answering: question)
            if case .clarify(let next) = result, next.options.isEmpty || next == question { return .wait }
            return result == .unrelated ? .wait : .resolve(result)
        }
    }

    private static let correctionPrefixes = [
        ["i", "meant"], ["i", "mean"], ["actually", "it", "was"], ["actually", "the", "other"]
    ]

    /// Explicit corrections refer to the last committed reply, before the new
    /// recommendation. A vague correction never discards the existing history.
    static func correction(_ text: String, previous: PlayedMove, in context: VoiceMove.Context) -> Move? {
        let words = VoiceMove.words(text)
        guard let prefix = correctionPrefixes.first(where: { words.starts(with: $0) }) else { return nil }
        let tokens = prefix.last == "other" ? Array(words.dropFirst()) : Array(words.dropFirst(prefix.count))
        guard !tokens.isEmpty, !text.contains("?") else { return nil }
        let old = previous.move
        let moves = context.position.legalMoves()
        let phrase = tokens.joined(separator: " ")
        let alternatives: [Move]
        if ["the other one", "the other " + previous.piece.kind.name, "other " + previous.piece.kind.name].contains(phrase) {
            alternatives = moves.filter { $0.to == old.to && $0.from != old.from && context.position[$0.from] == previous.piece }
        } else if previous.piece.kind == .pawn, old.from.file == old.to.file,
                  ["one", "just one", "only one", "two", "1", "2"].contains(phrase) {
            let steps = ["two", "2"].contains(phrase) ? 2 : 1
            alternatives = moves.filter {
                $0.from == old.from && $0.to.file == old.to.file && abs($0.from.row - $0.to.row) == steps
            }
        } else {
            guard case .move(let replacement) = VoiceMove.resolve(phrase, in: context) else { return nil }
            alternatives = [replacement]
        }
        guard alternatives.count == 1, let replacement = alternatives.first, replacement != old else { return nil }
        return replacement
    }
}
