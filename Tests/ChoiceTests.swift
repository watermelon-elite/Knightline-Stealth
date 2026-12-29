import Foundation

extension VoiceMoveTests {
    static func choiceTests() {
        for facing in Side.allCases {
            let start = VoiceMove.Context(position: .initial, facing: facing)
            let knights = requireQuestion("You brought your knight out", start)
            precondition(knights.moves.count == 4)
            let left = facing == .white ? "b1" : "g1"
            let inward = facing == .white ? "c3" : "f3"
            guard case .clarify(let oneKnight) = VoiceMove.resolve("The left one", in: start, answering: knights) else {
                fatalError("A side alone doesn't distinguish the two destinations")
            }
            expect("towards the center", start, .move(move(left, inward)), answering: oneKnight)
            guard case .clarify(let centered) = VoiceMove.resolve("Toward the middle", in: start, answering: knights) else {
                fatalError("Both knights have inward jumps")
            }
            expect("It was the king’s knight", start, .move(move("g1", "f3")), answering: centered)
            expect("The left rook", start, .unrelated, answering: knights)
            for phrase in ["good night", "you’re right", "left your bag there", "right on", "to the left of the door"] {
                expect(phrase, start, .unrelated, answering: knights)
            }
            let pawns = requireQuestion("You moved a pawn", start)
            expect("The king pawn up two", start, .move(move("e2", "e4")), answering: pawns)
            for yes in ["yes", "yeah", "correct", "no", "okay", "right now", "the second time we went there"] {
                expect(yes, start, .unrelated, answering: knights)
            }
        }

        // Every alternative can be reached by a sequence of successively shorter
        // lists of legal moves. Exercise both spoken labels and button choices.
        var position = Position.initial
        var visited = 0
        for ply in 0..<32 {
            let moves = position.legalMoves()
            if moves.isEmpty { break }
            let context = VoiceMove.Context(position: position, facing: ply.isMultiple(of: 2) ? .black : .white)
            visit(moves, context: context, visited: &visited)
            position = position.after(moves[(ply * 17 + 11) % moves.count])
        }
        print("Verified \(visited) legal move paths without coordinates.")
    }

    private static func visit(_ moves: [Move], context: VoiceMove.Context, visited: inout Int) {
        guard moves.count > 1 else { visited += 1; return }
        let question = VoiceMove.clarify(moves, in: context)
        precondition(question.options.count >= 2, "No usable split for \(moves)")
        precondition(!question.prompt.contains("?") && !question.prompt.contains(where: \.isNumber))
        let all = question.options.flatMap(\.moves)
        precondition(Set(all) == Set(moves) && all.count == moves.count)
        for option in question.options {
            precondition(!option.moves.isEmpty && option.moves.count < moves.count)
            let action = VoiceMove.choose(option, in: context)
            expect(option.label, context, action, answering: question)
            visit(option.moves, context: context, visited: &visited)
        }
    }
}
