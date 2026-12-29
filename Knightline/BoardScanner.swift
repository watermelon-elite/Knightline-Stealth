import CoreGraphics
import CoreML
import CryptoKit
import Foundation
import ImageIO
import Vision

enum ScanError: LocalizedError {
    case image, modelDownload, badModel, modelOutput, noBoard

    var errorDescription: String? {
        switch self {
        case .image: "This image couldn’t be opened. Try taking another photo or choosing a different image."
        case .modelDownload: "Couldn’t download the board scanner. Check your connection and try again."
        case .badModel: "The board scanner couldn’t be installed. Try the download again."
        case .modelOutput: "The board scanner returned an unexpected result."
        case .noBoard: "A complete board wasn’t recognized. Adjust the crop to include all 64 squares and piece tops, then try again."
        }
    }
}

struct ScanResult: Sendable {
    let position: Position
    let viewFrom: Side
    let uncertain: Set<Square>
}

actor BoardScanner {
    static let shared = BoardScanner()
    private static let modelName = "ChessQ-Lite-V6-e8ea35"
    private static let modelURL = URL(string: "https://huggingface.co/joelseytre/chessq-lite/resolve/c1282a7ccef046aa82b7d44a26cb8e29d991e4c1/cq-vit-s-644-v6-seed1-coreml-fp16-r1.mlpackage.zip")!
    static let licenseURL = URL(string: "https://huggingface.co/joelseytre/chessq-lite/blob/main/LICENSE")!
    private static let archiveSize = 62_776_989
    private static let archiveHash = "e8ea35de2ab3c381ecec8f024a344dcb4bbedd110df782fe1c6d50cbaa2bd2e2"
    private static let resolution = 644
    private var model: MLModel?
    private var installation: Task<URL, Error>?

    nonisolated static var installed: Bool {
        let candidates = [try? compiledModelURL(), try? legacyModelURL()].compactMap { $0 }
        return Bundle.main.url(forResource: modelName, withExtension: "mlmodelc") != nil ||
            candidates.contains { FileManager.default.fileExists(atPath: $0.path) }
    }

    nonisolated static func decode(_ data: Data) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 2200
              ] as CFDictionary) else { throw ScanError.image }
        return image
    }

    func prepare() async throws {
        _ = try await loadModel()
    }

    func recognize(_ image: CGImage, crop: CGRect) throws -> ScanResult {
        guard let model else { throw ScanError.badModel }
        try Task.checkCancellation()
        let full = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let pixels = CGRect(x: crop.minX * full.width, y: crop.minY * full.height,
                            width: crop.width * full.width, height: crop.height * full.height).integral.intersection(full)
        guard !pixels.isNull, pixels.width >= 40, pixels.height >= 40,
              let selected = image.cropping(to: pixels) else { throw ScanError.image }
        let tensor = try Self.tensor(from: selected)
        let input = try MLDictionaryFeatureProvider(dictionary: ["image": tensor])
        let prediction = try predict(model, input: input)
        try Task.checkCancellation()
        guard let scores = prediction.featureValue(for: "logits")?.multiArrayValue,
              scores.shape.map(\.intValue) == [1, 64, 13] else { throw ScanError.modelOutput }

        var board: [Piece?] = []
        var uncertain = Set<Square>()
        for square in 0..<64 {
            var values = (0..<13).map { scores[[0, NSNumber(value: square), NSNumber(value: $0)]].doubleValue }
            guard values.allSatisfy(\.isFinite), let peak = values.max(), let label = values.firstIndex(of: peak) else {
                throw ScanError.modelOutput
            }
            values.sort(by: >)
            let confidence = 1 / values.reduce(0) { $0 + exp($1 - peak) }
            if confidence < 0.85 || values[0] - values[1] < 1.45 { uncertain.insert(Square(square)) }
            if label == 0 {
                board.append(nil)
            } else if let kind = PieceKind(rawValue: (label - 1) % 6) {
                board.append(Piece(side: label <= 6 ? .white : .black, kind: kind))
            }
        }
        guard board.count == 64, board.compactMap({ $0 }).count >= 2, uncertain.count <= 36 else {
            throw ScanError.noBoard
        }
        for side in Side.allCases {
            let kings = board.indices.filter { board[$0] == Piece(side: side, kind: .king) }
            if kings.count != 1 { uncertain.formUnion(kings.map(Square.init)) }
        }
        var viewingAngle = 0.0
        if let direction = prediction.featureValue(for: "viewing_direction")?.multiArrayValue, direction.count == 2 {
            viewingAngle = atan2(direction[1].doubleValue, direction[0].doubleValue)
        }
        return ScanResult(position: Position(board: board), viewFrom: abs(viewingAngle) > 100 * .pi / 180 ? .black : .white,
                          uncertain: uncertain)
    }

    private func predict(_ model: MLModel, input: MLDictionaryFeatureProvider) throws -> any MLFeatureProvider {
        try model.prediction(from: input)
    }

    private func loadModel() async throws -> MLModel {
        if let model { return model }
        let config = MLModelConfiguration()
        config.computeUnits = .cpuAndGPU
        if let bundled = Bundle.main.url(forResource: Self.modelName, withExtension: "mlmodelc") {
            let loaded = try MLModel(contentsOf: bundled, configuration: config)
            model = loaded
            return loaded
        }

        let files = FileManager.default
        let destination = try Self.compiledModelURL()
        if !files.fileExists(atPath: destination.path),
           let legacy = try? Self.legacyModelURL(), files.fileExists(atPath: legacy.path) {
            try Self.prepareModelDirectory(for: destination)
            try files.moveItem(at: legacy, to: destination)
        }
        if files.fileExists(atPath: destination.path) {
            if let existing = try? MLModel(contentsOf: destination, configuration: config) {
                model = existing
                return existing
            }
            try files.removeItem(at: destination)
        }

        let task: Task<URL, Error>
        if let installation {
            task = installation
        } else {
            task = Task.detached(priority: .userInitiated) { try await Self.install(at: destination) }
            installation = task
        }
        do {
            let compiled = try await task.value
            installation = nil
            if let model { return model }
            let loaded = try MLModel(contentsOf: compiled, configuration: config)
            model = loaded
            return loaded
        } catch {
            installation = nil
            throw error
        }
    }

    nonisolated private static func compiledModelURL() throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
            .appendingPathComponent("Knightline Scanner", isDirectory: true)
            .appendingPathComponent(modelName).appendingPathExtension("mlmodelc")
    }

    nonisolated private static func legacyModelURL() throws -> URL {
        try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
            .appendingPathComponent(modelName).appendingPathExtension("mlmodelc")
    }

    nonisolated private static func prepareModelDirectory(for destination: URL) throws {
        var directory = destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var resources = URLResourceValues()
        resources.isExcludedFromBackup = true
        try directory.setResourceValues(resources)
    }

    nonisolated private static func install(at destination: URL) async throws -> URL {
        let input: URL
        let response: URLResponse
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 180
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        do {
            (input, response) = try await session.download(from: modelURL)
        } catch {
            throw ScanError.modelDownload
        }
        defer { try? FileManager.default.removeItem(at: input) }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw ScanError.modelDownload }
        guard let size = try? input.resourceValues(forKeys: [.fileSizeKey]).fileSize, size == archiveSize else { throw ScanError.badModel }
        let archive = try Data(contentsOf: input, options: .mappedIfSafe)
        let digest = SHA256.hash(data: archive).map { String(format: "%02x", $0) }.joined()
        guard digest == archiveHash else { throw ScanError.badModel }

        let working = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: working, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: working) }
        let package = try ModelArchive.extract(archive, to: working)
        let compiled = try await MLModel.compileModel(at: package)
        defer { try? FileManager.default.removeItem(at: compiled) }
        try prepareModelDirectory(for: destination)
        try FileManager.default.moveItem(at: compiled, to: destination)
        return destination
    }

    nonisolated private static func rgba(_ image: CGImage, width: Int, height: Int) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        let rendered = bytes.withUnsafeMutableBytes { memory in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: memory.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else {
                return false
            }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard rendered else { throw ScanError.image }
        return bytes
    }

    nonisolated private static func taps(source: Int, target: Int) -> [[(Int, Float)]] {
        let ratio = Double(source) / Double(target)
        let radius = max(1, ratio)
        return (0..<target).map { pixel in
            let center = (Double(pixel) + 0.5) * ratio - 0.5
            let lower = max(0, Int(ceil(center - radius)))
            let upper = min(source - 1, Int(floor(center + radius)))
            let values = (lower...upper).map { ($0, Float(1 - abs(Double($0) - center) / radius)) }
            let sum = values.reduce(Float(0)) { $0 + $1.1 }
            return values.map { ($0.0, $0.1 / sum) }
        }
    }

    nonisolated private static func tensor(from image: CGImage) throws -> MLMultiArray {
        let size = resolution
        let rgb = try rgba(image, width: image.width, height: image.height)
        let horizontal = taps(source: image.width, target: size)
        let vertical = taps(source: image.height, target: size)
        let input = try MLMultiArray(shape: [1, 3, NSNumber(value: size), NSNumber(value: size)], dataType: .float32)
        let means: [Float] = [0.485, 0.456, 0.406]
        let deviation: [Float] = [0.229, 0.224, 0.225]
        let strides = input.strides.map(\.intValue)
        try input.withUnsafeMutableBufferPointer(ofType: Float.self) { output, _ in
            var pass = [Float](repeating: 0, count: image.height * size)
            for channel in 0..<3 {
                try Task.checkCancellation()
                for row in 0..<image.height {
                    for col in 0..<size {
                        var value: Float = 0
                        for (x, weight) in horizontal[col] { value += Float(rgb[(row * image.width + x) * 4 + channel]) * weight }
                        pass[row * size + col] = value
                    }
                }
                for row in 0..<size {
                    for col in 0..<size {
                        var value: Float = 0
                        for (y, weight) in vertical[row] { value += pass[y * size + col] * weight }
                        output[channel * strides[1] + row * strides[2] + col * strides[3]] = (value / 255 - means[channel]) / deviation[channel]
                    }
                }
            }
        }
        return input
    }

    func suggestCrop(_ image: CGImage) -> CGRect? {
        let request = VNDetectRectanglesRequest()
        request.minimumConfidence = 0.45
        request.minimumAspectRatio = 0.55
        request.minimumSize = 0.24
        request.maximumObservations = 16
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up)
        try? handler.perform([request])
        let proposals = (request.results ?? []).map {
            let rect = $0.boundingBox
            return CGRect(x: rect.minX, y: 1 - rect.maxY, width: rect.width, height: rect.height)
        }
        return Self.bestCrop(in: image, proposals: proposals)
    }

    nonisolated static func bestCrop(in image: CGImage, proposals: [CGRect]) -> CGRect? {
        let sampleSize = 128
        guard let rgb = try? Self.rgba(image, width: sampleSize, height: sampleSize) else { return nil }
        let light = stride(from: 0, to: rgb.count, by: 4).map {
            (54 * Int(rgb[$0]) + 183 * Int(rgb[$0 + 1]) + 19 * Int(rgb[$0 + 2])) >> 8
        }
        let full = CGRect(x: 0, y: 0, width: 1, height: 1)

        func squareContrast(_ rect: CGRect) -> Int {
            var rows = [Int](repeating: 0, count: 8)
            var columns = [Int](repeating: 0, count: 8)
            let x = rect.minX * CGFloat(sampleSize), y = rect.minY * CGFloat(sampleSize)
            let tileWidth = rect.width * CGFloat(sampleSize) / 8
            let tileHeight = rect.height * CGFloat(sampleSize) / 8
            // Sample near tile edges because pieces and annotations usually occupy the centers.
            for row in 0..<8 {
                let upper = min(sampleSize - 1, Int(y + (CGFloat(row) + 0.23) * tileHeight)) * sampleSize
                let lower = min(sampleSize - 1, Int(y + (CGFloat(row) + 0.77) * tileHeight)) * sampleSize
                for file in 0..<8 {
                    let left = min(sampleSize - 1, Int(x + (CGFloat(file) + 0.23) * tileWidth))
                    let right = min(sampleSize - 1, Int(x + (CGFloat(file) + 0.77) * tileWidth))
                    let value = light[upper + left] + light[lower + right]
                    let signed = (row + file).isMultiple(of: 2) ? value : -value
                    rows[row] += signed
                    columns[file] += signed
                }
            }
            let median = rows.sorted()[4]
            let parity = median >= 0 ? 1 : -1
            let signal = min(abs(median), abs(columns.sorted()[4]))
            let boundary = max(0, min(rows[0] * parity, rows[7] * parity, columns[0] * parity, columns[7] * parity))
            return (3 * signal + 2 * boundary) / 40
        }

        let vision = proposals.map { $0.intersection(full) }
        .filter { !$0.isNull && $0.width >= 0.20 && $0.height >= 0.20 }
        .map { ($0, squareContrast($0)) }
        .max { $0.1 < $1.1 }

        let aspect = CGFloat(image.width) / CGFloat(image.height)
        let maxWidth = min(1, 1 / aspect) * CGFloat(sampleSize)
        let shortestEdge = maxWidth * 0.34
        var strongest = (rect: CGRect.zero, score: 0)
        func consider(x: CGFloat, y: CGFloat, width: CGFloat) {
            let rect = CGRect(x: x / CGFloat(sampleSize), y: y / CGFloat(sampleSize),
                              width: width / CGFloat(sampleSize), height: width * aspect / CGFloat(sampleSize))
            guard full.contains(rect) else { return }
            let score = squareContrast(rect)
            if score > strongest.score { strongest = (rect, score) }
        }
        // A screen's grid often has no outer stroke for Vision to find, so also look for an
        // axis-aligned checkerboard with the aspect ratio of a square in the original photo.
        for width in stride(from: maxWidth, through: max(17, shortestEdge), by: -5) {
            let height = width * aspect
            guard height >= 16, !Task.isCancelled else { break }
            for y in stride(from: 0.0, through: CGFloat(sampleSize) - height + 0.001, by: 4) {
                for x in stride(from: 0.0, through: CGFloat(sampleSize) - width + 0.001, by: 4) {
                    consider(x: x, y: y, width: width)
                }
            }
        }
        if strongest.score >= 20 {
            let coarse = strongest.rect
            for dx in -3...3 {
                for dy in -3...3 {
                    for dw in -4...4 {
                        consider(x: coarse.minX * CGFloat(sampleSize) + CGFloat(dx),
                                 y: coarse.minY * CGFloat(sampleSize) + CGFloat(dy),
                                 width: coarse.width * CGFloat(sampleSize) + CGFloat(dw))
                    }
                }
            }
        }
        let candidate: CGRect
        if let (rect, score) = vision, score >= max(25, strongest.score - 11) {
            candidate = rect
        } else if strongest.score >= 28 {
            candidate = strongest.rect
        } else {
            return nil
        }
        return candidate.insetBy(dx: -candidate.width * 0.045, dy: -candidate.height * 0.045).intersection(full)
    }
}
