import Foundation

enum Side: Int, CaseIterable, Identifiable, Sendable {
    case white, black

    var id: Self { self }
    var other: Self { self == .white ? .black : .white }
    var name: String { self == .white ? "White" : "Black" }
    var backRank: Int { self == .white ? 7 : 0 }
    var pawnStep: Int { self == .white ? -1 : 1 }
}

enum PieceKind: Int, CaseIterable, Identifiable, Sendable {
    case pawn, knight, bishop, rook, queen, king

    var id: Self { self }
    var name: String { ["pawn", "knight", "bishop", "rook", "queen", "king"][rawValue] }
    var letter: String { ["P", "N", "B", "R", "Q", "K"][rawValue] }
    var value: Int { [100, 320, 335, 500, 930, 0][rawValue] }
    static let promotions: [Self] = [.queen, .rook, .bishop, .knight]
}

struct Piece: Equatable, Hashable, Identifiable, Sendable {
    let side: Side
    let kind: PieceKind

    var id: Int { side.rawValue * 6 + kind.rawValue }
    var name: String { "\(side.name) \(kind.name)" }
}

struct Square: Hashable, Sendable {
    let index: Int

    init(_ index: Int) { self.index = index }

    init?(row: Int, file: Int) {
        guard (0..<8).contains(row), (0..<8).contains(file) else { return nil }
        index = row * 8 + file
    }

    var row: Int { index / 8 }
    var file: Int { index % 8 }
    var name: String { "\(Array("abcdefgh")[file])\(8 - row)" }
    var rotated: Self { Self(63 - index) }

    func offset(_ row: Int, _ file: Int) -> Self? {
        Self(row: self.row + row, file: self.file + file)
    }
}

struct Move: Hashable, Sendable {
    let from: Square
    let to: Square
    var promotion: PieceKind?

    var label: String {
        "\(from.name) → \(to.name)" + (promotion.map { " =\($0.letter)" } ?? "")
    }
}

struct PlayedMove: Equatable, Sendable {
    let move: Move
    let piece: Piece
    let captured: Piece?

    init?(_ move: Move, in position: Position) {
        guard let piece = position[move.from] else { return nil }
        self.move = move
        self.piece = piece
        captured = position.capturedPiece(by: move)
    }

    var resultingPiece: Piece { Piece(side: piece.side, kind: move.promotion ?? piece.kind) }
}

struct Castling: OptionSet, Equatable, Sendable {
    let rawValue: Int
    static let whiteShort = Self(rawValue: 1)
    static let whiteLong = Self(rawValue: 2)
    static let blackShort = Self(rawValue: 4)
    static let blackLong = Self(rawValue: 8)
    static let all: Self = [.whiteShort, .whiteLong, .blackShort, .blackLong]

    static func right(for side: Side, short: Bool) -> Self {
        switch (side, short) {
        case (.white, true): .whiteShort
        case (.white, false): .whiteLong
        case (.black, true): .blackShort
        case (.black, false): .blackLong
        }
    }

    static func both(for side: Side) -> Self {
        [right(for: side, short: true), right(for: side, short: false)]
    }
}

struct Position: Equatable, Sendable {
    private(set) var board: [Piece?]
    private(set) var turn: Side
    private(set) var castling: Castling
    private(set) var enPassant: Square?
    private(set) var halfmoves: Int

    init(board: [Piece?], turn: Side = .white, castling: Castling = [], enPassant: Square? = nil, halfmoves: Int = 0) {
        precondition(board.count == 64)
        self.board = board
        self.turn = turn
        self.castling = castling
        self.enPassant = enPassant
        self.halfmoves = halfmoves
    }

    static let empty = Self(board: Array(repeating: nil, count: 64))
    static let initial: Self = {
        let back: [PieceKind] = [.rook, .knight, .bishop, .queen, .king, .bishop, .knight, .rook]
        let upper = back.map { Piece(side: .black, kind: $0) } + Array(repeating: Piece(side: .black, kind: .pawn), count: 8)
        let lower = Array(repeating: Piece(side: .white, kind: .pawn), count: 8) + back.map { Piece(side: .white, kind: $0) }
        return Self(board: upper.map(Optional.some) + Array(repeating: nil, count: 32) + lower.map(Optional.some), castling: .all)
    }()

    subscript(_ square: Square) -> Piece? { board[square.index] }

    func capturedPiece(by move: Move) -> Piece? {
        if let target = self[move.to] { return target }
        guard move.to == enPassant, self[move.from]?.kind == .pawn, move.from.file != move.to.file else {
            return nil
        }
        return self[Square(move.from.row * 8 + move.to.file)]
    }

    mutating func setTurn(_ side: Side) {
        guard turn != side else { return }
        turn = side
        enPassant = nil
        halfmoves = 0
    }

    mutating func place(_ piece: Piece?, at square: Square) {
        guard self[square] != piece else { return }
        updateCastling(at: square)
        board[square.index] = piece
        enPassant = nil
        halfmoves = 0
    }

    mutating func reposition(from: Square, to: Square) {
        guard from != to, let piece = self[from] else { return }
        place(nil, at: from)
        place(piece, at: to)
    }

    func canEnableCastling(for side: Side, short: Bool) -> Bool {
        let king = Square(side.backRank * 8 + 4)
        let rook = Square(side.backRank * 8 + (short ? 7 : 0))
        return self[king] == Piece(side: side, kind: .king) && self[rook] == Piece(side: side, kind: .rook)
    }

    mutating func setCastling(_ enabled: Bool, for side: Side, short: Bool) {
        let right = Castling.right(for: side, short: short)
        if enabled && canEnableCastling(for: side, short: short) { castling.insert(right) }
        else { castling.remove(right) }
    }

    private mutating func updateCastling(at square: Square) {
        guard let piece = self[square], square.row == piece.side.backRank else { return }
        if piece.kind == .king && square.file == 4 { castling.subtract(.both(for: piece.side)) }
        if piece.kind == .rook && (square.file == 0 || square.file == 7) {
            castling.remove(.right(for: piece.side, short: square.file == 7))
        }
    }

    mutating func setEnPassant(_ target: Square?) {
        if let target, !enPassantOptions.contains(target) { return }
        enPassant = target
    }

    var enPassantOptions: [Square] {
        let targetRow = turn == .white ? 2 : 5
        return (0..<8).compactMap { file in
            let target = Square(targetRow * 8 + file)
            let occupied = Square((targetRow - turn.pawnStep) * 8 + file)
            let origin = Square((targetRow + turn.pawnStep) * 8 + file)
            guard self[target] == nil, self[origin] == nil, self[occupied] == Piece(side: turn.other, kind: .pawn),
                  [-1, 1].contains(where: { offset in
                      guard let neighbor = occupied.offset(0, offset) else { return false }
                      return self[neighbor] == Piece(side: turn, kind: .pawn)
                  }) else { return nil }
            return target
        }
    }

    private static let knightSteps = [(-2,-1), (-2,1), (-1,-2), (-1,2), (1,-2), (1,2), (2,-1), (2,1)]
    private static let diagonal = [(-1,-1), (-1,1), (1,-1), (1,1)]
    private static let straight = [(-1,0), (1,0), (0,-1), (0,1)]
    private static let allDirections = diagonal + straight

    func king(of side: Side) -> Square? {
        board.firstIndex(of: Piece(side: side, kind: .king)).map(Square.init)
    }

    func inCheck(_ side: Side) -> Bool {
        guard let king = king(of: side) else { return true }
        return attacked(king, by: side.other)
    }

    func attacked(_ target: Square, by enemy: Side) -> Bool {
        let pawn = Piece(side: enemy, kind: .pawn)
        for file in [-1, 1] {
            if let square = target.offset(-enemy.pawnStep, file), self[square] == pawn { return true }
        }
        let knight = Piece(side: enemy, kind: .knight)
        for (row, file) in Self.knightSteps {
            if let square = target.offset(row, file), self[square] == knight { return true }
        }
        for (row, file) in Self.allDirections {
            var next = target.offset(row, file)
            var adjacent = true
            while let square = next {
                if let piece = self[square] {
                    let slider: PieceKind = row == 0 || file == 0 ? .rook : .bishop
                    if piece.side == enemy && (piece.kind == slider || piece.kind == .queen || (adjacent && piece.kind == .king)) {
                        return true
                    }
                    break
                }
                adjacent = false
                next = square.offset(row, file)
            }
        }
        return false
    }

    var issue: String? {
        for side in Side.allCases {
            let pieces = board.compactMap { $0 }.filter { $0.side == side }
            guard pieces.filter({ $0.kind == .king }).count == 1 else { return "Add exactly one \(side.name.lowercased()) king." }
            guard pieces.count <= 16 else { return "\(side.name) has more than 16 pieces." }
            let pawns = pieces.filter { $0.kind == .pawn }.count
            guard pawns <= 8 else { return "\(side.name) has more than eight pawns." }
            let originalCounts: [(PieceKind, Int)] = [(.queen, 1), (.rook, 2), (.bishop, 2), (.knight, 2)]
            let extraPieces = originalCounts.reduce(0) { total, entry in
                total + max(0, pieces.filter { $0.kind == entry.0 }.count - entry.1)
            }
            guard extraPieces + pawns <= 8 else { return "\(side.name) has more promoted pieces than its missing pawns allow." }
        }
        guard !(board.prefix(8) + board.suffix(8)).contains(where: { $0?.kind == .pawn }) else {
            return "Move or promote pawns on the first and eighth ranks."
        }
        guard !inCheck(turn.other) else { return "\(turn.other.name) is in check. Adjust the position or change whose turn it is." }
        return nil
    }

    var insufficientMaterial: Bool {
        let remaining = board.enumerated().filter { $0.element != nil && $0.element?.kind != .king }
        if remaining.isEmpty { return true }
        if remaining.count == 1 { return remaining[0].element?.kind == .knight || remaining[0].element?.kind == .bishop }
        return remaining.allSatisfy { $0.element?.kind == .bishop } &&
            Set(remaining.map { ($0.offset / 8 + $0.offset % 8) % 2 }).count == 1
    }

    func legalMoves(capturesOnly: Bool = false) -> [Move] {
        pseudoMoves(capturesOnly: capturesOnly).filter { !after($0).inCheck(turn) }
    }

    private func pseudoMoves(capturesOnly: Bool) -> [Move] {
        var moves: [Move] = []
        moves.reserveCapacity(40)
        for index in board.indices {
            guard let piece = board[index], piece.side == turn else { continue }
            let from = Square(index)
            if piece.kind == .pawn {
                pawnMoves(from: from, capturesOnly: capturesOnly, into: &moves)
                continue
            }
            let directions: [(Int, Int)]
            switch piece.kind {
            case .knight: directions = Self.knightSteps
            case .bishop: directions = Self.diagonal
            case .rook: directions = Self.straight
            default: directions = Self.allDirections
            }
            let slides = piece.kind == .bishop || piece.kind == .rook || piece.kind == .queen
            for (row, file) in directions {
                var next = from.offset(row, file)
                while let to = next {
                    let target = self[to]
                    if target?.side == turn || target?.kind == .king { break }
                    if target != nil || !capturesOnly { moves.append(Move(from: from, to: to)) }
                    if !slides || target != nil { break }
                    next = to.offset(row, file)
                }
            }
            if piece.kind == .king && !capturesOnly {
                appendCastles(from: from, into: &moves)
            }
        }
        return moves
    }

    private func pawnMoves(from: Square, capturesOnly: Bool, into moves: inout [Move]) {
        let step = turn.pawnStep
        let promotionRow = turn.other.backRank
        if let next = from.offset(step, 0), self[next] == nil {
            if next.row == promotionRow {
                for kind in PieceKind.promotions { moves.append(Move(from: from, to: next, promotion: kind)) }
            } else if !capturesOnly {
                moves.append(Move(from: from, to: next))
                if from.row == turn.backRank + step, let second = next.offset(step, 0), self[second] == nil {
                    moves.append(Move(from: from, to: second))
                }
            }
        }
        for offset in [-1, 1] {
            guard let next = from.offset(step, offset) else { continue }
            let target = self[next]
            guard (target?.side == turn.other && target?.kind != .king) || (target == nil && next == enPassant) else { continue }
            if next.row == promotionRow {
                for kind in PieceKind.promotions { moves.append(Move(from: from, to: next, promotion: kind)) }
            } else {
                moves.append(Move(from: from, to: next))
            }
        }
    }

    private func appendCastles(from: Square, into moves: inout [Move]) {
        guard from.row == turn.backRank, from.file == 4, !castling.intersection(.both(for: turn)).isEmpty,
              !attacked(from, by: turn.other) else { return }
        for short in [true, false] where castling.contains(.right(for: turn, short: short)) {
            guard canEnableCastling(for: turn, short: short) else { continue }
            let clearFiles = short ? [5, 6] : [1, 2, 3]
            guard clearFiles.allSatisfy({ self[Square(from.row * 8 + $0)] == nil }) else { continue }
            let pass = Square(from.row * 8 + (short ? 5 : 3))
            var crossing = self
            crossing.board[from.index] = nil
            crossing.board[pass.index] = self[from]
            guard !crossing.attacked(pass, by: turn.other) else { continue }
            moves.append(Move(from: from, to: Square(from.row * 8 + (short ? 6 : 2))))
        }
    }

    func after(_ move: Move) -> Self {
        guard let piece = self[move.from] else { return self }
        let captured = self[move.to]
        var result = self
        result.updateCastling(at: move.from)
        result.updateCastling(at: move.to)
        result.board[move.from.index] = nil
        result.board[move.to.index] = move.promotion.map { Piece(side: piece.side, kind: $0) } ?? piece
        result.halfmoves = piece.kind == .pawn || captured != nil ? 0 : halfmoves + 1
        result.enPassant = nil
        if piece.kind == .king && abs(move.from.file - move.to.file) == 2 {
            let base = move.from.row * 8
            let short = move.to.file == 6
            let rook = base + (short ? 7 : 0)
            result.board[base + (short ? 5 : 3)] = result.board[rook]
            result.board[rook] = nil
        }
        if piece.kind == .pawn {
            if move.to == enPassant && captured == nil && move.to.file != move.from.file {
                result.board[move.from.row * 8 + move.to.file] = nil
            }
            if abs(move.from.row - move.to.row) == 2 {
                result.enPassant = Square((move.from.index + move.to.index) / 2)
            }
        }
        result.turn = turn.other
        return result
    }
}
