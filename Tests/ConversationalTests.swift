extension VoiceMoveTests {
    static func conversationalTests() {
        let start = VoiceMove.Context(position: .initial, facing: .white)
        expect("Oh, you pushed your king’s pawn two", start, .move(move("e2", "e4")))
        expect("The queen pawn up one", start, .move(move("d2", "d3")))
        expect("You sent the pawn in front of your king up two", start, .move(move("e2", "e4")))
        expect("Your queen's bishop pawn went up two", start, .move(move("c2", "c4")))
        expect("You pushed the kingside knight pawn one", start, .move(move("g2", "g3")))
        expect("Your king side knight toward the center", start, .move(move("g1", "f3")))
        expect("Your queen's knight went to the rim", start, .move(move("b1", "a3")))
        expect("Your left knight jumped toward the middle", start, .move(move("b1", "c3")))
        expect("Your left night jumped toward the middle", start, .move(move("b1", "c3")))
        expect("Your king's night came inside", start, .move(move("g1", "f3")))
        expect("Now your left knight came two forward to the right", start, .move(move("b1", "c3")))
        expect("Your right knight came two forward to the right", start, .move(move("g1", "h3")))
        expect("Your left knight came two forward to the left", start, .move(move("b1", "a3")))
        expect("The knight on the right to the edge", start, .move(move("g1", "h3")))
        expect("Your leftmost pawn up two", start, .move(move("a2", "a4")))
        let flipped = VoiceMove.Context(position: .initial, facing: .black)
        expect("Your left knight came inside", flipped, .move(move("g1", "f3")))
        expect("You brought the queen side knight out toward the centre", flipped, .move(move("b1", "c3")))
        let center = requireQuestion("Your middle pawn went up two", start)
        precondition(Set(center.moves) == [move("d2", "d4"), move("e2", "e4")])
        let bishopPawn = requireQuestion("Your bishop pawn up one", start)
        precondition(Set(bishopPawn.moves) == [move("c2", "c3"), move("f2", "f3")])

        let opening = move("e2", "e4")
        let reply = VoiceMove.Context(position: Position.initial.after(opening),
                                      recentMoves: [PlayedMove(opening, in: .initial)!], facing: .white)
        expect("You mirrored me", reply, .move(move("e7", "e5")))
        expect("Oh so you copied my move", reply, .move(move("e7", "e5")))
        expect("You played the same move as me", reply, .move(move("e7", "e5")))
        expect("Your queen pawn one", reply, .move(move("d7", "d6")))
        expect("Your right knight went inside", reply, .move(move("g8", "f6")))
        expect("Your king pawn into the center", reply, .move(move("e7", "e5")))
        let castled = VoiceMove.Context(position: board([
            ("g1", .white, .king), ("a8", .black, .king), ("g2", .white, .pawn), ("e2", .white, .pawn)
        ], includeKings: false))
        expect("You pushed the pawn in front of your king up two", castled, .move(move("g2", "g4")))
        expect("You played a two square push with your king pawn", castled, .move(move("e2", "e4")))

        let bishops = VoiceMove.Context(position: board([
            ("b4", .black, .bishop), ("e4", .black, .bishop),
            ("c3", .white, .knight), ("f3", .white, .knight)
        ], turn: .black), facing: .white)
        expect("Your dark-squared bishop took my knight", bishops, .move(move("b4", "c3")))
        expect("You got my knight with your light bishop", bishops, .move(move("e4", "f3")))
        let targets = VoiceMove.Context(position: board([
            ("c4", .black, .queen), ("c3", .white, .bishop), ("g4", .white, .bishop)
        ], turn: .black))
        expect("Your queen took my dark square bishop", targets, .move(move("c4", "c3")))

        let trades = VoiceMove.Context(position: board([
            ("b4", .black, .knight), ("d5", .white, .knight), ("c2", .white, .pawn)
        ], turn: .black))
        expect("You traded knights", trades, .move(move("b4", "d5")))
        expect("You traded your knight for my pawn", trades, .move(move("b4", "c2")))
        let checks = VoiceMove.Context(position: board([("d4", .white, .rook), ("g4", .white, .pawn)]))
        expect("You put me in check with that rook", checks, .move(move("d4", "d8")))
        expect("Your rook checked me", checks, .move(move("d4", "d8")))

        // Accidental matches that could silently corrupt the next turn.
        let beforePush = board([("d5", .black, .pawn), ("e2", .white, .pawn)])
        let take = VoiceMove.Context(position: beforePush.after(opening), recentMoves: [PlayedMove(opening, in: beforePush)!])
        expect("You took it", take, .move(move("d5", "e4")))
        let started = Position.initial.after(opening)
        let push = move("d7", "d5")
        let again = VoiceMove.Context(position: started.after(push).after(move("b1", "c3")),
                                      recentMoves: [PlayedMove(push, in: started)!])
        for (context, speech) in [
            (reply, "You got it"), (reply, "You copied my homework"), (reply, "You never copied my move"),
            (reply, "You might push your king's pawn two"), (reply, "You mirrored my knight move"),
            (reply, "You could’ve played your king pawn up two"), (take, "You took it easy"),
            (take, "I'll take it from here"), (again, "I pushed it"), (again, "It went up"),
            (again, "You played the same game"), (again, "He picked it up"), (checks, "I gave you a check"),
            (start, "You copied me"), (start, "Your king pawn up three"),
            (checks, "I checked my phone"), (checks, "You checked the time"), (checks, "Checkmate"),
            (bishops, "Your dark bishop didn't take my knight"), (trades, "You might trade knights")
        ] {
            if case .move = VoiceMove.resolve(speech, in: context) { fatalError("Unexpected move for \(speech)") }
        }
    }
}
