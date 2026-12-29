import Compression
import Foundation

/// Extracts the small, SHA-256 verified Core ML release archive.
enum ModelArchive {
    static func extract(_ data: Data, to destination: URL) throws -> URL {
        guard data.count >= 22 else { throw ScanError.badModel }
        return try data.withUnsafeBytes { bytes in
            func u16(_ offset: Int) -> Int {
                Int(bytes[offset]) | Int(bytes[offset + 1]) << 8
            }
            func u32(_ offset: Int) -> Int {
                u16(offset) | u16(offset + 2) << 16
            }
            let footer = stride(from: bytes.count - 22, through: max(0, bytes.count - 65_557), by: -1).first {
                u32($0) == 0x06054b50 && $0 + 22 + u16($0 + 20) == bytes.count
            }
            guard let footer, u16(footer + 4) == 0, u16(footer + 6) == 0 else { throw ScanError.badModel }
            let count = u16(footer + 10)
            let directoryEnd = u32(footer + 16) + u32(footer + 12)
            guard (1...100).contains(count), directoryEnd <= footer else { throw ScanError.badModel }

            var entry = u32(footer + 16)
            var package: URL?
            var extractedBytes = 0
            for _ in 0..<count {
                guard entry + 46 <= directoryEnd, u32(entry) == 0x02014b50 else { throw ScanError.badModel }
                let nameLength = u16(entry + 28)
                let nextEntry = entry + 46 + nameLength + u16(entry + 30) + u16(entry + 32)
                guard nextEntry <= directoryEnd, let name = String(bytes: bytes[(entry + 46)..<(entry + 46 + nameLength)], encoding: .utf8) else {
                    throw ScanError.badModel
                }
                let method = u16(entry + 10)
                let packed = u32(entry + 20)
                let unpacked = u32(entry + 24)
                let local = u32(entry + 42)
                entry = nextEntry
                let parts = name.split(separator: "/").map(String.init)
                if parts.first == "__MACOSX" { continue }
                guard !name.hasPrefix("/"), !name.contains("\\"), !parts.contains(".."), !parts.contains(".") else {
                    throw ScanError.badModel
                }
                guard let packageIndex = parts.firstIndex(where: { $0.hasSuffix(".mlpackage") }) else { continue }
                let relative = parts[packageIndex...]
                guard let rootName = relative.first else { throw ScanError.badModel }
                let root = destination.appendingPathComponent(rootName, isDirectory: true)
                guard package == nil || package == root else { throw ScanError.badModel }
                package = root
                let path = relative.reduce(destination) { $0.appendingPathComponent($1) }
                if name.hasSuffix("/") {
                    try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
                    continue
                }
                guard local + 30 <= directoryEnd, u32(local) == 0x04034b50 else { throw ScanError.badModel }
                let start = local + 30 + u16(local + 26) + u16(local + 28)
                extractedBytes += unpacked
                guard extractedBytes <= 150_000_000, start + packed <= directoryEnd else { throw ScanError.badModel }
                let content: Data
                switch method {
                case 0 where packed == unpacked:
                    content = data.subdata(in: start..<(start + packed))
                case 8:
                    var inflated = Data(count: unpacked + 1)
                    let length = inflated.withUnsafeMutableBytes { output in
                        compression_decode_buffer(output.bindMemory(to: UInt8.self).baseAddress!, unpacked + 1,
                                                  bytes.bindMemory(to: UInt8.self).baseAddress! + start, packed, nil, COMPRESSION_ZLIB)
                    }
                    guard length == unpacked else { throw ScanError.badModel }
                    inflated.count = unpacked
                    content = inflated
                default:
                    throw ScanError.badModel
                }
                try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
                try content.write(to: path)
            }
            guard let package, FileManager.default.fileExists(atPath: package.appendingPathComponent("Manifest.json").path) else {
                throw ScanError.badModel
            }
            return package
        }
    }
}
