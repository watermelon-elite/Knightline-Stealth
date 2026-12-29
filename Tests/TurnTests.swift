import Foundation

extension VoiceMoveTests {
    @MainActor static func completionTests() {
        let stalemate = board([("f7", .white, .king), ("g5", .white, .queen), ("h8", .black, .king)],
                              includeKings: false)
        let capture = board([("a2", .black, .rook)])
        let late = Position(board: board([("b2", .white, .rook)]).board, halfmoves: 149)
        let draws: [(Position, Move, GameResult)] = [
            (stalemate, move("g5", "g6"), .stalemate),
            (capture, move("a1", "a2"), .insufficientMaterial),
            (late, move("b2", "b3"), .moveLimit)
        ]
        for (position, last, reason) in draws {
            precondition(position.issue == nil && position.legalMoves().contains(last))
            let study = Study(position: position, side: .white)
            let turn = StealthTurn(position: position, recommendation: last, recentMoves: [], facing: .white)
            precondition(turn.completion == reason && study.position == position && !study.canUndo)
            precondition(turn.finish(in: study) && study.position == position.after(last))
            precondition(!turn.finish(in: study))
            let analysis = try! ChessEngine.analyze(study.position)
            precondition(analysis.best == nil && analysis.result == reason && analysis.odds == .drawn)
            study.undo()
            precondition(study.position == position && study.recentMoves.isEmpty && !study.canUndo)
            study.setTurn(.black)
            precondition(!turn.finish(in: study))
        }
    }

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
        for text in ["Take that back? ", "Played?", "I made the move?", "Undo that?", "Start over?",
                     "You mirrored me?", "Did you push your king pawn", "I meant only one?",
                     "You're going to push your king pawn up two", "You're about to move your queen pawn",
                     "So you plan to take my pawn", "You were going to mirror me"] {
            for current in [nil, vague] {
                precondition(turn.action(text: text, alternatives: ["two"], final: true, question: current) == .wait, text)
            }
        }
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

        let castlePosition = board([("e1", .white, .king), ("h1", .white, .rook), ("e8", .black, .king)],
                                   includeKings: false, rights: .both(for: .white))
        let castle = StealthTurn(position: castlePosition, recommendation: nil, recentMoves: [], facing: .black)
        for text in ["I castled short", "I was going to castle", "I love that castle", "That castle is beautiful",
                     "Those castles look nice", "I think those castles look pretty",
                     "You're thinking of castling", "You're going to castle", "That was my castle",
                     "You were about to castle", "Is that a castle", "Are you sure you castled"] {
            precondition(castle.action(text: text, alternatives: [], final: true, question: nil) == .wait, text)
        }
        expect("You just castled", castle.context, .move(move("e1", "g1")))
        expect("You're castling short", castle.context, .move(move("e1", "g1")))

        let line = [opening, reply, move("g1", "f3"), move("d7", "d6"), move("d2", "d4")]
        let beforePin = line.reduce(Position.initial) { $0.after($1) }
        let pin = move("c8", "g4")
        expect("You pinned my knight", .init(position: beforePin), .move(pin))
        let afterPin = beforePin.after(pin).after(move("a2", "a3"))
        let pinned = StealthTurn(position: afterPin, recommendation: nil, recentMoves: [], facing: .white)
        for text in ["Your bishop is still pinning my knight", "Your bishop is pinning my knight"] {
            precondition(pinned.action(text: text, alternatives: [], final: true, question: nil) == .wait, text)
        }
    }
}
