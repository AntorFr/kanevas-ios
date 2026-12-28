import Compression
import Foundation

/// Reads the archive of an animated display (AD-table-11), a ZIP file, as the site does (`archive-zip.ts` of `AntorFr/kanevas`):
/// nothing is unpacked on the disk, a file is read out of the archive when it is asked for, so a path leads nowhere. The site
/// judged the archive when it was laid and its bytes have the print the package says: here, what does not read is only absent.
public struct DisplayArchive {
    /// The largest file read, that of the site: an archive cannot grow in memory.
    static let limit = 16 * 1024 * 1024
    static let manifestName = "manifeste.json"
    /// What a system leaves in an archive without being asked: the site passes over it, so the package does not list it.
    private static let leftovers: Set<Substring> = ["__MACOSX", ".DS_Store", "Thumbs.db", "desktop.ini"]

    private struct Place { let offset, packed, size: Int; let deflated: Bool }

    private let bytes: Data
    /// By path. Swift takes the two spellings of an accent for the same name: that is what is wanted here.
    private let files: [String: Place]

    public init?(at url: URL) {
        // Mapped: only what is read of it comes in memory.
        guard let bytes = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        self.init(bytes)
    }

    init?(_ bytes: Data) {
        self.bytes = bytes
        let tail = max(0, bytes.count - 22 - 0xffff)
        guard bytes.count >= 22, let end = (tail...(bytes.count - 22)).last(where: {
            Self.number(bytes, $0, 4) == 0x0605_4b50 && $0 + 22 + (Self.number(bytes, $0 + 20, 2) ?? 0) == bytes.count
        }), let count = Self.number(bytes, end + 10, 2), var place = Self.number(bytes, end + 16, 4) else { return nil }
        var files: [String: Place] = [:]
        for _ in 0..<count {
            guard Self.number(bytes, place, 4) == 0x0201_4b50, let flags = Self.number(bytes, place + 8, 2),
                  let method = Self.number(bytes, place + 10, 2), let packed = Self.number(bytes, place + 20, 4),
                  let size = Self.number(bytes, place + 24, 4), let nameLength = Self.number(bytes, place + 28, 2),
                  let extra = Self.number(bytes, place + 30, 2), let note = Self.number(bytes, place + 32, 2),
                  let offset = Self.number(bytes, place + 42, 4), let name = Self.slice(bytes, place + 46, nameLength) else { return nil }
            place += 46 + nameLength + extra + note
            guard flags & 1 == 0, method == 0 || method == 8, size <= Self.limit, method == 8 || packed == size else { continue }
            let path = String(decoding: name, as: UTF8.self)
            guard Self.leftovers.isDisjoint(with: path.split(separator: "/")) else { continue }
            files[path] = Place(offset: offset, packed: packed, size: size, deflated: method == 8)
        }
        self.files = files
    }

    /// The page the manifest opens on.
    public var entry: String? {
        struct Manifest: Decodable { let entree: String }
        return file(Self.manifestName).flatMap { try? JSONDecoder().decode(Manifest.self, from: $0) }?.entree
    }

    /// The bytes of one file; nil when the archive does not have it, or not whole.
    public func file(_ path: String) -> Data? {
        // The names of the header beside the bytes may have another length than those of the directory.
        guard let place = files[path], Self.number(bytes, place.offset, 4) == 0x0403_4b50,
              let nameLength = Self.number(bytes, place.offset + 26, 2), let extra = Self.number(bytes, place.offset + 28, 2),
              let packed = Self.slice(bytes, place.offset + 30 + nameLength + extra, place.packed) else { return nil }
        guard place.deflated else { return Data(packed) }
        guard place.size > 0 else { return Data() }
        // One byte more than declared: a file that is longer is not taken for a whole one.
        var out = Data(count: place.size + 1)
        let written = out.withUnsafeMutableBytes { target in
            packed.withUnsafeBytes { source -> Int in
                guard let target = target.bindMemory(to: UInt8.self).baseAddress,
                      let source = source.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                // Raw deflate, what a ZIP holds, whatever the name says.
                return compression_decode_buffer(target, place.size + 1, source, place.packed, nil, COMPRESSION_ZLIB)
            }
        }
        return written == place.size ? out.prefix(place.size) : nil
    }

    /// A little-endian number of the archive; nil past its end.
    private static func number(_ bytes: Data, _ offset: Int, _ length: Int) -> Int? {
        slice(bytes, offset, length).map { $0.reversed().reduce(0) { $0 << 8 | Int($1) } }
    }

    private static func slice(_ bytes: Data, _ offset: Int, _ length: Int) -> Data? {
        guard offset >= 0, length >= 0, offset <= bytes.count - length else { return nil }
        let start = bytes.startIndex + offset
        return bytes[start..<start + length]
    }
}
