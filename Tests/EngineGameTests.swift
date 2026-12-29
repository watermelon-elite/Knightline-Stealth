extension VoiceMoveTests {
    // Only the opponent's moves are scripted. We recorded legal replies from
    // seeded games, then described them by hand independently of the parser.
    // The reference squares are assertions and never enter recognition.
    @MainActor static func engineGameTests() {
        playEngineGame("En passant", as: .white, replies: [
            ("f7", "f5", "You pushed your king’s bishop pawn two"),
            ("c7", "c6", "Just one step with your queen’s bishop pawn"),
            ("d8", "a5", "Oh, your queen’s all the way out on the edge"),
            ("g7", "g5", "You’re pushing the king’s knight pawn up two"),
            ("f8", "h6", "Your dark bishop went to the rim"),
            ("a5", "c5", "You slid your queen two squares to the right|She went sideways across the board"),
            ("f5", "f4", "You pushed that king’s bishop pawn again"),
            ("f4", "e3", "Oh, you took my pawn en passant"),
            ("e8", "f8", "Your king stepped right")
        ])
        playEngineGame("Promotion mate", as: .white, replies: [
            ("b7", "b5", "So you started with your queen’s knight pawn up two"),
            ("c8", "a6", "The light bishop came out to the edge"),
            ("d7", "d5", "Now your queen pawn’s in the center"),
            ("c7", "c5", "You brought your queen’s bishop pawn up two"),
            ("d8", "c7", "Your queen stepped left|She only came a step forward"),
            ("e8", "d8", "You slid your king sideways"),
            ("g8", "h6", "You’ve put your king’s knight on the rim"),
            ("f7", "f5", "There goes your king’s bishop pawn up two"),
            ("e7", "e6", "Just one step with your king pawn"),
            ("d8", "c8", "Your king shifted left"),
            ("a6", "b7", "That light bishop went back a step"),
            ("a7", "a6", "Oh, your leftmost pawn moved up one")
        ])
        playEngineGame("Queen check", as: .black, replies: [
            ("e2", "e4", "You’re opening with the king pawn in the center"),
            ("b1", "a3", "So your queen’s knight went to the edge"),
            ("b2", "b3", "A single step for the queen’s knight pawn"),
            ("d1", "f3", "You brought your queen out two steps"),
            ("f3", "f7", "You took my pawn with your queen and gave check"),
            ("g1", "e2", "You brought your king’s knight inside|The shorter jump forward"),
            ("a3", "c4", "Your right knight came one forward toward the center"),
            ("e2", "g3", "You jumped your knight one forward to my left"),
            ("g3", "e4", "That same knight went inward one forward"),
            ("c1", "a3", "You moved your dark bishop out to the edge")
        ])
        playEngineGame("King walk", as: .black, replies: [
            ("d2", "d3", "You moved the pawn in front of your queen up one"),
            ("b1", "c3", "Your right knight came inside|You went farther forward"),
            ("c1", "f4", "Your dark bishop came out three steps"),
            ("f2", "f3", "One step with your king’s bishop pawn"),
            ("a2", "a4", "You’ve pushed the rightmost pawn up two"),
            ("a1", "a3", "You brought your right rook two forward"),
            ("e1", "f2", "Your king came out to the left"),
            ("g2", "g4", "There goes your king’s knight pawn up two"),
            ("d1", "c1", "You slid your queen one step to my right"),
            ("f2", "e1", "Your king went back to the right"),
            ("g1", "h3", "The king’s knight went out to the rim"),
            ("c1", "e3", "That’s check with your queen"),
            ("c2", "c4", "Your queen’s bishop pawn moved up two"),
            ("e1", "d1", "Your king slipped to my right"),
            ("f1", "g2", "Your light bishop stepped out one space to my left"),
            ("h3", "g1", "You brought your knight back two steps"),
            ("g2", "f1", "Your light bishop retreated a step toward the center"),
            ("h2", "h3", "You advanced the pawn on the far left one step"),
            ("d1", "c2", "Your king came forward and to my right"),
            ("c2", "c3", "Oh, you got my bishop with your king")
        ])
    }

    @MainActor private static func playEngineGame(
        _ name: String, as player: Side, replies: [(from: String, to: String, speech: String)]
    ) {
        let study = Study(position: .initial, side: player)
        study.prepareVoiceOpening()
        var plies = 0
        var followUps = 0

        // Fix depth, not wall time. A truncated search is a fixture failure.
        func nextTurn() -> StealthTurn {
            let position = study.position
            var recommendation: Move?
            if position.turn == player {
                let analysis = try! ChessEngine.analyze(position, timeLimit: .seconds(60), maxDepth: 1)
                precondition(analysis.depth == 1 && analysis.best != nil, name)
                recommendation = analysis.best
            }
            let turn = StealthTurn(position: position, recommendation: recommendation,
                                   recentMoves: study.recentMoves, facing: study.facing)
            if recommendation != nil { checkCue(turn.instruction, tag: name) }
            return turn
        }

        for reply in replies {
            let turn = nextTurn()
            if turn.recommendation != nil { plies += 1 }
            let tag = "\(name) as \(player.name), ply \(plies + 1)"
            let expected = move(reply.from, reply.to)
            let before = turn.context.position
            precondition(!turn.endsGame && before.turn == player.other && before.legalMoves().contains(expected), tag)
            followUps += playReply(reply.speech, expecting: expected, turn: turn, study: study, tag: tag)
            precondition(study.position == before.after(expected) && study.lastOpponentMove?.move == expected, tag)
            plies += 1
        }

        let last = nextTurn()
        precondition(last.completion == .checkmate(player) && last.finish(in: study), name)
        let result = try! ChessEngine.analyze(study.position)
        precondition(result.result == .checkmate(player) && result.best == nil, name)
        print("Engine \(name), \(player.name) · \(plies + 1) plies, \(replies.count) replies, \(followUps) follow-ups, \(player.name) mates.")
    }
}
