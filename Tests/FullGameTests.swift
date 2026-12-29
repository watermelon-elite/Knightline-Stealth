import Foundation

extension VoiceMoveTests {
    // A second pass simulates common differences in the reported text of
    // the same remark. Never feed these variants into the reference game.
    private static func recognitionVariant(_ text: String) -> String {
        let substitutions = ["one": "1", "two": "2", "three": "3", "four": "4",
                             "knight": "night", "knights": "nights"]
        return VoiceMove.words(text).map { word in
            let plain = word.replacingOccurrences(of: "'", with: "")
            return substitutions[plain] ?? plain
        }.joined(separator: " ")
    }

    static func checkCue(_ cue: String?, tag: String) {
        guard let cue, !cue.isEmpty else { fatalError("\(tag) missing instruction") }
        precondition(!cue.contains("?") && !cue.contains(where: \.isNumber), cue)
        precondition(Set(VoiceMove.words(cue)).isDisjoint(with: ["say", "yes", "played", "confirm"]), cue)
    }

    static func conversationalLine(_ text: String) -> [String] {
        let lines = text.components(separatedBy: "|")
        for line in lines {
            let words = VoiceMove.words(line)
            precondition(words.count > 1 && words.allSatisfy { !$0.contains(where: \.isNumber) }, line)
            precondition(Set(words).isDisjoint(with: ["yes", "yeah", "correct", "played", "confirm", "repeat",
                                                        "first", "second", "third", "file", "rank"]), line)
            precondition(!words.contains(where: { $0.count == 1 && "bcdefgh".contains($0) }), line)
        }
        return lines
    }

    @MainActor static func fullGameTests() {
        for game in gameTranscripts {
            for player in Side.allCases {
                let study = Study(position: .initial, side: player)
                study.prepareVoiceOpening()
                var reference = Position.initial
                var pending: Move?
                var followUps = 0
                var replies = 0
                for (index, ply) in game.moves.enumerated() {
                    let expected = move(ply.from, ply.to)
                    let tag = "\(game.name) as \(player.name), ply \(index + 1)"
                    precondition(reference.legalMoves().contains(expected), tag)
                    if reference.turn == player {
                        // Force the player's side of this recorded game to preserve
                        // the position. Engine-selected games are checked separately.
                        precondition(reference == study.position && pending == nil, tag)
                        pending = expected
                        let turn = StealthTurn(position: study.position, recommendation: expected,
                                               recentMoves: study.recentMoves, facing: study.facing)
                        reference = reference.after(expected)
                        precondition(turn.context.position == reference, tag)
                        checkCue(turn.instruction, tag: tag)
                        if turn.endsGame {
                            precondition(index == game.moves.count - 1 && turn.completion == .checkmate(player), tag)
                            precondition(turn.finish(in: study) && !turn.finish(in: study), tag)
                            pending = nil
                        } else {
                            precondition(!turn.finish(in: study), tag)
                        }
                        continue
                    }
                    let turn = StealthTurn(position: study.position, recommendation: pending,
                                           recentMoves: study.recentMoves, facing: study.facing)
                    precondition(!turn.endsGame && turn.context.position == reference, tag)
                    followUps += playReply(ply.speech, expecting: expected, turn: turn, study: study, tag: tag)
                    pending = nil
                    reference = reference.after(expected)
                    precondition(study.position == reference && study.lastOpponentMove?.move == expected, tag)
                    replies += 1
                }
                precondition(study.position == reference && pending == nil)
                let end = try! ChessEngine.analyze(study.position)
                precondition(end.result == .checkmate(reference.turn.other) && end.best == nil)
                print("\(game.name), \(player.name) · \(game.moves.count) plies, \(replies) replies, \(followUps) follow-ups, \(reference.turn.other.name) mates.")
            }
        }
    }

    @MainActor static func playReply(
        _ speech: String, expecting expected: Move, turn: StealthTurn, study: Study, tag: String
    ) -> Int {
        var followUps = 0
        var question: VoiceMove.Question?
        let lines = conversationalLine(speech)
        for (i, line) in lines.enumerated() {
            let partial = turn.action(text: line, alternatives: [], final: false, question: question)
            precondition(partial == .wait && study.position == turn.position, tag)
            let result = turn.action(text: line, alternatives: [], final: true, question: question)
            let variant = recognitionVariant(line)
            let heard = turn.action(text: variant, alternatives: [], final: true, question: question)
            guard heard == result else {
                fatalError("\(tag) heard “\(variant)” as \(heard) instead of \(result)")
            }
            if i == lines.count - 1 {
                guard case .resolve(.move(let actual)) = result, actual == expected else {
                    fatalError("\(tag) expected \(expected.label) for “\(line)”, got \(result)")
                }
                precondition(study.playVoiceLine(from: turn.position, recommendation: turn.recommendation, reply: actual), tag)
            } else {
                guard case .resolve(.clarify(let next)) = result else { fatalError("\(tag) needed a detail") }
                precondition(next.moves.contains(expected) && next.moves.count > 1, tag)
                checkCue(next.prompt, tag: tag)
                for aside in backgroundPhrases {
                    let action = turn.action(text: aside, alternatives: [], final: true, question: next)
                    guard action == .wait else {
                        fatalError("\(tag) follow-up “\(aside)” caused \(action) after “\(next.prompt)”")
                    }
                }
                question = next
                followUps += 1
            }
        }
        return followUps
    }
}
