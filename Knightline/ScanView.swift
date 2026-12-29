import PhotosUI
import SwiftUI
import UIKit

struct ScanPhoto: Identifiable {
    let id = UUID()
    let image: CGImage
}

struct CameraCapture: UIViewControllerRepresentable {
    let completion: (Data?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraCaptureMode = .photo
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(completion: completion) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let completion: (Data?) -> Void

        init(completion: @escaping (Data?) -> Void) { self.completion = completion }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { completion(nil) }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            let image = info[.originalImage] as? UIImage
            completion(image?.jpegData(compressionQuality: 0.92))
        }
    }
}

struct ScanView: View {
    private static let full = CGRect(x: 0, y: 0, width: 1, height: 1)
    let photo: ScanPhoto
    let useScan: (ScanResult) -> Void

    @State private var crop = Self.full
    @State private var recognized: ScanResult?
    @State private var operation: Task<Void, Never>?
    @State private var isFraming = false
    @State private var waiting = false
    @State private var message: String?

    var body: some View {
        SheetPanel(title: recognized == nil ? "Frame the board" : "Review your scan") {
            if let recognized {
                review(recognized)
            } else {
                framing
            }
        }
        .interactiveDismissDisabled(waiting)
        .onDisappear {
            operation?.cancel()
        }
    }

    private var framing: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Keep every square and piece tip inside the frame. A clear screenshot or a high-angle photo works best.")
                .font(.subheadline)
                .foregroundStyle(Studio.muted)
            CropEditor(image: photo.image, crop: $crop)
                .frame(maxHeight: 445)
                .disabled(waiting || isFraming)
            HStack {
                Button {
                    findFrame()
                } label: {
                    Label(isFraming ? "Finding board…" : "Find board", systemImage: "viewfinder")
                }
                .disabled(isFraming || waiting)
                Spacer()
                Button("Reset frame") {
                    crop = Self.full
                    message = nil
                }
                .disabled(crop == Self.full || waiting || isFraming)
            }
            .font(.system(.subheadline, weight: .semibold))
            .tint(Studio.green)
            if let message {
                Label(message, systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(Studio.amber)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            Button(action: scan) {
                if waiting {
                    HStack(spacing: 10) {
                        ProgressView().tint(Studio.canvas)
                        Text("Reading board…")
                    }
                } else {
                    Label("Scan board", systemImage: "viewfinder")
                }
            }
            .buttonStyle(FilledButton())
            .disabled(waiting || isFraming)
        }
    }

    private func review(_ scan: ScanResult) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            BoardView(position: scan.position, facing: scan.viewFrom, uncertain: scan.uncertain)
                .accessibilityLabel("Recognized chess board")
            if scan.position.king(of: .white) == nil || scan.position.king(of: .black) == nil {
                Label("At least one king wasn’t recognized. Adjust the frame or add the missing piece in the editor.", systemImage: "exclamationmark.circle")
                    .font(.subheadline)
                    .foregroundStyle(Studio.amber)
            } else if scan.uncertain.isEmpty {
                Text("Check the piece placement against your photo. You can correct any square in the editor.")
                    .foregroundStyle(Studio.muted)
                    .font(.subheadline)
            } else {
                Label("Check the marked squares first. You can correct them in the editor.", systemImage: "viewfinder")
                    .font(.subheadline)
                    .foregroundStyle(Studio.amber)
            }
            Button("Use scanned board") { useScan(scan) }
                .buttonStyle(FilledButton())
            Button("Adjust frame") { recognized = nil }
                .font(.subheadline.bold())
                .frame(maxWidth: .infinity, minHeight: 39)
                .foregroundStyle(Studio.green)
                .buttonStyle(.plain)
        }
    }

    private func findFrame() {
        guard !waiting && !isFraming else { return }
        isFraming = true
        message = nil
        operation = Task {
            let result = await BoardScanner.shared.suggestCrop(photo.image)
            guard !Task.isCancelled else { return }
            if let result { crop = result }
            else { message = "No clear grid found. You can drag the frame handles to crop the image." }
            isFraming = false
        }
    }

    private func scan() {
        guard !waiting && !isFraming else { return }
        waiting = true
        message = nil
        operation = Task {
            do {
                let result = try await BoardScanner.shared.recognize(photo.image, crop: crop)
                guard !Task.isCancelled else { return }
                recognized = result
            } catch {
                guard !Task.isCancelled else { return }
                message = (error as? ScanError)?.localizedDescription ?? "Couldn’t read this position. Try another photo or adjust the frame."
            }
            waiting = false
        }
    }
}

private struct CropEditor: View {
    let image: CGImage
    @Binding var crop: CGRect

    private enum Handle: CaseIterable {
        case topLeft, topRight, bottomLeft, bottomRight
        var left: Bool { self == .topLeft || self == .bottomLeft }
        var top: Bool { self == .topLeft || self == .topRight }
    }

    var body: some View {
        GeometryReader { geometry in
            let scale = min(geometry.size.width / CGFloat(image.width), geometry.size.height / CGFloat(image.height))
            let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
            let origin = CGPoint(x: (geometry.size.width - size.width) / 2, y: (geometry.size.height - size.height) / 2)
            let outline = CGRect(x: origin.x + crop.minX * size.width, y: origin.y + crop.minY * size.height,
                                 width: crop.width * size.width, height: crop.height * size.height)
            ZStack(alignment: .topLeading) {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .frame(width: size.width, height: size.height)
                    .clipShape(.rect(cornerRadius: 6))
                    .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
                Path { path in
                    path.addRect(CGRect(origin: origin, size: size))
                    path.addRect(outline)
                }
                .fill(.black.opacity(0.58), style: FillStyle(eoFill: true))
                .allowsHitTesting(false)
                Rectangle().strokeBorder(Studio.green, lineWidth: 1.5)
                    .frame(width: outline.width, height: outline.height)
                    .position(x: outline.midX, y: outline.midY)
                    .allowsHitTesting(false)
                ForEach(Handle.allCases, id: \.self) { handle in
                    Circle()
                        .fill(Studio.green)
                        .overlay { Circle().strokeBorder(Studio.canvas, lineWidth: 2) }
                        .frame(width: 16, height: 16)
                        .frame(width: 37, height: 37)
                        .contentShape(Rectangle())
                        .position(x: handle.left ? outline.minX : outline.maxX, y: handle.top ? outline.minY : outline.maxY)
                        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("photoCrop")).onChanged { value in
                            guard size.width > 0 && size.height > 0 else { return }
                            let x = (value.location.x - origin.x) / size.width
                            let y = (value.location.y - origin.y) / size.height
                            let left = handle.left ? min(max(0, x), crop.maxX - 0.18) : crop.minX
                            let right = handle.left ? crop.maxX : max(min(1, x), crop.minX + 0.18)
                            let top = handle.top ? min(max(0, y), crop.maxY - 0.18) : crop.minY
                            let bottom = handle.top ? crop.maxY : max(min(1, y), crop.minY + 0.18)
                            crop = CGRect(x: left, y: top, width: right - left, height: bottom - top)
                        })
                }
            }
            .coordinateSpace(name: "photoCrop")
        }
        .aspectRatio(CGFloat(image.width) / CGFloat(image.height), contentMode: .fit)
        .padding(8)
    }
}
