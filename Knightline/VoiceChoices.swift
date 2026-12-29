import Foundation

extension VoiceMove {
    struct Option: Equatable {
        let label: String
        let moves: [Move]
    }

    static func choose(_ option: Option, in context: Context) -> Resolution {
        if option.moves.count == 1, let move = option.moves.first { return .move(move) }
        return .clarify(clarify(option.moves, in: context))
    }

    // Every offered label describes a nonempty, disjoint subset. Reapplying this
    // function after each choice must reach one move, even for long slider rays.
    static func clarify(_ moves: [Move], in context: Context) -> Question {
        let position = context.position
        let facing = context.facing ?? position.turn.other
        guard moves.count > 1, let first = moves.first else {
            return Question(prompt: "Add a detail or use the board.")
        }

        func split(_ focus: Question.Focus, _ label: (Move) -> String) -> Question? {
            let groups = Dictionary(grouping: moves, by: label)
            guard groups.count > 1 else { return nil }
            var seen: Set<String> = []
            let options = moves.compactMap { move -> Option? in
                let name = label(move)
                guard seen.insert(name).inserted, let group = groups[name] else { return nil }
                return Option(label: name, moves: group)
            }
            let names = options.map(\.label)
            let list = names.dropLast().joined(separator: ", ") + " or " + names.last!
            let prompt: String
            if options.count > 4 && focus == .distance { prompt = "Distance." }
            else if options.count > 4 && focus == .piece { prompt = "Moving piece." }
            else { prompt = list.prefix(1).uppercased() + list.dropFirst() + "." }
            return Question(prompt: prompt, moves: moves, focus: focus, options: options)
        }

        if moves.allSatisfy({ position[$0.from]?.kind == .king && abs($0.to.file - $0.from.file) == 2 }),
           let result = split(.castle, { $0.to.file == 6 ? "short" : "long" }) { return result }
        if let result = split(.piece, { position[$0.from]?.kind.name ?? "piece" }) { return result }
        if let result = split(.capture, { position.capturedPiece(by: $0).map { "takes " + $0.kind.name } ?? "quiet" }) {
            return result
        }

        let origins = Set(moves.map(\.from))
        if origins.count > 1 {
            let files = Set(origins.map(\.file))
            if files.count == 2, let low = files.min(),
               let result = split(.origin, { ($0.from.file == low) == (facing == .white) ? "left" : "right" }) {
                return result
            }
            if let result = split(.origin, { $0.from.file < 4 ? "queen side" : "king side" }) { return result }
            if let result = split(.origin, { homePiece[$0.from.file] }) { return result }
            let rows = origins.map(\.row).sorted()
            let middle = rows[rows.count / 2]
            if let result = split(.origin, { ($0.from.row < middle) == (facing == .black) ? "nearer" : "farther" }) {
                return result
            }
        }

        if position[first.from]?.kind == .knight,
           let result = split(.destination, { abs(2 * $0.to.file - 7) < abs(2 * $0.from.file - 7) ? "inward" : "outward" }) {
            return result
        }
        if let result = split(.destination, { move in
            let delta = (move.to.row - move.from.row) * position.turn.pawnStep
            return delta == 0 ? "sideways" : (delta > 0 ? "forward" : "back")
        }) { return result }
        if let result = split(.destination, { move in
            let delta = (move.to.file - move.from.file) * (facing == .white ? 1 : -1)
            return delta == 0 ? "straight" : (delta > 0 ? "right" : "left")
        }) { return result }
        if position[first.from]?.kind == .knight,
           let result = split(.distance, { move in
               let rows = (move.to.row - move.from.row) * position.turn.pawnStep
               return number[abs(rows)] + (rows > 0 ? " forward" : " back")
           }) { return result }
        if let result = split(.distance, { number[abs($0.to.row - $0.from.row)] }) { return result }
        if let result = split(.distance, { number[abs($0.to.file - $0.from.file)] }) { return result }
        return split(.promotion, { $0.promotion?.name ?? "pawn" }) ?? Question(prompt: "Use the board.")
    }

    private static let number = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight"]
    private static let homePiece = ["rook", "knight", "bishop", "queen", "king", "bishop", "knight", "rook"]

    // Name the origin only when more than one piece of that type is on the board.
    // Directions are always relative to the player receiving the recommendation.
    static func instruction(_ move: Move, in position: Position, facing: Side? = nil) -> String {
        guard let piece = position[move.from] else { return "" }
        let viewpoint = facing ?? piece.side
        let horizontal = (move.to.file - move.from.file) * (viewpoint == .white ? 1 : -1)
        let vertical = (move.to.row - move.from.row) * piece.side.pawnStep
        if piece.kind == .king && abs(horizontal) == 2 {
            return move.to.file == 6 ? "Castle short." : "Castle long."
        }
        let peers = position.board.indices.filter { position.board[$0] == piece }.map(Square.init)
        var name = piece.kind.name
        if peers.count > 1 {
            let file = move.from.file
            let atHome = move.from.row == piece.side.backRank + (piece.kind == .pawn ? piece.side.pawnStep : 0)
            if piece.kind == .pawn, atHome, (3...4).contains(file) {
                name = homePiece[file] + " pawn"
            } else if piece.kind == .bishop && peers.allSatisfy({
                $0 == move.from || ($0.file + $0.row) % 2 != (file + move.from.row) % 2
            }) {
                name = ((file + move.from.row).isMultiple(of: 2) ? "light" : "dark") + " bishop"
            } else if peers.count == 2 && peers[0].file != peers[1].file {
                let left = (file == peers.map(\.file).min()) == (viewpoint == .white)
                name = (left ? "left " : "right ") + name
            } else {
                let ordered = peers.sorted {
                    let a = viewpoint == .white ? $0 : $0.rotated
                    let b = viewpoint == .white ? $1 : $1.rotated
                    return a.file == b.file ? a.row > b.row : a.file < b.file
                }
                let ordinal = ["first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth"]
                if let index = ordered.firstIndex(of: move.from), ordinal.indices.contains(index) {
                    name = ordinal[index] + " " + name + " from the left"
                }
            }
        }
        var parts = [name.prefix(1).uppercased() + name.dropFirst()]
        if vertical != 0 { parts.append(number[abs(vertical)] + (vertical > 0 ? " forward" : " back")) }
        if horizontal != 0 { parts.append(number[abs(horizontal)] + (horizontal > 0 ? " right" : " left")) }
        if let victim = position.capturedPiece(by: move) { parts.append("takes " + victim.kind.name) }
        if let promotion = move.promotion { parts.append("promote to " + promotion.name) }
        return parts.joined(separator: ", ") + "."
    }
}
