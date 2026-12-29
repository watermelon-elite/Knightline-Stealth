import Foundation

@main
struct VoiceMoveTests {
    @MainActor static func main() {
        fullGameTests()
        engineGameTests()
        coordinatesAndSpecialMoves()
        continuingWithTheSamePiece()
        capturesAndClarification()
        naturalDescriptionsAndSpeechAlternatives()
        choiceTests()
        conversationalTests()
        turnTests()
        completionTests()
        replayTests()
        backgroundSpeechTests()
        print("Voice move regression checks passed.")
    }

    static func coordinatesAndSpecialMoves() {
        let start = VoiceMove.Context(position: .initial)
        expect("Okay you moved from C2 to C4", start, .move(move("c2", "c4")))
        expect("You moved from see two to C four", start, .move(move("c2", "c4")))
        expect("Charlie two, charlie four.", start, .move(move("c2", "c4")))
        expect("Nf3", start, .move(move("g1", "f3")))
        expect("C4", start, .suggest(move("c2", "c4")))
        expect("What a day", start, .unrelated)
        requireQuestion("You moved from C2 to C5", start)
        requireQuestion("Maybe C2 to C4 or C3", start)

        let afterOpening = VoiceMove.Context(position: start.position.after(move("e2", "e4")))
        expect("Your pawn moved to D6", afterOpening, .move(move("d7", "d6")))
        expect("Your pawn went to dee six", afterOpening, .move(move("d7", "d6")))

        let promotion = VoiceMove.Context(position: board([("a7", .white, .pawn)]))
        let whichPromotion = requireQuestion("Pawn moved to A8", promotion)
        expect("A knight", promotion, .move(move("a7", "a8", .knight)), answering: whichPromotion)
        expect("Pawn from A7 to A8, promote to knight", promotion, .move(move("a7", "a8", .knight)))
        expect("A8=N", promotion, .move(move("a7", "a8", .knight)))

        let enPassant = afterOpening.position.after(move("a7", "a6")).after(move("e4", "e5")).after(move("d7", "d5"))
        expect("You took en passant", VoiceMove.Context(position: enPassant), .move(move("e5", "d6")))

        let castles = board([("a1", .white, .rook), ("h1", .white, .rook), ("e1", .white, .king), ("e8", .black, .king)],
                            includeKings: false, rights: .both(for: .white))
        let castleContext = VoiceMove.Context(position: castles)
        let whichCastle = requireQuestion("You castled", castleContext)
        expect("King side", castleContext, .move(move("e1", "g1")), answering: whichCastle)
        expect("O-O-O", castleContext, .move(move("e1", "c1")))
        requireQuestion("Maybe castle kingside", castleContext)
    }

    static func continuingWithTheSamePiece() {
        var position = Position.initial
        var recent: [PlayedMove] = []
        for move in [move("e2", "e4"), move("d7", "d5"), move("b1", "c3")] {
            precondition(position.legalMoves().contains(move))
            recent.append(PlayedMove(move, in: position)!)
            position = position.after(move)
        }
        let context = VoiceMove.Context(position: position, recentMoves: recent)
        expect("Oh you moved your pawn up again", context, .move(move("d5", "d4")))
        expect("You pushed it a square further", context, .move(move("d5", "d4")))
        expect("You advanced the same pawn", context, .move(move("d5", "d4")))
        expect("Your pawn moved up a square again", context, .move(move("d5", "d4")))
        requireQuestion("You pushed that pawn forward two squares again", context)
        let multiplePawns = requireQuestion("You moved another pawn up a square", context)
        precondition(!multiplePawns.moves.contains { $0.from == square("d5") && $0.to == square("d4") })
        let whiteToMove = Position.initial.after(move("e2", "e4")).after(move("d7", "d5"))
        expect("Your pawn went up again", VoiceMove.Context(position: whiteToMove, recentMoves: Array(recent.prefix(2))),
               .move(move("e4", "e5")))

        for move in [move("g8", "f6"), move("g1", "f3")] {
            precondition(position.legalMoves().contains(move))
            recent.append(PlayedMove(move, in: position)!)
            position = position.after(move)
        }
        expect("You moved your pawn up again", VoiceMove.Context(position: position, recentMoves: Array(recent.suffix(4))),
               .move(move("d5", "d4")))

        let scanned = VoiceMove.Context(position: position)
        expect("Your pawn moved up again", scanned, .suggest(move("d5", "d4")))
        requireQuestion("Your pawn moved up again", VoiceMove.Context(position: .initial))

        let firstMove = VoiceMove.Context(position: .initial)
        requireQuestion("You moved your pawn", firstMove)
        let howFar = requireQuestion("You pushed the e pawn", firstMove)
        expect("Two squares", firstMove, .move(move("e2", "e4")), answering: howFar)
        expect("One", firstMove, .move(move("e2", "e3")), answering: howFar)
        let whichPawn = requireQuestion("You pushed a pawn up one", firstMove)
        expect("The D file", firstMove, .move(move("d2", "d3")), answering: whichPawn)
    }

    static func capturesAndClarification() {
        let pieces: [(String, Side, PieceKind)] = [("b4", .black, .bishop), ("c3", .white, .knight)]
        let one = VoiceMove.Context(position: board(pieces, turn: .black))
        let capture = move("b4", "c3")
        expect("You took my knight with your bishop", one, .move(capture))
        expect("Your bishop took my knight, mate", one, .move(capture))
        expect("Your bishop captured my horse", one, .move(capture))
        expect("My knight was taken by your bishop", one, .move(capture))
        expect("Your bishop grabbed my knight on C3", one, .move(capture))
        requireQuestion("You took your knight with your bishop", one)
        requireQuestion("I took your knight with my bishop", one)
        requireQuestion("Your bishop didn't take my knight", one)

        let two = VoiceMove.Context(position: board(pieces + [("e5", .black, .bishop)], turn: .black), facing: .white)
        let question = requireQuestion("You took my knight with your bishop", two)
        precondition(question.focus == .origin && Set(question.moves) == [capture, move("e5", "c3")])
        expect("The one from E5", two, .move(move("e5", "c3")), answering: question)
        expect("The second one", two, .move(capture), answering: question)
        expect("The left bishop", two, .move(capture), answering: question)
        expect("The B-file bishop", two, .move(capture), answering: question)
        expect("From H2", two, .clarify(question), answering: question)

        let before = board([("b4", .black, .bishop), ("c3", .black, .pawn), ("d5", .white, .knight)])
        let last = move("d5", "c3")
        let back = VoiceMove.Context(position: before.after(last), recentMoves: [PlayedMove(last, in: before)!])
        expect("You took it back with your bishop", back, .move(capture))
    }

    static func naturalDescriptionsAndSpeechAlternatives() {
        let bishop = VoiceMove.Context(position: board([
            ("e4", .white, .bishop), ("e2", .white, .queen), ("f3", .white, .pawn)
        ]))
        expect("Your bishop moved back to protect your queen", bishop, .suggest(move("e4", "d3")))

        let opening = VoiceMove.Context(position: .initial)
        let result = VoiceMove.resolve("C2 to C4", alternatives: ["D2 to D4"], in: opening, answering: nil)
        guard case .clarify(let conflict) = result else { fatalError("Expected conflicting alternatives") }
        precondition(Set(conflict.moves) == [move("c2", "c4"), move("d2", "d4")])
        let agrees = VoiceMove.resolve("C2 to C4", alternatives: ["see two to see four"], in: opening, answering: nil)
        precondition(agrees == .move(move("c2", "c4")))

        guard case .interpret(let candidates) = VoiceMove.resolve("The knight swung around toward my king", in: opening),
              !candidates.isEmpty else { fatalError("An unknown description should reach the interpreter") }
        precondition(Set(candidates).isSubset(of: Set(opening.position.legalMoves())))
        expect("Check the weather", opening, .unrelated)
    }

    static func expect(
        _ text: String, _ context: VoiceMove.Context, _ expected: VoiceMove.Resolution,
        answering question: VoiceMove.Question? = nil
    ) {
        let actual = VoiceMove.resolve(text, in: context, answering: question)
        precondition(actual == expected, "\(text) resolved to \(actual) instead of \(expected)")
    }

    @discardableResult
    static func requireQuestion(_ text: String, _ context: VoiceMove.Context) -> VoiceMove.Question {
        let actual = VoiceMove.resolve(text, in: context)
        guard case .clarify(let question) = actual else { fatalError("\(text) needed clarification, got \(actual)") }
        return question
    }

    static func square(_ name: String) -> Square {
        (0..<64).lazy.map(Square.init).first { $0.name == name }!
    }

    static func move(_ from: String, _ to: String, _ promotion: PieceKind? = nil) -> Move {
        Move(from: square(from), to: square(to), promotion: promotion)
    }

    static func board(
        _ pieces: [(String, Side, PieceKind)], turn: Side = .white, includeKings: Bool = true,
        rights: Castling = []
    ) -> Position {
        var board = Position.empty.board
        if includeKings {
            board[square("a1").index] = Piece(side: .white, kind: .king)
            board[square("h8").index] = Piece(side: .black, kind: .king)
        }
        for (name, side, kind) in pieces { board[square(name).index] = Piece(side: side, kind: kind) }
        return Position(board: board, turn: turn, castling: rights)
    }
}
