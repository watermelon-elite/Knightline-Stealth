import Foundation

struct OutcomeEstimate: Equatable, Sendable {
    let white: Int
    let draw: Int
    var black: Int { 100 - white - draw }

    static func decisive(_ winner: Side) -> Self {
        Self(white: winner == .white ? 100 : 0, draw: 0)
    }

    static let drawn = Self(white: 0, draw: 100)

    static func heuristic(score: Int, turn: Side, pieces: Int) -> Self {
        let advantage = Double(turn == .white ? score : -score)
        let whiteShare = 1 / (1 + exp(-advantage / 220))
        let drawShare = (0.30 + 0.22 * (1 - Double(pieces) / 32)) * exp(-abs(advantage) / 430)
        let draw = Int((100 * drawShare).rounded())
        return Self(white: Int((Double(100 - draw) * whiteShare).rounded()), draw: draw)
    }
}

enum GameResult: Equatable, Sendable {
    case checkmate(Side), stalemate, insufficientMaterial, moveLimit
}

struct ForcedMate: Equatable, Sendable {
    let winner: Side
    let moves: Int
}

struct Analysis: Equatable, Sendable {
    let best: Move?
    let odds: OutcomeEstimate
    let mate: ForcedMate?
    let result: GameResult?
    let depth: Int
}

enum ChessEngine {
    static func result(in position: Position, legalMoves: [Move]) -> GameResult? {
        if legalMoves.isEmpty {
            return position.inCheck(position.turn) ? .checkmate(position.turn.other) : .stalemate
        }
        if position.insufficientMaterial { return .insufficientMaterial }
        if position.halfmoves >= 150 { return .moveLimit }
        return nil
    }

    static func analyze(_ position: Position, timeLimit: Duration = .milliseconds(1250), maxDepth: Int = 8) throws -> Analysis {
        let moves = position.legalMoves()
        if let result = result(in: position, legalMoves: moves) {
            let odds: OutcomeEstimate
            if case .checkmate(let winner) = result { odds = .decisive(winner) }
            else { odds = .drawn }
            return Analysis(best: nil, odds: odds, mate: nil, result: result, depth: 0)
        }

        var search = Search(deadline: ContinuousClock.now + timeLimit)
        var best = search.ordered(moves, on: position).first ?? moves[0]
        var score = -Search.evaluate(position.after(best))
        var completedDepth = 0
        for depth in 1...max(1, maxDepth) {
            do {
                let result = try search.root(position, moves: moves, depth: depth, preferred: best)
                (best, score) = result
                completedDepth = depth
                if abs(score) >= Search.mateThreshold { break }
            } catch SearchError.outOfTime {
                break
            }
        }
        try Task.checkCancellation()
        let mate: ForcedMate?
        if abs(score) >= Search.mateThreshold {
            mate = ForcedMate(winner: score > 0 ? position.turn : position.turn.other,
                              moves: (Search.mateValue - abs(score) + 1) / 2)
        } else {
            mate = nil
        }
        let odds = mate.map { OutcomeEstimate.decisive($0.winner) } ??
            .heuristic(score: score, turn: position.turn, pieces: position.board.compactMap { $0 }.count)
        return Analysis(best: best, odds: odds, mate: mate, result: nil, depth: completedDepth)
    }
}

private enum SearchError: Error { case outOfTime }

private struct Search {
    static let mateValue = 30_000
    static let mateThreshold = 29_000
    static let infinity = 32_000

    enum Bound { case exact, lower, upper }

    struct Entry {
        let depth: Int
        let score: Int
        let bound: Bound
        let best: Move?
    }

    let deadline: ContinuousClock.Instant
    var nodes = 0
    var table: [UInt64: Entry] = [:]
    var killers = Array<Move?>(repeating: nil, count: 32)

    mutating func root(_ position: Position, moves: [Move], depth: Int, preferred: Move) throws -> (Move, Int) {
        var best = preferred
        var alpha = -Self.infinity
        for move in ordered(moves, on: position, preferred: preferred) {
            try Task.checkCancellation()
            if ContinuousClock.now >= deadline { throw SearchError.outOfTime }
            let score = try -negamax(position.after(move), depth: depth - 1, ply: 1, alpha: -Self.infinity, beta: -alpha)
            if score > alpha {
                best = move
                alpha = score
            }
        }
        return (best, alpha)
    }

    mutating func negamax(_ position: Position, depth: Int, ply: Int, alpha: Int, beta: Int) throws -> Int {
        if depth == 0 { return try quiescence(position, ply: ply, remaining: 5, alpha: alpha, beta: beta) }
        try tick()
        let key = Self.key(for: position)
        let entry = table[key]
        if let entry, entry.depth >= depth {
            let score = Self.denormalize(entry.score, ply: ply)
            switch entry.bound {
            case .exact: return score
            case .lower where score >= beta: return score
            case .upper where score <= alpha: return score
            default: break
            }
        }
        let moves = position.legalMoves()
        if moves.isEmpty { return position.inCheck(position.turn) ? -Self.mateValue + ply : 0 }
        if position.halfmoves >= 150 || position.insufficientMaterial { return 0 }

        var lower = alpha
        var bestScore = -Self.infinity
        var best: Move?
        let killer = ply < killers.count ? killers[ply] : nil
        for move in ordered(moves, on: position, preferred: entry?.best, killer: killer) {
            let score = try -negamax(position.after(move), depth: depth - 1, ply: ply + 1, alpha: -beta, beta: -lower)
            if score > bestScore {
                best = move
                bestScore = score
            }
            if score >= beta {
                if position[move.to] == nil && move.to != position.enPassant && move.promotion == nil && ply < killers.count {
                    killers[ply] = move
                }
                break
            }
            lower = max(lower, score)
        }
        if table.count < 35_000 || entry != nil {
            let bound: Bound = bestScore >= beta ? .lower : bestScore <= alpha ? .upper : .exact
            table[key] = Entry(depth: depth, score: Self.normalize(bestScore, ply: ply), bound: bound, best: best)
        }
        return bestScore
    }

    mutating func quiescence(_ position: Position, ply: Int, remaining: Int, alpha: Int, beta: Int) throws -> Int {
        try tick()
        let checked = position.inCheck(position.turn)
        let moves = position.legalMoves(capturesOnly: !checked)
        if moves.isEmpty {
            if checked { return -Self.mateValue + ply }
            if position.legalMoves().isEmpty { return 0 }
        }
        if position.halfmoves >= 150 || position.insufficientMaterial { return 0 }
        let evaluation = Self.evaluate(position)
        if remaining == 0 { return evaluation }
        var best = checked ? -Self.infinity : evaluation
        if best >= beta { return best }
        for move in ordered(moves, on: position) {
            let score = try -quiescence(position.after(move), ply: ply + 1, remaining: remaining - 1,
                                       alpha: -beta, beta: -max(alpha, best))
            best = max(best, score)
            if best >= beta { break }
        }
        return best
    }

    mutating func tick() throws {
        nodes += 1
        guard nodes % 96 == 0 else { return }
        try Task.checkCancellation()
        if ContinuousClock.now >= deadline { throw SearchError.outOfTime }
    }

    func ordered(_ moves: [Move], on position: Position, preferred: Move? = nil, killer: Move? = nil) -> [Move] {
        moves.map { move in
            var priority = move == preferred ? 100_000 : 0
            let attacker = position[move.from]?.kind
            let victim = position[move.to]?.kind ?? (attacker == .pawn && move.to == position.enPassant ? .pawn : nil)
            if let victim {
                priority += 4_000 + 8 * victim.value - (attacker?.value ?? 0)
            } else if move == killer {
                priority += 2_500
            }
            priority += (move.promotion?.value ?? 0) * 5
            let fromCenter = abs(2 * move.from.file - 7) + abs(2 * move.from.row - 7)
            let toCenter = abs(2 * move.to.file - 7) + abs(2 * move.to.row - 7)
            priority += fromCenter - toCenter
            return (move, priority)
        }.sorted { $0.1 > $1.1 }.map(\.0)
    }

    static func evaluate(_ position: Position) -> Int {
        var endgameMaterial = 0
        var score = 0
        var pawns = Array(repeating: Array(repeating: 0, count: 8), count: 2)
        var bishops = [0, 0]
        var kings = [Square(60), Square(4)]
        for index in 0..<64 {
            guard let piece = position.board[index] else { continue }
            let rank = index / 8, file = index % 8
            let relativeRank = piece.side == .white ? 7 - rank : rank
            let center = 14 - abs(2 * file - 7) - abs(2 * rank - 7)
            var bonus = 0
            switch piece.kind {
            case .pawn:
                pawns[piece.side.rawValue][file] += 1
                bonus = relativeRank * 8 + (relativeRank >= 2 ? (7 - abs(2 * file - 7)) * 3 : 0)
            case .knight: bonus = 5 * center - (relativeRank == 0 ? 10 : 0)
            case .bishop:
                bonus = 3 * center
                bishops[piece.side.rawValue] += 1
            case .rook: bonus = relativeRank == 6 ? 18 : 0
            case .queen: bonus = center
            case .king: kings[piece.side.rawValue] = Square(index)
            }
            if piece.kind != .pawn { endgameMaterial += piece.kind.value }
            score += (piece.side == .white ? 1 : -1) * (piece.kind.value + bonus)
        }
        for side in Side.allCases {
            let index = side.rawValue
            let king = kings[index]
            let endgame = endgameMaterial < 2_600
            let kingCenter = 14 - abs(2 * king.file - 7) - abs(2 * king.row - 7)
            var bonus = endgame ? 4 * kingCenter : -3 * kingCenter
            if !endgame {
                if king.row == side.backRank && (king.file == 6 || king.file == 2) { bonus += 24 }
                for file in -1...1 {
                    if let front = king.offset(side.pawnStep, file), position[front] == Piece(side: side, kind: .pawn) {
                        bonus += 9
                    }
                }
            }
            if bishops[index] >= 2 { bonus += 26 }
            for file in 0..<8 where pawns[index][file] > 0 {
                bonus -= max(0, pawns[index][file] - 1) * 14
                let hasNeighbor = (file > 0 && pawns[index][file - 1] > 0) || (file < 7 && pawns[index][file + 1] > 0)
                if !hasNeighbor { bonus -= 13 }
            }
            score += (side == .white ? 1 : -1) * bonus
        }
        return (position.turn == .white ? score : -score) + 10
    }

    private static let zobrist: [UInt64] = {
        var seed: UInt64 = 0x822930C56B154E13
        return (0..<(768 + 2 + 16 + 65 + 151)).map { _ in
            seed &+= 0x9E3779B97F4A7C15
            var mixed = seed
            mixed = (mixed ^ (mixed >> 30)) &* 0xBF58476D1CE4E5B9
            mixed = (mixed ^ (mixed >> 27)) &* 0x94D049BB133111EB
            return mixed ^ (mixed >> 31)
        }
    }()

    static func key(for position: Position) -> UInt64 {
        var hash = zobrist[768 + position.turn.rawValue] ^ zobrist[770 + position.castling.rawValue]
        hash ^= zobrist[786 + (position.enPassant?.index ?? 64)]
        hash ^= zobrist[851 + min(position.halfmoves, 150)]
        for index in 0..<64 {
            if let piece = position.board[index] { hash ^= zobrist[index * 12 + piece.id] }
        }
        return hash
    }

    static func normalize(_ score: Int, ply: Int) -> Int {
        if score >= mateThreshold { return score + ply }
        if score <= -mateThreshold { return score - ply }
        return score
    }

    static func denormalize(_ score: Int, ply: Int) -> Int {
        if score >= mateThreshold { return score - ply }
        if score <= -mateThreshold { return score + ply }
        return score
    }
}
