import Foundation

enum VoiceMove {
    struct Context {
        let position: Position
        var recentMoves: [PlayedMove] = []
        var facing: Side? = nil

        func previousMover(of kind: PieceKind?) -> PlayedMove? {
            guard let last = recentMoves.last(where: {
                $0.piece.side == position.turn && (kind == nil || $0.resultingPiece.kind == kind)
            }),
                  position[last.move.to] == last.resultingPiece else { return nil }
            return last
        }

        var previousReply: PlayedMove? {
            recentMoves.last(where: { $0.piece.side == position.turn.other })
        }
    }

    struct Question: Equatable {
        enum Focus { case origin, destination, distance, promotion, castle, piece, capture }

        let prompt: String
        var moves: [Move] = []
        var focus: Focus? = nil
        var options: [Option] = []
    }

    enum Resolution: Equatable {
        case move(Move)
        case suggest(Move)
        case clarify(Question)
        case interpret([Move])
        case unrelated

        var suggestedMove: Move? {
            switch self {
            case .move(let move), .suggest(let move): move
            default: nil
            }
        }
    }

    private static let files: [String: String] = [
        "a": "a", "ay": "a", "alpha": "a",
        "b": "b", "bee": "b", "be": "b", "bravo": "b",
        "c": "c", "see": "c", "sea": "c", "charlie": "c",
        "d": "d", "dee": "d", "delta": "d",
        "e": "e", "ee": "e", "echo": "e", "f": "f", "eff": "f", "foxtrot": "f",
        "g": "g", "gee": "g", "golf": "g", "h": "h", "aitch": "h", "hotel": "h"
    ]
    private static let ranks: [String: String] = [
        "one": "1", "two": "2", "too": "2", "to": "2", "three": "3",
        "four": "4", "for": "4", "five": "5", "six": "6", "seven": "7",
        "eight": "8", "ate": "8"
    ]
    private static let moveWords: Set<String> = [
        "move", "moves", "moved", "play", "plays", "played", "goes", "went", "going",
        "bring", "brings", "brought", "slide", "slides", "slid", "jump", "jumps", "jumped",
        "shift", "shifts", "shifted", "stepped", "nudged", "dropped", "pulled", "returned",
        "developed", "develops", "came", "sent", "hopped", "swung"
    ]
    private static let advanceWords: Set<String> = ["push", "pushes", "pushed", "advance", "advances", "advanced", "marched"]
    private static let captureWords: Set<String> = [
        "take", "takes", "took", "taken", "capture", "captures", "captured", "grabbed", "snagged",
        "ate", "picked", "won", "got", "recapture", "recaptures", "recaptured", "snapped", "snatched"
    ]
    private static let tradeWords: Set<String> = ["traded", "swapped", "exchanged", "trades", "swaps", "exchanges"]
    private static let protectionWords: Set<String> = ["protect", "protects", "protecting", "defend", "defends", "defending", "guard", "guards", "guarding", "cover", "covers", "covering"]
    private static let attackWords: Set<String> = ["attack", "attacked", "attacks", "attacking", "threaten", "threatens", "threatening", "threatened", "targeting", "aiming", "eyeing", "chasing", "chased", "forked", "pin", "pins", "pinning", "pinned"]
    private static let promotionWords: Set<String> = ["promote", "promotes", "promoted", "promotion", "underpromoted"]
    private static let uncertainWords: Set<String> = [
        "not", "don't", "didn't", "maybe", "could", "might", "or", "should", "would", "if", "can",
        "isn't", "wasn't", "weren't", "hasn't", "haven't", "won't", "can't", "cannot", "couldn't",
        "shouldn't", "wouldn't", "never", "probably", "perhaps", "what", "why", "where", "whether", "will", "gonna",
        "could've", "would've", "should've", "might've"
    ]
    private static let filler: Set<String> = [
        "oh", "okay", "ok", "so", "well", "you", "they", "he", "she", "your", "their", "the", "it",
        "this", "that", "a", "an", "just", "did", "my", "as", "to", "from", "yeah", "white", "black"
    ]
    private static let clarification = Question(prompt: "Add a detail or use the board.")
    // Plans, habits, near misses and unchanged positions aren't move reports.
    private static let nonMovePhrases = [
        ["going", "to"], ["about", "to"], ["plan", "to"], ["planning", "to"],
        ["want", "to"], ["wanted", "to"], ["thinking", "of"], ["thinking", "about"],
        ["used", "to"], ["thought", "about"], ["you'll"], ["you'd"], ["they'll"], ["let's"],
        ["almost"], ["nearly"], ["still"], ["always"], ["usually"], ["normally"]
    ]
    private static let contractions: [String: String] = {
        let words = uncertainWords.filter { $0.contains("'") } + ["you've", "that's", "you're", "i've", "i'm", "let's"]
        return Dictionary(uniqueKeysWithValues: words.map { ($0.replacingOccurrences(of: "'", with: ""), $0) })
    }()

    static let vocabulary = PieceKind.allCases.map(\.name) + [
        "kingside castle", "queenside castle", "en passant", "same pawn", "pawn up again", "one square",
        "two squares", "king pawn", "queen pawn", "toward the center", "the other knight",
        "you mirrored me", "you took it back", "inward", "outward", "recaptured", "repeat", "played", "stop listening"
    ]

    static func words(_ text: String) -> [String] {
        text.lowercased().replacingOccurrences(of: "’", with: "'")
            .split { !$0.isASCII || (!($0.isLetter || $0.isNumber) && $0 != "=" && $0 != "'") }
            .map(String.init)
    }

    // Speech recognition often collapses “knight is” to “knight’s”. Keep a
    // possessive before another piece name, as in “king’s bishop pawn”.
    private static func descriptionWords(_ text: String) -> [String] {
        var tokens = words(text).map { contractions[$0] ?? $0 }
        for i in tokens.indices where tokens[i].hasSuffix("'s") {
            let noun = String(tokens[i].dropLast(2))
            guard kind(noun) != nil else { continue }
            let next = tokens.dropFirst(i + 1).first
            if next.flatMap(kind) == nil && next != "side" { tokens[i] = noun }
        }
        // A leading victim may be resumed by “it”: “There goes my rook,
        // your bishop took it.” Parse the two owners as separate noun phrases.
        if let mine = tokens.firstIndex(of: "my"),
           let yours = tokens[(mine + 1)...].firstIndex(of: "your"),
           let take = tokens[(yours + 1)...].firstIndex(where: captureWords.contains),
           tokens.dropFirst(take + 1).first == "it",
           tokens[mine..<yours].contains(where: { kind($0) != nil }),
           tokens[yours..<take].contains(where: { kind($0) != nil }),
           !tokens.contains(where: uncertainWords.contains) {
            tokens = Array(tokens[yours...take]) + tokens[mine..<yours] + tokens.dropFirst(take + 2)
        }
        if let right = tokens.firstIndex(of: "right"), tokens.dropFirst(right + 1).first == "back" {
            tokens.remove(at: right)
        }
        return tokens
    }

    // Retain the recognizer's "night" spelling only with evidence of chess.
    // A time reference can otherwise sound like a direction or capture.
    private static func nightIsPiece(_ tokens: [String], answering: Bool) -> Bool {
        guard let i = tokens.firstIndex(where: { $0 == "night" || $0 == "nights" }) else { return true }
        if answering && tokens.count == 1 { return true }
        let before = tokens[..<i]
        let after = tokens[(i + 1)...]
        if before.last == "all" || after.first == "off" || after.first == "before" { return false }
        if tokens.contains(where: {
            ($0 != "night" && $0 != "nights" && kind($0) != nil) || attackWords.contains($0) ||
                protectionWords.contains($0) || ["checkmate", "mate", "mated", "check"].contains($0)
        }) { return true }
        if after.contains(where: ["inward", "inside", "rim", "edge", "center", "centre", "middle", "forward"].contains) {
            return true
        }
        if let last = before.last, ["my", "your", "their", "left", "right", "other", "same"].contains(last) {
            return tokens.contains(where: { moveWords.contains($0) || captureWords.contains($0) })
        }
        return false
    }

    static func hints(for position: Position) -> [String] {
        var squares: Set<Square> = []
        let moves = position.legalMoves()
        for move in moves {
            squares.insert(move.from)
            squares.insert(move.to)
        }
        return vocabulary + squares.map(\.name).sorted()
    }

    static func resolve(
        _ text: String, in context: Context, answering question: Question? = nil
    ) -> Resolution {
        var tokens = descriptionWords(text)
        if tokens.starts(with: ["it", "was"]) { tokens.removeFirst(2) }
        guard !tokens.isEmpty, nightIsPiece(tokens, answering: question != nil) else { return .unrelated }
        let position = context.position
        let locations = squares(in: tokens)
        let uncertain = tokens.contains(where: uncertainWords.contains) || text.contains("?")
        if tokens.indices.contains(where: { i in nonMovePhrases.contains { tokens[i...].starts(with: $0) } }) {
            return .unrelated
        }
        if ["yes", "yeah", "correct", "no", "okay"].contains(tokens.joined(separator: " ")) {
            return .unrelated
        }
        if tokens.dropFirst().first == "you", let first = tokens.first,
           ["did", "are", "do", "have", "were", "had"].contains(first) { return .unrelated }
        let corrected = ["actually", "instead", "meant"].contains(where: tokens.contains)
        let notation = tokens.count == 1 && tokens[0].wholeMatch(of: #/[kqnbr]?[a-h]?[1-8]?x?[a-h][1-8](?:=?[qrbn])?/#) != nil

        if let question, !corrected, !uncertain, locations.count < 2,
           !(notation && tokens[0].count > 2),
           let answer = followUp(tokens, locations: locations.map(\.square), question: question, in: context) {
            return answer
        }

        let legal = position.legalMoves()
        let castle = tokens.contains(where: ["castle", "castles", "castled", "castling"].contains)
        let castleNotation = text.lowercased().trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
        if castle || ["o-o", "o-o-o", "0-0", "0-0-0"].contains(castleNotation) {
            guard !uncertain else { return .clarify(clarification) }
            if castle {
                guard !tokens.contains(where: ["i", "i'm", "i've", "my", "we", "our"].contains) else { return .unrelated }
                // A bare noun in "I like that castle" isn't a declaration.
                let modifiers = ["short", "long", "king", "queen", "kingside", "queenside", "side", "castle", "castling", "castles"]
                let declared = tokens.contains("castled") || tokens.starts(with: ["you're", "castling"]) ||
                    (tokens.contains("castles") && tokens.contains(where: ["white", "black", "he", "she"].contains))
                guard declared ||
                        tokens.allSatisfy(modifiers.contains) else { return .unrelated }
            }
            let wing = castleWing(tokens) ?? (castleNotation == "o-o-o" || castleNotation == "0-0-0" ? 2 :
                                              (castleNotation == "o-o" || castleNotation == "0-0" ? 6 : nil))
            return match(legal.filter { isCastle($0, in: position) && (wing == nil || $0.to.file == wing) }, in: context)
        }
        if notation {
            guard !uncertain else { return .clarify(question ?? clarification) }
            return match(legal.filter { notationMatches(tokens[0], move: $0, in: position) },
                         in: context, suggest: tokens[0].count == 2)
        }

        let description = Description(tokens: tokens, locations: locations)
        let hasPiece = description.mover != nil || description.target != nil
        let hasAction = description.hasAction || !locations.isEmpty
        guard hasAction || hasPiece || (question != nil && description.hasConstraint) else { return .unrelated }
        if !hasPiece && !description.isComplete && locations.isEmpty && question == nil { return .unrelated }
        if question != nil && !hasPiece && locations.isEmpty && !description.isComplete {
            // "It went up" and "you moved it" can otherwise silently choose a
            // capture while waiting for a detail. A bare direction or a measured
            // step can still answer a movement question.
            if tokens.contains("it") && description.stepCount == nil { return .unrelated }
            if tokens.suffix(2).elementsEqual(["middle", "one"]) { return .unrelated }
        }
        guard !uncertain, locations.count <= 2 else {
            return .clarify(question ?? clarification)
        }
        guard description.moverOwner?.side(in: position) != position.turn.other else {
            return .clarify(question ?? clarification)
        }

        let pending = question?.moves ?? []
        let answering = !corrected && locations.count < 2 && !pending.isEmpty
        // Direction and piece words occur in ordinary conversation. Accept them
        // alone as short details, but don't mine a longer sentence for one.
        if locations.isEmpty && !description.isComplete {
            let allowed = ["out", "in", "sideways", "across", "board", "straight", "side", "from", "towards", "toward", "back", "nearer", "farther",
                           "dark", "light", "squared", "square", "left", "right", "leftmost", "rightmost",
                           "queen's", "king's", "kingside", "queenside", "inward", "outward", "edge",
                           "middle", "center", "centre", "inside", "outside", "forward", "ahead", "up", "rim",
                           "steps", "step", "squares", "spaces", "space", "other", "only", "file"]
            let stray = tokens.contains {
                !allowed.contains($0) && !moveWords.contains($0) && !advanceWords.contains($0) &&
                    !filler.contains($0) && kind($0) == nil && rank($0) == nil && files[$0] == nil
            }
            if stray {
                guard hasPiece && tokens.contains(where: moveWords.contains) else { return .unrelated }
                if answering { return .unrelated }
            }
        }
        let scoped = answering ? pending : legal
        let candidates = scoped.filter { description.matches($0, in: context) }
        if description.reusesPiece && context.previousMover(of: description.mover) == nil &&
            description.from == nil && description.sourceFile == nil {
            if description.mover == .pawn && !context.recentMoves.contains(where: { $0.piece.side == position.turn }) {
                let advanced = candidates.filter { $0.from.row != position.turn.backRank + position.turn.pawnStep }
                if Set(advanced.map(\.from)).count == 1 { return match(advanced, in: context, suggest: true) }
            }
            return .clarify(question ?? clarification)
        }
        if description.recaptures && context.previousReply?.captured == nil {
            return .clarify(question ?? clarification)
        }
        if description.takesPreviousPiece && context.previousReply == nil {
            return .clarify(question ?? clarification)
        }
        if !description.hasConstraint { return .unrelated }
        if legal.count == 1 && candidates.count == 1 && hasPiece &&
            tokens.joined(separator: " ").hasSuffix(" had to move") {
            return .move(candidates[0])
        }
        if answering {
            guard !candidates.isEmpty, candidates.count < pending.count else { return .unrelated }
            return match(candidates, in: context, suggest: description.isInferred)
        }
        let unparsedWording = tokens.contains { !filler.contains($0) && $0 != "out" && !moveWords.contains($0) && kind($0) == nil }
        if !description.isComplete && unparsedWording && !description.origin.isSpecified {
            guard hasPiece else { return .unrelated }
            return .interpret(candidates)
        }
        return match(candidates, in: context, suggest: description.isInferred || !description.isComplete)
    }

    static func resolve(
        _ text: String, alternatives: [String], in context: Context, answering question: Question?
    ) -> Resolution {
        let primary = resolve(text, in: context, answering: question)
        // An unrelated primary transcript must never become a move from background speech.
        guard let move = primary.suggestedMove else { return primary }
        var choices = [move]
        for text in alternatives {
            let alternative = resolve(text, in: context, answering: question)
            if let other = alternative.suggestedMove, !choices.contains(other) {
                choices.append(other)
            } else if case .clarify(let conflict) = alternative, !conflict.moves.contains(move) {
                for other in conflict.moves where !choices.contains(other) { choices.append(other) }
            }
        }
        return choices.count > 1 ? .clarify(clarify(choices, in: context)) : primary
    }

    private static func match(_ moves: [Move], in context: Context, suggest: Bool = false) -> Resolution {
        if moves.count == 1, let move = moves.first { return suggest ? .suggest(move) : .move(move) }
        return .clarify(clarify(moves, in: context))
    }

    private static func followUp(
        _ tokens: [String], locations: [Square], question: Question, in context: Context
    ) -> Resolution? {
        guard let focus = question.focus, !question.moves.isEmpty else { return nil }
        let short = tokens.filter { !["the", "that", "just", "only"].contains($0) }
        let phrase = short.joined(separator: " ")
        let ordinals = ["first", "second", "third", "fourth", "fifth", "sixth", "seventh"]
        if let first = short.first, let index = ordinals.firstIndex(of: first),
           (short.count == 1 || short == [first, "one"]), question.options.indices.contains(index) {
            return choose(question.options[index], in: context)
        }
        if let option = question.options.first(where: { $0.label == phrase || $0.label + " one" == phrase }) {
            return choose(option, in: context)
        }

        func narrow(_ predicate: (Move) -> Bool) -> Resolution {
            let selected = question.moves.filter(predicate)
            guard !selected.isEmpty && selected.count < question.moves.count else { return .clarify(question) }
            return match(selected, in: context)
        }
        // Compare only the outstanding candidates, from the moving side.
        let comparison = short.starts(with: ["you", "went"]) ? short.dropFirst(2) : short[...]
        if ["bigger jump forward", "longer jump forward", "farther forward", "further forward",
            "shorter jump forward", "smaller jump forward"].contains(comparison.joined(separator: " ")) {
            let shorter = ["shorter", "smaller"].contains(comparison.first ?? "")
            func forward(_ move: Move) -> Int { (move.to.row - move.from.row) * context.position.turn.pawnStep }
            let distances = question.moves.map(forward).filter { $0 > 0 }
            if let distance = shorter ? distances.min() : distances.max() {
                return narrow { forward($0) == distance }
            }
        }
        if let square = locations.first, !tokens.contains(where: moveWords.contains) {
            let origin = tokens.contains("from") || (!tokens.contains("to") && focus == .origin)
            return narrow { (origin ? $0.from : $0.to) == square }
        }
        if let file = namedFile(in: tokens), !tokens.contains(where: moveWords.contains), steps(in: tokens) == nil {
            return narrow { $0.from.file == file }
        }
        switch focus {
        case .promotion:
            if short.count == 1 || (short.count == 2 && ["a", "to"].contains(short[0])),
               let piece = short.last.flatMap(kind), PieceKind.promotions.contains(piece) {
                return narrow { $0.promotion == piece }
            }
        case .castle:
            if short.count == 1 || (short.count == 2 && ["side", "castle"].contains(short[1])),
               let wing = castleWing(tokens) { return narrow { $0.to.file == wing } }
        case .distance:
            if let first = short.first, !["to", "too", "ate", "for"].contains(first),
               short.count == 1 || (short.count == 2 && ["step", "steps", "square", "squares", "space", "spaces"].contains(short[1])),
               let count = rank(first) {
                return narrow { positionDistance($0, in: context) == count }
            }
        case .origin, .destination:
            if let first = short.first, ["left", "right", "leftmost", "rightmost"].contains(first),
               short.count <= 2, short.count == 1 || short.last == "one" || short.last.flatMap(kind) != nil {
                if let noun = short.last.flatMap(kind),
                   !question.moves.contains(where: { context.position[$0.from]?.kind == noun }) { return .unrelated }
                let left = first.hasPrefix("left")
                let files = question.moves.map { focus == .origin ? $0.from.file : $0.to.file }
                let facing = context.facing ?? context.position.turn.other
                let file = left == (facing == .white) ? files.min() : files.max()
                return narrow { (focus == .origin ? $0.from.file : $0.to.file) == file }
            }
        case .capture, .piece: break
        }
        return nil
    }

    private struct Description {
        let mover: PieceKind?
        let moverOwner: Owner?
        let target: PieceKind?
        let targetOwner: Owner?
        let origin: PieceLocation
        let victim: PieceLocation
        let from: Square?
        let to: Square?
        let sourceFile: Int?
        let promotion: PieceKind?
        let directions: [Direction]
        let stepCount: Int?
        let countedRows: Bool
        let captures: Bool
        let recaptures: Bool
        let enPassant: Bool
        let takesPreviousPiece: Bool
        let checks: Bool
        let mates: Bool
        let blocksCheck: Bool
        let mirrors: Bool
        let defends: Bool
        let attacksTarget: Bool
        let pins: Bool
        let isInferred: Bool
        let refersToLastTarget: Bool
        let backsUpLastPiece: Bool
        let reusesPiece: Bool
        let changesPiece: Bool
        let hasAction: Bool
        let isComplete: Bool

        var isStrategic: Bool { defends || attacksTarget }
        var hasConstraint: Bool {
            mover != nil || from != nil || to != nil || sourceFile != nil || !directions.isEmpty || stepCount != nil ||
                captures || checks || blocksCheck || isStrategic || reusesPiece || promotion != nil || mirrors || origin.isSpecified
        }

        init(tokens: [String], locations: [(square: Square, index: Int)]) {
            let sacrifice = tokens.indices.first { i in
                ["gave", "giving", "give"].contains(tokens[i]) &&
                    tokens.dropFirst(i + 1).first == "up" && tokens.dropFirst(i + 2).contains("for")
            }
            let trade = tokens.firstIndex(where: tradeWords.contains) ?? sacrifice
            let take = trade ?? tokens.indices.first { i in
                guard captureWords.contains(tokens[i]) else { return false }
                // “Got it” is common background speech. “Got my knight” names a victim.
                if ["got", "picked", "won"].contains(tokens[i]) {
                    if tokens[(i + 1)...].first == "taken" { return false }
                    if tokens[i] == "got", ["you've", "have", "has"].contains(tokens[..<i].last ?? "") { return false }
                    return tokens[(i + 1)...].contains(where: { kind($0) != nil })
                }
                return true
            }
            let pair = trade.flatMap { i in tokens[(i + 1)...].firstIndex(of: "for") }
            let backing = tokens.indices.first { tokens[$0...].starts(with: ["backing", "it", "up"]) }
            let protect = tokens.firstIndex(where: protectionWords.contains) ?? backing
            let attack = tokens.firstIndex(where: attackWords.contains)
            let promote = tokens.firstIndex(where: promotionWords.contains)
            let check = tokens.firstIndex(where: ["check", "checks", "checked", "checking", "checkmate"].contains)
            let mate = tokens.lastIndex(of: "mate")
            let instrument = (take ?? check ?? mate).flatMap { capture in
                tokens.dropFirst(capture + 1).firstIndex { word in
                    // “By my king” locates a victim. “Was taken by” names a mover.
                    ["with", "using"].contains(word) || (word == "by" && tokens[..<capture].contains(where: ["was", "were", "got", "been"].contains))
                }
            }.flatMap { index in
                tokens.dropFirst(index + 1).contains(where: { kind($0) != nil }) ? index : nil
            }
            let effectStart = [take, protect, attack, promote].compactMap { $0 }.min() ?? tokens.endIndex
            let targetEnd = [instrument, promote].compactMap { $0 }.min() ?? tokens.endIndex
            let effect = [take, protect, attack].compactMap { $0 }.min()
            let before = tokens[..<effectStart]
            let after = effect.map { tokens.dropFirst($0 + 1).prefix(targetEnd > $0 ? targetEnd - $0 - 1 : 0) }
            let weapon = instrument.map { tokens.dropFirst($0 + 1) }
            let passive = take != nil && instrument != nil && before.contains(where: ["was", "were", "been", "got"].contains)
            let exchanged = trade.map { tokens[($0 + (sacrifice == $0 ? 2 : 1))..<(pair ?? tokens.endIndex)] }
            let actor = exchanged ?? weapon ?? before
            let object = pair.map { tokens[($0 + 1)...] } ?? (passive ? before : (after ?? tokens[tokens.endIndex...]))
            let actorPiece = pieceMention(in: actor)
            let mirror = tokens.firstIndex(where: ["mirrored", "copied", "matched", "mirroring", "copying"].contains)
            let copied = mirror.map { i in
                let rest = tokens[(i + 1)...]
                return rest.elementsEqual(["me"]) || rest.elementsEqual(["my", "move"]) ||
                    (rest.first == "my" && rest.last == "move" && rest.count == 3 && actorPiece.kind != nil)
            } ?? false
            mirrors = copied || tokens.suffix(4).elementsEqual(["same", "move", "as", "me"]) ||
                tokens.suffix(4).elementsEqual(["same", "opening", "as", "me"])
            mover = actorPiece.kind
            let firstPerson = before.contains(where: ["i", "i'll", "i'd", "i'm", "i've"].contains)
            moverOwner = firstPerson ? .player : (mirrors ? nil : actorPiece.owner)
            origin = actorPiece.location
            let targetPiece = pieceMention(in: object)
            target = targetPiece.kind
            targetOwner = targetPiece.owner
            victim = targetPiece.location
            promotion = promote.flatMap { tokens.dropFirst($0 + 1).compactMap(kind).first }
            // Accept “took it back”, but don't treat “take it easy” as a capture.
            let reference = after.map {
                $0.elementsEqual(["it"]) || $0.elementsEqual(["back"]) || $0.elementsEqual(["it", "back"])
            } ?? false
            let asksCapture = take != nil && (target != nil || mover != nil ||
                (reference && !tokens.contains("take")) || tokens.contains("recaptured") || tokens == ["capture"])
            enPassant = tokens.contains("passant")
            captures = asksCapture || enPassant
            recaptures = captures && ((after?.contains("back") ?? false) ||
                tokens.contains(where: ["recapture", "recaptures", "recaptured"].contains))
            takesPreviousPiece = captures && target == nil && (after?.contains("it") ?? false)
            let statesMate = mate.map { i in
                ["that's", "it's", "is", "and", "for", "check"].contains(tokens[..<i].last ?? "") ||
                    tokens[(i + 1)...].first == "with"
            } ?? false
            mates = tokens.contains("checkmate") || (tokens.contains("mated") && tokens.contains("me")) || statesMate
            blocksCheck = check != nil && tokens.contains(where: ["block", "blocks", "blocked", "blocking"].contains)
            checks = mates || (!blocksCheck && check != nil && (tokens.count == 1 || mover != nil || tokens.last == "me" ||
                (tokens.last == "check" && tokens.contains(where: ["me", "give", "gives", "gave"].contains))))
            backsUpLastPiece = backing != nil && mover != nil
            defends = protect != nil && (target != nil || backsUpLastPiece)
            attacksTarget = attack != nil && target != nil
            pins = tokens.contains(where: ["pin", "pins", "pinned", "pinning"].contains) && attacksTarget
            // An intention is weaker evidence than a new, observable board fact.
            let statedEffect = tokens.contains(where: [
                "attacks", "attacking", "threatens", "threatening", "targeting", "aiming", "eyeing", "chasing", "backing",
                "chased", "protects", "protecting", "defends", "defending", "guards", "guarding", "covers", "covering"
            ].contains)
            isInferred = (defends || attacksTarget) && !pins && !statedEffect
            refersToLastTarget = (defends || attacksTarget) && object.contains("that") && !victim.isSpecified
            let same = mover != nil && tokens.contains(where: ["same", "again", "another", "further", "farther"].contains)
            let subject = before.contains(where: ["you", "they", "he", "she"].contains)
            let moved = before.contains(where: moveWords.contains) || before.contains(where: advanceWords.contains)
            let pronoun = before.contains("it") && (mover == nil || effect == nil) &&
                (mover != nil || take != nil || (subject && moved))
            let actorStart = actor.firstIndex { kind($0) != nil }
            let article = actorStart.flatMap { $0 > actor.startIndex ? actor[$0 - 1] : nil }
            changesPiece = article.map { ["another", "other", "different"].contains($0) } ?? false
            reusesPiece = !changesPiece && (pronoun || (same && article != "a" && article != "an"))
            directions = Direction.constraints(in: before, origin: origin, recapturing: recaptures)
            stepCount = steps(in: tokens)
            countedRows = tokens.contains(where: ["forward", "ahead", "back", "up"].contains)
            sourceFile = namedFile(in: Array(actor)) ?? (origin.files.count == 1 ? origin.files.first : nil)
            let sole = locations.count == 1 ? locations.first : nil
            let fromOnly = sole.map { location in
                let prefix = tokens[..<location.index]
                return prefix.last == "from" || (take.map { location.index < $0 } ?? false) ||
                    (instrument.map { location.index > $0 } ?? false)
            } ?? false
            from = locations.count >= 2 ? locations.first?.square : (fromOnly ? sole?.square : nil)
            to = fromOnly ? nil : locations.last?.square
            let strategic = defends || attacksTarget
            hasAction = tokens.contains(where: moveWords.contains) || !directions.isEmpty || captures ||
                checks || blocksCheck || strategic || promote != nil || mirrors || (mover == .pawn && stepCount != nil)
            isComplete = (to != nil && (hasAction || locations.count == 2 || tokens.contains("to"))) ||
                captures || checks || blocksCheck || strategic || mirrors || (!directions.isEmpty && (mover != nil || reusesPiece)) ||
                (hasAction && (from != nil || sourceFile != nil || (reusesPiece && mover != nil) || promotion != nil ||
                    (mover != nil && (origin.isSpecified || stepCount != nil))))
        }

        func matches(_ move: Move, in context: Context) -> Bool {
            let position = context.position
            guard let piece = position[move.from], mover == nil || mover == piece.kind,
                  origin.matches(move.from, in: context),
                  from == nil || from == move.from, to == nil || to == move.to,
                  sourceFile == nil || sourceFile == move.from.file,
                  promotion == nil || promotion == move.promotion,
                  stepCount == nil || stepCount == (countedRows ? abs(move.from.row - move.to.row) : distance(move)) else { return false }

            if mirrors {
                guard let last = context.previousReply, last.piece.kind == piece.kind,
                      last.move.from.file == move.from.file, last.move.from.row + move.from.row == 7,
                      last.move.to.file == move.to.file, last.move.to.row + move.to.row == 7,
                      last.move.promotion == move.promotion,
                      last.captured?.kind == position.capturedPiece(by: move)?.kind else { return false }
            }
            if let previous = context.previousMover(of: mover) {
                if reusesPiece && from == nil && sourceFile == nil && previous.move.to != move.from { return false }
                if changesPiece && previous.move.to == move.from { return false }
            }
            guard directions.allSatisfy({ $0.matches(move, piece: piece, in: context, allowsCapture: captures) }) else {
                return false
            }
            if captures {
                let square = position[move.to] == nil ? Square(move.from.row * 8 + move.to.file) : move.to
                guard let captured = position.capturedPiece(by: move), target == nil || captured.kind == target,
                      victim.matches(square, in: context),
                      targetOwner == nil || targetOwner?.side(in: position) == captured.side else { return false }
                if enPassant && position[move.to] != nil { return false }
                if recaptures && context.previousReply?.move.to != move.to { return false }
                if takesPreviousPiece && context.previousReply?.move.to != move.to &&
                    !(position[move.to] == nil && move.to == position.enPassant &&
                      context.previousReply?.move.to == Square(move.from.row * 8 + move.to.file)) { return false }
            }
            if blocksCheck && (piece.kind == .king || position.capturedPiece(by: move) != nil ||
                               !position.inCheck(position.turn)) { return false }
            if checks || isStrategic {
                let next = position.after(move)
                if checks && !next.inCheck(position.turn.other) { return false }
                if mates && !next.legalMoves().isEmpty { return false }
                if isStrategic {
                    let side = defends ? position.turn : position.turn.other
                    let backedUp = backsUpLastPiece ? context.previousMover(of: nil) : nil
                    guard let target = target ?? backedUp?.resultingPiece.kind else { return false }
                    guard targetOwner == nil || targetOwner?.side(in: position) == side else { return false }
                    guard next.board.indices.contains(where: { index in
                        let square = Square(index)
                        if backsUpLastPiece && backedUp?.move.to != square { return false }
                        guard next[square] == Piece(side: side, kind: target), victim.matches(square, in: context),
                              attacks(square, from: move.to, in: next) else { return false }
                        if refersToLastTarget {
                            let previous = defends ? context.previousMover(of: target) : context.previousReply
                            if let previous, previous.resultingPiece.kind == target, previous.move.to != square { return false }
                        }
                        let alreadyAttacked = attacks(square, from: move.from, in: position)
                        if pins {
                            return pinsPiece(at: square, from: move.to, in: next) &&
                                !(alreadyAttacked && pinsPiece(at: square, from: move.from, in: position))
                        }
                        return isInferred || !alreadyAttacked
                    }) else { return false }
                }
            }
            return true
        }
    }

    private enum Owner {
        case player, opponent, color(Side)

        func side(in position: Position) -> Side {
            switch self {
            case .player: position.turn.other
            case .opponent: position.turn
            case .color(let side): side
            }
        }
    }

    // Read “king's knight pawn” as one noun phrase. The last noun names the piece.
    private static func pieceMention(
        in tokens: ArraySlice<String>
    ) -> (kind: PieceKind?, owner: Owner?, location: PieceLocation) {
        var index = tokens.firstIndex { kind($0) != nil }
        while let current = index {
            var next = current + 1
            if next < tokens.endIndex && tokens[next] == "side" {
                next += 1
                if next == tokens.endIndex { index = nil; break }
            }
            guard next < tokens.endIndex, kind(tokens[next]) != nil else { break }
            index = next
        }
        let piece = index.flatMap { kind(tokens[$0]) }
        let prefix = tokens[..<(index ?? tokens.endIndex)]
        let suffix = tokens[(index.map { $0 + 1 } ?? tokens.endIndex)...]
        let owner = prefix.suffix(5).reversed().compactMap { token -> Owner? in
            switch token {
            case "my", "our": .player
            case "your", "their", "opponent's": .opponent
            case "white": .color(.white)
            case "black": .color(.black)
            default: nil
            }
        }.first
        return (piece, owner, PieceLocation(piece, prefix: prefix, suffix: suffix))
    }

    // Chess wings do not rotate. Left and right refer to the current view of the board.
    private struct PieceLocation {
        var files = Set(0..<8)
        var dark: Bool?
        var flank: String?
        var behind: PieceKind?
        var adjacent: PieceKind?

        var isSpecified: Bool { files.count < 8 || dark != nil || flank != nil || behind != nil || adjacent != nil }

        init(_ piece: PieceKind?, prefix: ArraySlice<String>, suffix: ArraySlice<String>) {
            let labels = prefix.suffix(3)
            if piece == .pawn, suffix.contains("front"), let of = suffix.firstIndex(of: "of") {
                // “King pawn” names the file. “In front of your king” follows a castled king.
                behind = suffix[(of + 1)...].prefix(3).compactMap(kind).last
            }
            if let near = suffix.firstIndex(where: ["next", "beside", "by", "near"].contains) {
                adjacent = suffix[(near + 1)...].prefix(3).compactMap(kind).first
            }
            let royal = labels.last(where: ["king", "king's", "kings", "kingside", "queen", "queen's", "queens", "queenside"].contains)
            if let royal {
                files = royal.hasPrefix("k") ? Set(4...7) : Set(0...3)
            }
            if piece == .pawn {
                if labels.contains(where: ["rook", "rook's", "rooks"].contains) { files.formIntersection([0, 7]) }
                else if labels.contains(where: ["knight", "knight's", "knights", "night"].contains) { files.formIntersection([1, 6]) }
                else if labels.contains(where: ["bishop", "bishop's", "bishops"].contains) { files.formIntersection([2, 5]) }
                else if labels.contains(where: ["center", "middle", "centre", "central"].contains) ||
                            (royal != nil && royal?.hasSuffix("side") == false && !labels.contains("side")) {
                    files.formIntersection([3, 4])
                }
            }
            if piece == .bishop {
                if labels.contains("dark") { dark = true }
                if labels.contains("light") { dark = false }
            }
            let sides = ["left", "right", "leftmost", "rightmost"]
            flank = prefix.suffix(2).last(where: sides.contains)
            if suffix.starts(with: ["on", "the"]) || suffix.starts(with: ["from", "the"]) {
                if suffix.dropFirst(2).first == "far", let side = suffix.dropFirst(3).first, ["left", "right"].contains(side) {
                    flank = side + "most"
                } else {
                    flank = suffix.prefix(3).last(where: sides.contains) ?? flank
                }
            }
        }

        func matches(_ square: Square, in context: Context) -> Bool {
            guard files.contains(square.file) else { return false }
            let onDarkSquare = !(square.row + square.file).isMultiple(of: 2)
            if let dark, dark != onDarkSquare { return false }
            if let behind, let pawn = context.position[square] {
                guard let anchor = square.offset(-pawn.side.pawnStep, 0),
                      context.position[anchor] == Piece(side: pawn.side, kind: behind) else { return false }
            }
            if let adjacent, let piece = context.position[square] {
                guard context.position.board.indices.contains(where: { index in
                    let anchor = Square(index)
                    return context.position[anchor] == Piece(side: piece.side, kind: adjacent) &&
                        max(abs(anchor.file - square.file), abs(anchor.row - square.row)) == 1
                }) else { return false }
            }
            guard let flank, let piece = context.position[square] else { return true }
            let low = flank.hasPrefix("left") == ((context.facing ?? context.position.turn.other) == .white)
            let sameKind = context.position.board.indices.compactMap {
                context.position[Square($0)] == piece ? Square($0).file : nil
            }
            if !flank.hasSuffix("most"), sameKind.count != 2 { return low == (square.file < 4) }
            return square.file == (low ? sameKind.min() : sameKind.max())
        }
    }

    private enum Direction {
        case forward, back, left, right, sideways, straight, diagonal, inward, outward, center, rim, corner

        // Independent clues can constrain different axes of the same move.
        static func constraints(in tokens: ArraySlice<String>, origin: PieceLocation, recapturing: Bool) -> [Self] {
            var result: [Self] = []
            if !recapturing && tokens.contains(where: ["back", "backward", "backwards", "retreat", "retreated", "retreats", "returned"].contains) {
                result.append(.back)
            }
            if tokens.contains(where: ["up", "forward", "forwards", "ahead"].contains) || tokens.contains(where: advanceWords.contains) {
                result.append(.forward)
            }
            for (word, direction) in [("left", Self.left), ("right", Self.right)] {
                let mentions = tokens.indices.filter { i in
                    tokens[i] == word && !(word == "right" && tokens[(i + 1)...].first == "now")
                }
                let namesOrigin = origin.flank?.hasPrefix(word) == true
                if mentions.count > (namesOrigin ? 1 : 0) { result.append(direction) }
            }
            if tokens.contains("sideways") { result.append(.sideways) }
            if tokens.contains("straight") { result.append(.straight) }
            if tokens.contains(where: ["diagonally", "diagonal"].contains) { result.append(.diagonal) }
            if tokens.contains(where: ["rim", "edge"].contains) { result.append(.rim) }
            if tokens.contains("corner") { result.append(.corner) }
            if tokens.contains(where: ["inward", "inwards", "inside"].contains) { result.append(.inward) }
            if tokens.contains(where: ["outward", "outwards", "outside"].contains) { result.append(.outward) }
            if let middle = tokens.lastIndex(where: ["center", "centre", "middle"].contains),
               !tokens[(middle + 1)...].contains(where: { kind($0) != nil }) ||
                tokens[(middle + 1)...].first == "with" {
                result.append(tokens[..<middle].contains(where: ["toward", "towards"].contains) ? .inward : .center)
            }
            return result
        }

        func matches(_ move: Move, piece: Piece, in context: Context, allowsCapture: Bool) -> Bool {
            let row = move.to.row - move.from.row
            let file = move.to.file - move.from.file
            let forward = row * piece.side.pawnStep
            let screenRight = file * ((context.facing ?? context.position.turn.other) == .white ? 1 : -1)
            switch self {
            case .forward: return forward > 0 && (piece.kind != .pawn || file == 0 || allowsCapture)
            case .back: return forward < 0
            case .left: return screenRight < 0
            case .right: return screenRight > 0
            case .sideways: return row == 0
            case .straight: return row == 0 || file == 0
            case .corner: return [0, 7].contains(move.to.row) && [0, 7].contains(move.to.file)
            case .diagonal: return abs(row) == abs(file)
            case .rim: return move.to.file == 0 || move.to.file == 7
            case .outward: return abs(2 * move.to.file - 7) >= abs(2 * move.from.file - 7)
            case .center:
                return (3...4).contains(move.to.file) && (3...4).contains(move.to.row)
            case .inward:
                if file == 0 { return (3...4).contains(move.to.file) && forward > 0 }
                return abs(2 * move.to.file - 7) < abs(2 * move.from.file - 7)
            }
        }
    }

    private static func isCastle(_ move: Move, in position: Position) -> Bool {
        position[move.from]?.kind == .king && abs(move.from.file - move.to.file) == 2
    }

    private static func castleWing(_ tokens: [String]) -> Int? {
        if tokens.contains(where: ["queenside", "queen", "long"].contains) { return 2 }
        if tokens.contains(where: ["kingside", "king", "short"].contains) { return 6 }
        return nil
    }

    private static func kind(_ text: String) -> PieceKind? {
        switch text {
        case "night", "nights", "horse", "horses", "knights": return .knight
        case "castle", "tower", "rooks": return .rook
        default: return PieceKind.allCases.first(where: { $0.name == text || $0.name + "s" == text })
        }
    }

    private static func positionDistance(_ move: Move, in context: Context) -> Int {
        context.position[move.from]?.kind == .knight ? abs(move.to.row - move.from.row) : distance(move)
    }

    private static func distance(_ move: Move) -> Int {
        max(abs(move.to.row - move.from.row), abs(move.to.file - move.from.file))
    }

    private static func rank(_ word: String) -> Int? {
        Int(ranks[word] ?? word).flatMap { (1...8).contains($0) ? $0 : nil }
    }

    private static func steps(in tokens: [String]) -> Int? {
        if tokens.contains("pawn"), tokens.contains("double") { return 2 }
        if tokens.contains("pawn"), tokens.contains("single") { return 1 }
        for index in tokens.indices.dropFirst() where ["square", "squares", "space", "spaces", "steps", "step", "forward", "ahead"].contains(tokens[index]) {
            let previous = tokens[index - 1]
            if ["a", "another", "single", "one", "1"].contains(previous) { return 1 }
            if previous != "to", previous != "for", let count = rank(previous) { return count }
        }
        if let last = tokens.last, !["to", "too", "for", "ate"].contains(last), let count = rank(last), tokens.count >= 2 {
            let previous = tokens[tokens.count - 2]
            if ["up", "forward", "back", "ahead", "pawn"].contains(previous) ||
                (tokens.contains("pawn") && moveWords.contains(previous)) { return count }
        }
        return nil
    }

    private static func namedFile(in tokens: [String]) -> Int? {
        for index in tokens.indices.dropFirst() {
            let previous = tokens[index - 1]
            guard let letter = files[previous]?.first, let file = "abcdefgh".firstIndex(of: letter) else { continue }
            if tokens[index] == "file" || (previous != "a" && previous != "be" && tokens[index] == "pawn") {
                return "abcdefgh".distance(from: "abcdefgh".startIndex, to: file)
            }
        }
        return nil
    }

    private static func squares(in words: [String]) -> [(square: Square, index: Int)] {
        var result: [(Square, Int)] = []
        var index = words.startIndex
        while index < words.endIndex {
            let token = words[index]
            if let compact = square(token) {
                result.append((compact, index))
            } else if let file = files[token], index + 1 < words.endIndex {
                let rankWord = words[index + 1]
                if token == "a", index + 2 < words.endIndex,
                   ["square", "squares", "step", "steps", "space", "spaces"].contains(words[index + 2]) {
                    index += 1
                    continue
                }
                if let splitSquare = square(file + (ranks[rankWord] ?? rankWord)) {
                    result.append((splitSquare, index))
                    index += 1
                }
            }
            index += 1
        }
        return result
    }

    private static func square(_ text: String) -> Square? {
        guard text.count == 2, let letter = text.first, let file = "abcdefgh".firstIndex(of: letter),
              let rank = text.last?.wholeNumberValue else { return nil }
        return Square(row: 8 - rank, file: "abcdefgh".distance(from: "abcdefgh".startIndex, to: file))
    }

    private static func notationMatches(_ notation: String, move: Move, in position: Position) -> Bool {
        guard let piece = position[move.from] else { return false }
        var text = notation.replacingOccurrences(of: "=", with: "")
        if let suffix = text.last, let promotion = PieceKind.promotions.first(where: { $0.letter.lowercased() == String(suffix) }) {
            guard move.promotion == promotion else { return false }
            text.removeLast()
        }
        guard text.suffix(2) == move.to.name else { return false }
        var prefix = String(text.dropLast(2))
        let takes = prefix.hasSuffix("x")
        if takes { prefix.removeLast() }
        if let letter = prefix.first, "kqnbr".contains(letter) {
            guard piece.kind.letter.lowercased() == String(letter) else { return false }
            prefix.removeFirst()
        } else if !prefix.isEmpty && piece.kind != .pawn {
            return false
        }
        let enPassant = piece.kind == .pawn && position.enPassant == move.to && move.from.file != move.to.file
        guard !takes || position[move.to] != nil || enPassant else { return false }
        return prefix.isEmpty || prefix == String(move.from.name.prefix(1)) || prefix == String(move.from.name.suffix(1)) || prefix == move.from.name
    }

    // The piece must be attacked along an unobstructed ray. A pin requires
    // another valuable piece behind it, not just an attack on the first one.
    private static func pinsPiece(at target: Square, from origin: Square, in position: Position) -> Bool {
        guard let mover = position[origin], [.bishop, .rook, .queen].contains(mover.kind),
              let victim = position[target] else { return false }
        let row = (target.row - origin.row).signum()
        let file = (target.file - origin.file).signum()
        var next = target.offset(row, file)
        while let square = next {
            if let anchor = position[square] {
                return anchor.side == victim.side && (anchor.kind == .king || anchor.kind.value > victim.kind.value)
            }
            next = square.offset(row, file)
        }
        return false
    }

    private static func attacks(_ target: Square, from: Square, in position: Position) -> Bool {
        guard let piece = position[from], target != from else { return false }
        let row = target.row - from.row
        let file = target.file - from.file
        let diagonal = abs(row) == abs(file)
        let straight = row == 0 || file == 0

        switch piece.kind {
        case .pawn: return row == piece.side.pawnStep && abs(file) == 1
        case .knight: return abs(row * file) == 2
        case .king: return max(abs(row), abs(file)) == 1
        case .bishop: guard diagonal else { return false }
        case .rook: guard straight else { return false }
        case .queen: guard diagonal || straight else { return false }
        }
        for step in 1..<max(abs(row), abs(file)) {
            if let square = from.offset(step * row.signum(), step * file.signum()), position[square] != nil { return false }
        }
        return true
    }
}
