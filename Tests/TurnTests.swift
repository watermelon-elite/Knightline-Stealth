import Foundation

extension VoiceMoveTests {
    static func turnTests() {
        let opening = move("e2", "e4")
        let turn = StealthTurn(position: .initial, recommendation: opening, recentMoves: [], facing: .white)
        precondition(turn.instruction == "King pawn, two forward.")
        precondition(turn.context.position == Position.initial.after(opening))
        precondition(turn.context.recentMoves.last?.move == opening)
        let reply = move("e7", "e5")
        let clear = "You mirrored me"
        precondition(turn.action(text: clear, alternatives: [], final: true, question: nil) == .resolve(.move(reply)))
        precondition(turn.boardInput(from: reply.from, to: reply.to) == .move(reply))
        precondition(turn.boardInput(from: square("e7"), to: square("e4")) == .unrelated)
        let vague = requireQuestion("You pushed your king pawn", turn.context)
        for text in [clear, "played", "undo that", "stop listening", "two", "the left bishop"] {
            precondition(turn.action(text: text, alternatives: [], final: false, question: vague) == .wait)
        }
        for text in ["yes", "yeah", "correct", "no", "okay", "two coffees", "for me", "right now", "to"] {
            let action = turn.action(text: text, alternatives: ["two"], final: true, question: vague)
            if case .resolve(.move) = action { fatalError("Unrelated reply committed a move: \(text)") }
        }
        precondition(turn.action(text: "two", alternatives: [], final: true, question: vague) == .resolve(.move(reply)))
        precondition(turn.action(text: "take that back", alternatives: [], final: true, question: vague) == .clear)
        precondition(turn.action(text: "take that back", alternatives: [], final: true, question: nil) == .undo)
        precondition(turn.action(text: "stop listening", alternatives: [], final: true, question: nil) == .stop)
        precondition(turn.action(text: "repeat", alternatives: [], final: true, question: nil) == .replay)
        let previous = PlayedMove(reply, in: turn.context.position)!
        precondition(StealthTurn.correction("I meant only one", previous: previous, in: turn.context) == move("e7", "e6"))
        precondition(StealthTurn.correction("I meant the queen pawn two", previous: previous, in: turn.context) == move("d7", "d5"))
        precondition(StealthTurn.correction("I meant something else", previous: previous, in: turn.context) == nil)
        let black = StealthTurn(position: .initial, recommendation: nil, recentMoves: [], facing: .black)
        precondition(black.instruction == nil && black.context.position == .initial)
        let blackTurn = StealthTurn(position: turn.context.position, recommendation: move("g8", "f6"),
                                    recentMoves: turn.context.recentMoves, facing: .black)
        precondition(blackTurn.instruction == "Left knight, two forward, one right.")
        let promotion = StealthTurn(position: board([("a7", .white, .pawn)]), recommendation: nil, recentMoves: [], facing: .black)
        let promote = promotion.boardInput(from: square("a7"), to: square("a8"))
        guard case .clarify(let options) = promote else { fatalError("Choose the promotion") }
        precondition(options.options.count == 4)
        expect("A rook", promotion.context, .move(move("a7", "a8", .rook)), answering: options)
        let mate = Position.initial.after(move("f2", "f3")).after(reply).after(move("g2", "g4"))
        let end = StealthTurn(position: mate, recommendation: move("d8", "h4"), recentMoves: [], facing: .black)
        precondition(end.endsGame && end.context.position.inCheck(.white))
        precondition(!end.instruction!.contains("?") && !end.instruction!.contains("played"))
    }
}
