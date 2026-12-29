import SwiftUI

enum Studio {
    static let canvas = Color(red: 0.080, green: 0.099, blue: 0.095)
    static let panel = Color(red: 0.126, green: 0.151, blue: 0.140)
    static let raised = Color(red: 0.164, green: 0.195, blue: 0.179)
    static let line = Color(red: 0.226, green: 0.266, blue: 0.240)
    static let ink = Color(red: 0.955, green: 0.952, blue: 0.903)
    static let muted = Color(red: 0.698, green: 0.741, blue: 0.675)
    static let green = Color(red: 0.746, green: 0.858, blue: 0.610)
    static let lightSquare = Color(red: 0.847, green: 0.872, blue: 0.730)
    static let darkSquare = Color(red: 0.347, green: 0.487, blue: 0.391)
    static let amber = Color(red: 0.994, green: 0.743, blue: 0.326)
}

struct PieceMark: View {
    let piece: Piece

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 100
            let transform = CGAffineTransform(scaleX: scale, y: scale).concatenating(
                CGAffineTransform(translationX: (size.width - scale * 100) / 2, y: (size.height - scale * 100) / 2)
            )
            let fill = piece.side == .white ? Color(red: 0.98, green: 0.95, blue: 0.86) : Color(red: 0.087, green: 0.137, blue: 0.132)
            let outline = piece.side == .white ? Color(red: 0.22, green: 0.26, blue: 0.21) : Color(red: 0.68, green: 0.73, blue: 0.59)
            let path = Self.silhouette(piece.kind)
            context.fill(path.applying(transform), with: .color(fill), style: FillStyle(eoFill: true))
            context.stroke(path.applying(transform), with: .color(outline), style: StrokeStyle(lineWidth: 2.5 * scale, lineCap: .round, lineJoin: .round))
            let definingLine = Self.details(piece.kind)
            context.stroke(definingLine.applying(transform), with: .color(outline.opacity(0.79)),
                           style: StrokeStyle(lineWidth: 2.6 * scale, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }

    private static func silhouette(_ kind: PieceKind) -> Path {
        Path { path in
            func move(_ x: CGFloat, _ y: CGFloat) { path.move(to: CGPoint(x: x, y: y)) }
            func line(_ x: CGFloat, _ y: CGFloat) { path.addLine(to: CGPoint(x: x, y: y)) }
            func quad(_ x: CGFloat, _ y: CGFloat, _ cx: CGFloat, _ cy: CGFloat) {
                path.addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: cx, y: cy))
            }
            func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
                path.addEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
            }
            switch kind {
            case .pawn:
                move(36, 61); quad(43, 43, 42, 54); quad(37, 31, 37, 39)
                quad(50, 18, 37, 18); quad(63, 31, 63, 18); quad(57, 43, 63, 39)
                quad(64, 61, 58, 54); quad(70, 67, 68, 65); line(66, 76); line(34, 76)
                line(30, 67); quad(36, 61, 32, 64); path.closeSubpath()
            case .knight:
                move(33, 74); quad(40, 60, 32, 68); quad(55, 43, 55, 51); quad(40, 47, 48, 43)
                line(28, 49); line(22, 42); line(28, 32); line(43, 23); line(44, 14); line(55, 22)
                quad(77, 45, 72, 25); quad(72, 74, 84, 61); path.closeSubpath()
            case .bishop:
                move(32, 64); quad(43, 51, 41, 61); quad(36, 40, 36, 46); quad(50, 19, 36, 31)
                quad(65, 40, 65, 31); quad(57, 51, 65, 47); quad(68, 64, 61, 60)
                line(64, 75); line(36, 75); path.closeSubpath(); circle(50, 15, 3.5)
            case .rook:
                move(31, 21); line(39, 21); line(39, 29); line(46, 29); line(46, 21)
                line(54, 21); line(54, 29); line(61, 29); line(61, 21); line(69, 21)
                line(69, 40); line(62, 46); line(61, 62); line(69, 70); line(65, 75); line(35, 75)
                line(31, 70); line(39, 62); line(38, 46); line(31, 40); path.closeSubpath()
            case .queen:
                move(25, 32); line(40, 45); line(50, 26); line(60, 45); line(75, 32)
                line(68, 59); quad(68, 66, 65, 63); line(63, 75); line(37, 75)
                line(32, 66); quad(32, 59, 35, 63); path.closeSubpath()
                circle(24, 26, 3.8); circle(50, 20, 4.2); circle(76, 26, 3.8)
            case .king:
                move(34, 76); line(30, 67); quad(36, 60, 31, 62); line(28, 44)
                quad(31, 33, 23, 35); quad(49, 40, 41, 28); quad(69, 33, 59, 28)
                quad(72, 44, 77, 35); line(64, 60); quad(70, 67, 68, 61); line(66, 76); path.closeSubpath()
                move(46, 13); line(54, 13); line(54, 19); line(60, 19); line(60, 26); line(54, 26)
                line(54, 34); line(46, 34); line(46, 26); line(40, 26); line(40, 19); line(46, 19); path.closeSubpath()
            }
            move(26, 81); quad(31, 74, 27, 76); line(69, 74); quad(74, 81, 73, 76)
            line(74, 86); line(26, 86); path.closeSubpath()
        }
    }

    private static func details(_ kind: PieceKind) -> Path {
        Path { path in
            func line(_ x: CGFloat, _ y: CGFloat, _ tx: CGFloat, _ ty: CGFloat) {
                path.move(to: CGPoint(x: x, y: y)); path.addLine(to: CGPoint(x: tx, y: ty))
            }
            switch kind {
            case .pawn: line(37, 63, 63, 63)
            case .knight: line(37, 35, 40, 34); line(61, 32, 67, 44)
            case .bishop: line(50, 29, 56, 38); line(37, 63, 63, 63)
            case .rook: line(32, 40, 68, 40); line(40, 62, 60, 62)
            case .queen: line(34, 60, 66, 60)
            case .king: line(50, 41, 50, 59); line(37, 62, 63, 62)
            }
        }
    }
}

struct MoveArrow: Shape {
    let start: CGPoint
    let end: CGPoint
    let cell: CGFloat

    func path(in rect: CGRect) -> Path {
        let distance = hypot(end.x - start.x, end.y - start.y)
        guard distance > 0 else { return Path() }
        let x = (end.x - start.x) / distance, y = (end.y - start.y) / distance
        let shaft = cell * 0.10, head = cell * 0.23, tipLength = cell * 0.34
        func point(_ at: CGFloat, _ side: CGFloat) -> CGPoint {
            CGPoint(x: start.x + x * at - y * side, y: start.y + y * at + x * side)
        }
        let shoulder = distance - tipLength
        return Path { path in
            path.move(to: point(cell * 0.10, shaft))
            path.addLine(to: point(shoulder, shaft))
            path.addLine(to: point(shoulder, head))
            path.addLine(to: point(distance, 0))
            path.addLine(to: point(shoulder, -head))
            path.addLine(to: point(shoulder, -shaft))
            path.addLine(to: point(cell * 0.10, -shaft))
            path.closeSubpath()
        }
    }
}

struct BoardView: View {
    let position: Position
    let facing: Side
    var best: Move?
    var selection: Square?
    var uncertain: Set<Square> = []
    var onSquare: ((Square) -> Void)?
    var onDrag: ((Square, Square) -> Void)?
    var onEdit: ((Square) -> Void)?
    private struct PieceDrag {
        let square: Square
        let piece: Piece
        let translation: CGSize
    }

    @GestureState private var drag: PieceDrag?

    var body: some View {
        GeometryReader { proxy in
            let cell = proxy.size.width / 8
            ZStack(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    VStack(spacing: 0) {
                        ForEach(0..<8) { row in
                            HStack(spacing: 0) {
                                ForEach(0..<8) { file in
                                    let shown = Square(row * 8 + file)
                                    let square = facing == .white ? shown : shown.rotated
                                    tile(shown: shown, square: square, cell: cell)
                                }
                            }
                        }
                    }
                    if let best {
                        let arrow = MoveArrow(start: center(best.from, cell: cell), end: center(best.to, cell: cell), cell: cell)
                        arrow.fill(Studio.amber.opacity(0.94))
                            .overlay { arrow.stroke(Color.black.opacity(0.36), lineWidth: 1) }
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .clipShape(.rect(cornerRadius: 7))
                .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(.white.opacity(0.13)).allowsHitTesting(false) }

                if let drag {
                    let origin = center(drag.square, cell: cell)
                    PieceMark(piece: drag.piece)
                        .frame(width: cell, height: cell)
                        .scaleEffect(1.12)
                        .shadow(color: .black.opacity(0.42), radius: 5, x: 0, y: 3)
                        .position(x: origin.x + drag.translation.width, y: origin.y + drag.translation.height)
                        .allowsHitTesting(false)
                }
            }
            .coordinateSpace(name: "chessboard")
        }
        .aspectRatio(1, contentMode: .fit)
    }

    @ViewBuilder
    private func tile(shown: Square, square: Square, cell: CGFloat) -> some View {
        let isLight = (shown.row + shown.file).isMultiple(of: 2)
        let color = isLight ? Studio.lightSquare : Studio.darkSquare
        let coordinates = isLight ? Studio.darkSquare : Studio.lightSquare
        let content = ZStack {
            color
            if square == best?.from || square == best?.to { Studio.amber.opacity(0.28) }
            if selection == square || drag?.square == square {
                Studio.green.opacity(0.48)
                Rectangle().strokeBorder(Studio.ink, lineWidth: 2)
            }
            if let piece = position[square], drag?.square != square {
                PieceMark(piece: piece)
                    .padding(cell * 0.015)
                    .shadow(color: .black.opacity(0.22), radius: 1.3, x: 0, y: 1.2)
            }
            if uncertain.contains(square) {
                RoundedRectangle(cornerRadius: 3).strokeBorder(Studio.amber, style: StrokeStyle(lineWidth: 2, dash: [4, 2]))
                    .padding(2)
            }
        }
        .overlay(alignment: .topLeading) {
            if shown.file == 0 { Text("\(8 - square.row)").padding(.leading, 3).padding(.top, 1) }
        }
        .overlay(alignment: .bottomTrailing) {
            if shown.row == 7 { Text(String(square.name.prefix(1))).padding(.trailing, 3).padding(.bottom, 1) }
        }
        .font(.system(size: max(8, cell * 0.218), weight: .bold, design: .monospaced))
        .foregroundStyle(coordinates)
        .frame(width: cell, height: cell)

        if let onSquare {
            let button = Button { onSquare(square) } label: { content }
                .buttonStyle(.plain)
                .accessibilityLabel("\(square.name), \(position[square]?.name ?? "empty")")
                .accessibilityAddTraits(selection == square ? .isSelected : [])
                .accessibilityAction(named: Text("Edit square")) { onEdit?(square) }
            if position[square] != nil && onDrag != nil {
                button.highPriorityGesture(dragGesture(from: square, cell: cell))
            } else {
                button
            }
        } else {
            content.accessibilityHidden(true)
        }
    }

    private func dragGesture(from square: Square, cell: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named("chessboard"))
            .updating($drag) { value, state, transaction in
                guard let piece = position[square] else { return }
                transaction.disablesAnimations = true
                state = PieceDrag(square: square, piece: piece, translation: value.translation)
            }
            .onEnded { value in
                let point = value.location
                guard let onDrag, cell > 0, point.x >= 0, point.y >= 0, point.x < cell * 8, point.y < cell * 8,
                      let grid = Square(row: Int(point.y / cell), file: Int(point.x / cell)) else { return }
                let destination = facing == .white ? grid : grid.rotated
                if square != destination { onDrag(square, destination) }
            }
    }

    private func center(_ square: Square, cell: CGFloat) -> CGPoint {
        let shown = facing == .white ? square : square.rotated
        return CGPoint(x: (CGFloat(shown.file) + 0.5) * cell, y: (CGFloat(shown.row) + 0.5) * cell)
    }
}

struct FilledButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.body, weight: .semibold))
            .frame(maxWidth: .infinity, minHeight: 53)
            .foregroundStyle(Studio.canvas)
            .background(Studio.green, in: .rect(cornerRadius: 13))
            .opacity(configuration.isPressed ? 0.76 : 1)
    }
}

struct Surface: ViewModifier {
    var padding: CGFloat = 15

    func body(content: Content) -> some View {
        content.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Studio.panel, in: .rect(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Studio.line, lineWidth: 1).allowsHitTesting(false) }
    }
}
