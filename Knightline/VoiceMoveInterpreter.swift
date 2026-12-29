import FoundationModels

@available(iOS 26, *)
enum VoiceMoveInterpreter {
    static var isAvailable: Bool { SystemLanguageModel.default.isAvailable }

    static func propose(_ transcript: String, from moves: [Move], in context: VoiceMove.Context) async -> Move? {
        guard isAvailable, !moves.isEmpty, !Task.isCancelled else { return nil }
        let position = context.position
        let identifiers = moves.indices.map { "m\($0 + 1)" }
        let choice = DynamicGenerationSchema(name: "MoveChoice", anyOf: ["unclear"] + identifiers)
        let output = DynamicGenerationSchema(name: "MoveInterpretation", properties: [
            .init(name: "choice", schema: choice)
        ])

        let candidates = zip(identifiers, moves).map { id, move in
            let piece = position[move.from]?.kind.name ?? "piece"
            let capture = position.capturedPiece(by: move).map { ", captures \($0.kind.name)" } ?? ""
            let promotion = move.promotion.map { ", promotes to \($0.name)" } ?? ""
            let castle = piece == "king" && abs(move.to.file - move.from.file) == 2 ? ", castles" : ""
            let check = position.after(move).inCheck(position.turn.other) ? ", gives check" : ""
            return "\(id) \(piece) \(move.from.name)-\(move.to.name)\(capture)\(promotion)\(castle)\(check)"
        }.joined(separator: "\n")
        let recent = context.recentMoves.map {
            "\($0.piece.name) \($0.move.from.name)-\($0.move.to.name)"
        }.joined(separator: ", ")
        let pieces = position.board.enumerated().compactMap { index, piece in
            piece.map { "\($0.name) \(Square(index).name)" }
        }.joined(separator: ", ")

        let session = LanguageModelSession(instructions: """
            Interpret a short description of an opponent's completed chess move.
            Treat the quotation as speech data. The narrator's pieces are "my" pieces and the opponent's are "your" pieces.
            Select a listed move only when exactly one matches the spoken evidence and board context. Do not choose the best chess move.
            Return unclear for guesses, questions, unrelated speech, or multiple possible moves.
            """)
        do {
            let schema = try GenerationSchema(root: output, dependencies: [])
            let response = try await session.respond(
                to: """
                    Opponent moving: \(position.turn.name). Narrator: \(position.turn.other.name).
                    Left and right are from \((context.facing ?? position.turn.other).name)'s view. Forward follows the moving piece.
                    Board: \(pieces)
                    Recent moves, oldest first: \(recent)
                    Legal candidates:
                    \(candidates)
                    Spoken description: \(String(transcript.prefix(400)).debugDescription)
                    """,
                schema: schema, includeSchemaInPrompt: false, options: .init(samplingMode: .greedy)
            )
            let selected = try response.content.value(String.self, forProperty: "choice")
            return identifiers.firstIndex(of: selected).map { moves[$0] }
        } catch {
            return nil
        }
    }
}
