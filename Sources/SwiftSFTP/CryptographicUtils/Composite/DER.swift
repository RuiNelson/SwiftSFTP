import Foundation

/// Reader for the few DER structures SwiftSFTP parses itself, for keys OpenSSL has no type for.
///
/// It reads single-byte tags and definite lengths in their minimal encoding only, as DER requires, and returns `nil`
/// instead of trapping when the input is too short or malformed, so untrusted input is safe to parse.
struct DERReader {
    private let bytes: Data
    private var offset = 0

    init(_ data: Data) {
        // A zero-based copy, so offsets index `bytes` directly even when `data` is a slice.
        bytes = Data(data)
    }

    /// Whether every byte has been read.
    var isAtEnd: Bool {
        offset >= bytes.count
    }

    /// The tag of the next element, without reading it.
    var nextTag: UInt8? {
        isAtEnd ? nil : bytes[offset]
    }

    /// Reads the next element, which must have tag `tag`, and returns its contents.
    mutating func read(tag: UInt8) -> Data? {
        guard nextTag == tag else { return nil }
        let start = offset
        offset += 1
        guard let length = readLength(), length <= bytes.count - offset else {
            offset = start
            return nil
        }
        defer { offset += length }
        return bytes.subdata(in: offset ..< offset + length)
    }

    /// Reads a DER length in its minimal encoding.
    private mutating func readLength() -> Int? {
        guard !isAtEnd else { return nil }
        let first = bytes[offset]
        offset += 1
        guard first & 0x80 != 0 else { return Int(first) }
        let count = Int(first & 0x7F)
        // Lengths fit in 4 bytes here; 0x80 (indefinite) is not DER.
        guard (1 ... 4).contains(count), count <= bytes.count - offset else { return nil }
        let lengthBytes = bytes[offset ..< offset + count]
        offset += count
        guard lengthBytes.first != 0 else { return nil } // leading zero: not minimal
        let length = lengthBytes.reduce(0) { $0 << 8 | Int($1) }
        return length < 0x80 ? nil : length // short form fits: not minimal
    }
}

/// Writer for the DER structures SwiftSFTP encodes itself, for keys OpenSSL has no type for.
enum DERWriter {
    /// An element with tag `tag` and `contents`.
    static func element(tag: UInt8, _ contents: Data) -> Data {
        var data = Data([tag])
        if contents.count < 0x80 {
            data.append(UInt8(contents.count))
        }
        else {
            var length = contents.count
            var lengthBytes: [UInt8] = []
            while length > 0 {
                lengthBytes.insert(UInt8(truncatingIfNeeded: length), at: 0)
                length >>= 8
            }
            data.append(0x80 | UInt8(lengthBytes.count))
            data.append(contentsOf: lengthBytes)
        }
        data.append(contents)
        return data
    }
}

/// DER tags of the universal types SwiftSFTP reads and writes.
enum DERTag {
    static let integer: UInt8 = 0x02
    static let bitString: UInt8 = 0x03
    static let octetString: UInt8 = 0x04
    static let objectIdentifier: UInt8 = 0x06
    static let sequence: UInt8 = 0x30
}

/// The algorithm identifiers of DER-encoded keys, read without OpenSSL so that keys OpenSSL has no type for can be told
/// apart.
enum DERKeyAlgorithm {
    /// The algorithm OID contents of DER-encoded SubjectPublicKeyInfo, or `nil` when it is not one.
    static func oid(ofPublicKeyDER der: Data) -> Data? {
        var outer = DERReader(der)
        guard let info = outer.read(tag: DERTag.sequence) else { return nil }
        var reader = DERReader(info)
        return reader.read(tag: DERTag.sequence).flatMap(firstOID)
    }

    /// The algorithm OID contents of DER-encoded PKCS#8, or `nil` when it is not PKCS#8 (for example a PKCS#1 RSA or
    /// SEC 1 EC key).
    static func oid(ofPrivateKeyDER der: Data) -> Data? {
        var outer = DERReader(der)
        guard let info = outer.read(tag: DERTag.sequence) else { return nil }
        var reader = DERReader(info)
        guard reader.read(tag: DERTag.integer) != nil else { return nil }
        return reader.read(tag: DERTag.sequence).flatMap(firstOID)
    }

    /// The contents of the OID that opens an AlgorithmIdentifier.
    private static func firstOID(of algorithmIdentifier: Data) -> Data? {
        var reader = DERReader(algorithmIdentifier)
        return reader.read(tag: DERTag.objectIdentifier)
    }
}
