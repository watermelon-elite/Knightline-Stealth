import AVFoundation
import PhotosUI
import SwiftUI
import UIKit

@main
struct KnightlineApp: App {
    var body: some Scene {
        WindowGroup {
            StartView()
                .preferredColorScheme(.dark)
                .tint(Studio.green)
        }
    }
}

private struct PreparedScanView: View {
    let photo: ScanPhoto
    let useScan: (ScanResult) -> Void
    @State private var ready = false
    @State private var needsDownload = !BoardScanner.installed
    @State private var errorMessage: String?
    @State private var attempt = 0

    var body: some View {
        Group {
            if ready {
                ScanView(photo: photo, useScan: useScan)
            } else {
                SheetPanel(title: "Board scanner") {
                    if needsDownload {
                        Text("Scanning needs a one-time 63 MB download. Your photos stay on this device.")
                            .foregroundStyle(Studio.muted)
                        Link("ChessQ model license", destination: BoardScanner.licenseURL)
                            .font(.footnote)
                    }
                    if let errorMessage {
                        Text(errorMessage).foregroundStyle(Studio.amber)
                        Button("Try again") { attempt += 1 }
                            .buttonStyle(FilledButton())
                    } else if needsDownload && attempt == 0 {
                        Button("Download scanner") { attempt += 1 }
                            .buttonStyle(FilledButton())
                    } else {
                        HStack(spacing: 11) {
                            ProgressView().tint(Studio.green)
                            Text(needsDownload ? "Downloading and preparing scanner…" : "Preparing scanner…")
                        }
                        .modifier(Surface())
                    }
                }
            }
        }
        .task(id: attempt) {
            guard !ready, !needsDownload || attempt > 0 else { return }
            errorMessage = nil
            needsDownload = !BoardScanner.installed
            do {
                try await BoardScanner.shared.prepare()
                try Task.checkCancellation()
                ready = true
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = (error as? ScanError)?.localizedDescription ?? ScanError.badModel.localizedDescription
            }
        }
    }
}

private struct BoardDraft: Identifiable {
    let id = UUID()
    let position: Position
    var uncertain: Set<Square> = []
    var isScan = false
    var stealth = false
}

private struct StartView: View {
    @State private var draft: BoardDraft?
    @State private var study: Study?
    @State private var startInStealth = false
    @State private var showStudy = false
    @State private var openStudyAfterSheet = false
    @State private var sourcePicker = false
    @State private var camera = false
    @State private var library = false
    @State private var selection: PhotosPickerItem?
    @State private var photo: ScanPhoto?
    @State private var captured: Data?
    @State private var pendingDraft: BoardDraft?
    @State private var importError: String?
    @State private var importTask: Task<Void, Never>?
    @State private var importing = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var colorSheetHeight = 238.0

    var body: some View {
        NavigationStack {
            GeometryReader { viewport in
                ScrollView {
                    homeContent(heroHeight: min(264, max(104, viewport.size.height * 0.29)))
                        .frame(maxWidth: 520, minHeight: min(viewport.size.height, 880))
                        .padding(.horizontal, 22)
                        .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .background(Studio.canvas.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: $showStudy) {
                if let study { StudyView(study: study, startInStealth: startInStealth) }
            }
            .sheet(item: $draft, onDismiss: {
                if openStudyAfterSheet {
                    openStudyAfterSheet = false
                    showStudy = true
                }
            }) { current in
                chooseColor(current)
                    .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(colorSheetHeight), .large])
            }
            .confirmationDialog("Import a chess position", isPresented: $sourcePicker, titleVisibility: .visible) {
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button("Take photo", action: openCamera)
                }
                Button("Choose photo or screenshot") { library = true }
            } message: {
                Text("Include the entire board and keep the pieces visible.")
            }
            .fullScreenCover(isPresented: $camera, onDismiss: {
                if let captured {
                    self.captured = nil
                    prepare(captured)
                }
            }) {
                CameraCapture { data in
                    captured = data
                    camera = false
                }.ignoresSafeArea()
            }
            .photosPicker(isPresented: $library, selection: $selection, matching: .images, photoLibrary: .shared())
            .onChange(of: selection) { _, item in
                guard let item else { return }
                selection = nil
                load(item)
            }
            .sheet(item: $photo, onDismiss: {
                if let pendingDraft {
                    self.pendingDraft = nil
                    draft = pendingDraft
                }
            }) { photo in
                PreparedScanView(photo: photo) { scan in
                    pendingDraft = BoardDraft(position: scan.position, uncertain: scan.uncertain, isScan: true)
                    self.photo = nil
                }
            }
            .alert("Couldn’t open photo", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(importError ?? "")
            }
        }
    }

    private func homeContent(heroHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            wordmark
            Spacer(minLength: 15)
            hero(height: heroHeight)
            Spacer(minLength: 19)
            VStack(alignment: .leading, spacing: 8) {
                Text("Play by ear.")
                    .font(.system(.largeTitle, design: .serif, weight: .semibold))
                    .foregroundStyle(Studio.ink)
                    .accessibilityAddTraits(.isHeader)
                Text("Describe their move in your own words. Hear your next move through headphones.")
                    .font(.body)
                    .foregroundStyle(Studio.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                draft = BoardDraft(position: .initial, stealth: true)
            } label: {
                Label("Set up Stealth Mode", systemImage: "headphones")
                    .font(.headline)
                    .padding(.vertical, 14)
                    .padding(.horizontal, 12)
            }
            .buttonStyle(FilledButton())
            .padding(.top, 18)
            .accessibilityHint("Choose your color for a new game with voice guidance.")
            Spacer(minLength: 26)
            VStack(spacing: 0) {
                Button {
                    draft = BoardDraft(position: .initial)
                } label: {
                    entry("New board", icon: "square.grid.3x3")
                }
                .accessibilityHint("Open the standard position for manual analysis.")
                Divider().overlay(Studio.line).padding(.leading, 52)
                Button {
                    sourcePicker = true
                } label: {
                    entry("Scan a board", icon: "viewfinder")
                }
                .accessibilityHint("Import a photo or screenshot.")
            }
            .buttonStyle(.plain)
            .modifier(Surface(padding: 0))
            if importing {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Opening photo…").font(.footnote).foregroundStyle(Studio.muted)
                }
                .padding(.top, 12)
            }
        }
        .disabled(importing)
        .padding(.vertical, 16)
    }

    private var wordmark: some View {
        HStack(spacing: 9) {
            PieceMark(piece: Piece(side: .white, kind: .knight))
                .frame(width: 36, height: 36)
                .background(Studio.darkSquare, in: .rect(cornerRadius: 10))
            Text("Knightline")
                .font(.system(.title2, design: .serif, weight: .semibold))
                .foregroundStyle(Studio.ink)
        }
    }

    private func hero(height: CGFloat) -> some View {
        VStack(spacing: 0) {
            GeometryReader { geometry in
                let width = min(geometry.size.width * 0.56, geometry.size.height * 0.79)
                Canvas { context, size in
                    let peaks: [CGFloat] = [4, 6, 10, 8, 13, 24, 18, 30, 48, 27, 32, 15, 11, 18, 6, 14, 22, 11]
                    let stride = size.width / 54
                    for index in 0..<54 {
                        let amplitude = peaks[index % peaks.count] * size.height / 200
                        let x = (CGFloat(index) + 0.5) * stride
                        var bar = Path()
                        bar.move(to: CGPoint(x: x, y: size.height / 2 - amplitude))
                        bar.addLine(to: CGPoint(x: x, y: size.height / 2 + amplitude))
                        context.stroke(bar, with: .color(Studio.green.opacity(0.68)),
                                       style: StrokeStyle(lineWidth: stride * 0.44, lineCap: .round))
                    }
                }
                .mask(LinearGradient(colors: [.clear, .black, .black, .black, .clear], startPoint: .leading, endPoint: .trailing))
                HeroBoard()
                    .frame(width: width, height: width)
                    .rotationEffect(.degrees(-8))
                    .shadow(color: .black.opacity(0.46), radius: 12, x: 0, y: 7)
                    .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
            }
            .frame(height: height)
            .accessibilityHidden(true)
            Text("“Your bishop took my knight.”")
                .font(.system(.headline, design: .serif).italic())
                .foregroundStyle(Studio.ink)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .padding(.bottom, 18)
                .accessibilityLabel("Example. Your bishop took my knight.")
        }
        .background(RadialGradient(colors: [Studio.darkSquare.opacity(0.64), Studio.panel],
                                   center: .center, startRadius: 0, endRadius: 210))
        .clipShape(.rect(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(Studio.line) }
    }

    private func entry(_ title: String, icon: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(Studio.green)
                .frame(minWidth: 24)
            Text(title).font(.headline).foregroundStyle(Studio.ink)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Studio.muted)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func chooseColor(_ current: BoardDraft) -> some View {
        SheetPanel(title: "Choose your color") {
            Text(current.stealth
                 ? "As White, hear your first move. As Black, describe White’s opening move first."
                 : "Analysis starts with your color to move. You can change the turn on the board.")
                .font(.subheadline)
                .foregroundStyle(Studio.muted)
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                ForEach(Side.allCases) { side in
                    Button {
                        study = Study(position: current.position, side: side, uncertain: current.uncertain, isScan: current.isScan)
                        if current.stealth { study?.prepareVoiceOpening() }
                        startInStealth = current.stealth
                        openStudyAfterSheet = true
                        draft = nil
                    } label: {
                        HStack(spacing: 5) {
                            PieceMark(piece: Piece(side: side, kind: .king)).frame(width: 39, height: 39)
                            Text(side.name).font(.system(.body, weight: .semibold))
                        }
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(side == .white ? Studio.green : Studio.raised, in: .rect(cornerRadius: 13))
                        .foregroundStyle(side == .white ? Studio.canvas : Studio.ink)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func openCamera() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            camera = true
        case .notDetermined:
            Task {
                if await AVCaptureDevice.requestAccess(for: .video) {
                    camera = true
                } else {
                    importError = "Camera access is off. You can enable it in Settings or choose a photo."
                }
            }
        default:
            importError = "Camera access is off. You can enable it in Settings or choose a photo."
        }
    }

    private func load(_ item: PhotosPickerItem) {
        importTask?.cancel()
        importing = true
        importTask = Task {
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else { throw ScanError.image }
                try Task.checkCancellation()
                await decode(data)
            } catch {
                guard !Task.isCancelled else { return }
                importing = false
                importError = ScanError.image.localizedDescription
            }
        }
    }

    private func prepare(_ data: Data) {
        importTask?.cancel()
        importing = true
        importTask = Task { await decode(data) }
    }

    private func decode(_ data: Data) async {
        let task = Task.detached(priority: .userInitiated) { try BoardScanner.decode(data) }
        do {
            let image = try await task.value
            guard !Task.isCancelled else { return }
            importing = false
            photo = ScanPhoto(image: image)
        } catch {
            guard !Task.isCancelled else { return }
            importing = false
            importError = ScanError.image.localizedDescription
        }
    }
}

private struct HeroBoard: View {
    private let pieces: [Int: Piece] = [
        0: Piece(side: .black, kind: .bishop), 2: Piece(side: .black, kind: .king),
        4: Piece(side: .black, kind: .pawn), 7: Piece(side: .black, kind: .pawn),
        10: Piece(side: .white, kind: .knight), 13: Piece(side: .white, kind: .pawn)
    ]

    var body: some View {
        GeometryReader { geometry in
            let unit = geometry.size.width / 4
            ZStack {
                VStack(spacing: 0) {
                    ForEach(0..<4) { row in
                        HStack(spacing: 0) {
                            ForEach(0..<4) { file in
                                ZStack {
                                    (row + file).isMultiple(of: 2) ? Studio.lightSquare : Studio.darkSquare
                                    if let piece = pieces[row * 4 + file] {
                                        PieceMark(piece: piece).padding(unit * 0.015)
                                    }
                                }
                                .frame(width: unit, height: unit)
                            }
                        }
                    }
                }
                MoveArrow(start: CGPoint(x: unit * 0.67, y: unit * 0.67),
                          end: CGPoint(x: unit * 2.31, y: unit * 2.31), cell: unit)
                    .fill(Studio.amber)
                    .shadow(color: .black.opacity(0.45), radius: 1, y: 1)
            }
        }
        .clipShape(.rect(cornerRadius: 7))
        .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(Studio.ink.opacity(0.26)) }
    }
}
