extension VoiceMoveTests {
    static let backgroundPhrases = [
        "Good night", "Have a nice night out", "I checked the weather", "It's coming up", "Up again", "What a great day",
        "Right on", "To the left of the door", "One step back", "It's a step forward", "Let's take a step back",
        "Take it easy", "You took it easy", "You got it", "I'll take it from here", "Let's get back to it", "You got it right",
        "You got it back", "You got my hand", "I moved it", "I pushed it", "I picked it up", "He picked it up", "I stepped back",
        "You did it again", "You did the same thing", "Take it back", "I took it back", "It went up", "You moved it", "Me too",
        "You're right", "Left your bag there", "You left it behind", "I came inside", "I moved to the center",
        "The middle one", "You picked the right one", "You checked me in", "I gave you a check", "You checked my phone",
        "I was going to take your pawn", "Good check", "I played the same thing", "You played the same game",
        "You should've taken my knight", "You could've played your king pawn up two", "A knight would be good",
        "Go ahead", "I'm heading back now", "In the middle of the night", "A night on the town", "Are we going out tonight",
        "I had a great night out", "Night after night", "I'll play it again", "Can you move it", "I skipped it", "You got my check",
        "It was a good night", "The night is still young", "What a night", "The night is getting dark", "You had a good night",
        "I had a rough night", "You took the night off", "Your night was very long", "It was a long night",
        "The night went by so fast", "It's late at night", "Last night I checked the weather", "The night before you left",
        "Now that's a good night", "It looks like a long night ahead", "What are you doing tonight", "The night is over",
        "That took all night", "Did you have a good night", "I love this castle", "I think you should castle",
        "You are going to castle", "How about your other knight", "Have you moved your knight yet",
        "I think your knight is still in the middle", "Your king pawn is still in the middle",
        "Do you remember when you took my queen", "You almost took my queen", "You thought about taking my knight",
        "I was about to say something", "Your bishop used to attack my knight", "Were you planning to move your queen",
        "I wonder how you moved your king", "You used to open with your king pawn", "You always open with the queen pawn",
        "I usually move first", "You usually play the same move as me", "Your rook is still there",
        "That was an interesting move", "Take that back?", "You were thinking about moving the knight"
    ]

    static func backgroundSpeechTests() {
        var position = Position.initial
        var recent: [PlayedMove] = []
        for ply in 0..<96 {
            let moves = position.legalMoves()
            if moves.isEmpty { break }
            let turn = StealthTurn(position: position, recommendation: nil,
                                   recentMoves: Array(recent.suffix(4)), facing: position.turn.other)
            for phrase in backgroundPhrases {
                let action = turn.action(text: phrase, alternatives: [], final: true, question: nil)
                precondition(action == .wait, "Unexpected \(action) at ply \(ply) for “\(phrase)”")
            }
            let move = moves[(ply * 17 + 11) % moves.count]
            recent.append(PlayedMove(move, in: position)!)
            position = position.after(move)
        }
        precondition(recent.count == 96)
        print("Checked \(backgroundPhrases.count * recent.count) background utterances for moves, controls, prompts and previews.")
    }
}
