import Foundation

/// One satisfiable range of a file, both ends included (AD-table-3).
public struct ByteRange: Equatable {
    public let first: UInt64
    public let last: UInt64

    public init(first: UInt64, last: UInt64) {
        self.first = first
        self.last = last
    }

    public var length: UInt64 { last - first + 1 }
}

/// What a `Range` header asks of a file of a given size. Same reading as the Kanevas server (`lirePlage`): a single
/// `bytes=` range; anything else is ignored and the whole file is served.
public enum RangeRequest: Equatable {
    case whole
    case part(ByteRange)
    case unsatisfiable

    public static func read(_ header: String?, size: UInt64) -> RangeRequest {
        guard let value = header?.trimmingCharacters(in: .whitespaces), value.hasPrefix("bytes=") else { return .whole }
        let sides = value.dropFirst("bytes=".count).split(separator: "-", omittingEmptySubsequences: false)
        guard sides.count == 2, sides.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } }),
              !(sides[0].isEmpty && sides[1].isEmpty) else { return .whole }
        if sides[0].isEmpty {
            let count = number(sides[1])
            guard count > 0, size > 0 else { return .unsatisfiable }
            return .part(ByteRange(first: size - min(count, size), last: size - 1))
        }
        let first = number(sides[0])
        guard first < size else { return .unsatisfiable }
        if sides[1].isEmpty { return .part(ByteRange(first: first, last: size - 1)) }
        let last = number(sides[1])
        guard last >= first else { return .unsatisfiable }
        return .part(ByteRange(first: first, last: min(last, size - 1)))
    }

    /// Digits only; a number too large for 64 bits is past the end of any file.
    private static func number(_ digits: Substring) -> UInt64 { UInt64(digits) ?? .max }
}
