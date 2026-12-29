extension VoiceMoveTests {
    static func backgroundSpeechTests() {
        let phrases = [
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
            "I had a great night out", "Night after night", "I'll play it again", "Can you move it", "I skipped it", "You got my check"
        ]
        var position = Position.initial
        var recent: [PlayedMove] = []
        for ply in 0..<96 {
            let moves = position.legalMoves()
            if moves.isEmpty { break }
            let context = VoiceMove.Context(position: position, recentMoves: Array(recent.suffix(4)))
            for phrase in phrases {
                if case .move(let move) = VoiceMove.resolve(phrase, in: context) {
                    fatalError("Unexpected \(move.label) at ply \(ply) for “\(phrase)”")
                }
            }
            let move = moves[(ply * 17 + 11) % moves.count]
            recent.append(PlayedMove(move, in: position)!)
            position = position.after(move)
        }
        precondition(recent.count == 96)
        print("Checked \(phrases.count * recent.count) background phrases and positions for automatic moves.")
    }
}
