extension VoiceMoveTests {
    // Same legal opening from each seat. Every recommendation is provisional
    // until the next spoken reply, including the first reply when playing Black.
    static func replayTests() {
        let line = [
            ("e2", "e4", "Your king pawn two"),
            ("e7", "e5", "You mirrored me"),
            ("g1", "f3", "Your king side knight came inside"),
            ("b8", "c6", "Your queen's knight toward the middle"),
            ("f1", "c4", "Your light bishop three forward"),
            ("f8", "c5", "You copied my move"),
            ("e1", "g1", "You castled short"),
            ("g8", "f6", "Your king's knight went inward"),
            ("d2", "d3", "The queen pawn up one"),
            ("d7", "d6", "You mirrored me"),
            ("b1", "c3", "You brought your queen side knight toward the center"),
            ("e8", "g8", "You castled kingside")
        ]
        var details = 0
        for player in Side.allCases {
            var position = Position.initial
            var recent: [PlayedMove] = []
            var suggested: Move?
            for (from, to, text) in line {
                let expected = move(from, to)
                let before = suggested.map { position.after($0) } ?? position
                precondition(before.legalMoves().contains(expected), "Fixture error at \(expected.label)")
                if before.turn == player {
                    suggested = expected
                    continue
                }
                let turn = StealthTurn(position: position, recommendation: suggested, recentMoves: recent, facing: player)
                precondition(turn.context.position == before)
                var action = turn.action(text: text, alternatives: [], final: true, question: nil)
                if case .resolve(.clarify(let question)) = action {
                    precondition(question.focus == .distance && question.moves.count == 2)
                    action = turn.action(text: "two forward", alternatives: [], final: true, question: question)
                    details += 1
                    expect(text + " two forward", turn.context, .move(expected))
                }
                precondition(action == .resolve(.move(expected)), "\(text) as \(player) returned \(action)")
                recent = Array(turn.context.recentMoves.suffix(3)) + [PlayedMove(expected, in: before)!]
                position = before.after(expected)
                suggested = nil
            }
        }
        print("Replayed 12 opening plies across both seats with \(details) short follow-ups.")
    }
}
