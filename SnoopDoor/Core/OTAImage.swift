import Foundation

/// EKEN/AIWIT OTA image = flat stream of TLV sections from offset 0:
///   struct { u32 type; u32 len; u32 crc32(payload); u8 payload[len]; }
/// Reversed from ciapp:fua_ota_parse_ota_fw. Integrity is CRC-32 only — no
/// signature — so rewriting `crc` after editing a payload yields an image the
/// device accepts. Mirrors mkota.py.
struct OTASection: Identifiable {
    let id = UUID()
    var type: UInt32
    var crc: UInt32            // stored crc (as read)
    var payload: Data
    var fileOffset: Int        // offset of this section's header in the stream

    var computedCRC: UInt32 { CRC32.checksum(payload) }
    var crcValid: Bool { computedCRC == crc }
    var totalSize: Int { 12 + payload.count }
}

enum OTAImage {
    /// Parse a TLV stream into sections. Tolerant: stops at a short/garbage tail.
    static func unpack(_ input: Data) -> [OTASection] {
        let data = Data(input)        // normalise startIndex to 0
        var out: [OTASection] = []
        var off = 0
        let n = data.count
        while off + 12 <= n {
            let type = data.u32(off)
            let len  = Int(data.u32(off + 4))
            let crc  = data.u32(off + 8)
            if len < 0 || off + 12 + len > n { break }
            let payload = data.subdata(in: (off + 12)..<(off + 12 + len))
            out.append(OTASection(type: type, crc: crc, payload: payload, fileOffset: off))
            off += 12 + len
            if type == 0 && len == 0 { break }   // padding/terminator
        }
        return out
    }

    /// Build a TLV stream, computing each section's CRC-32 from its payload.
    static func pack(_ sections: [(type: UInt32, payload: Data)]) -> Data {
        var out = Data()
        for s in sections {
            out.appendU32(s.type)
            out.appendU32(UInt32(s.payload.count))
            out.appendU32(CRC32.checksum(s.payload))
            out.append(s.payload)
        }
        return out
    }

    /// Recompute every stored CRC in an existing stream (use after editing a
    /// payload in place). Returns the fixed stream.
    static func recrc(_ data: Data) -> Data {
        var d = Data(data)            // normalise startIndex to 0
        var off = 0
        while off + 12 <= d.count {
            let len = Int(d.u32(off + 4))
            if off + 12 + len > d.count { break }
            let payload = d.subdata(in: (off + 12)..<(off + 12 + len))
            d.setU32(off + 8, CRC32.checksum(payload))
            off += 12 + len
        }
        return d
    }
}

extension Data {
    func u32(_ off: Int) -> UInt32 {
        UInt32(self[startIndex + off])
            | (UInt32(self[startIndex + off + 1]) << 8)
            | (UInt32(self[startIndex + off + 2]) << 16)
            | (UInt32(self[startIndex + off + 3]) << 24)
    }
    mutating func setU32(_ off: Int, _ v: UInt32) {
        self[startIndex + off]     = UInt8(v & 0xFF)
        self[startIndex + off + 1] = UInt8((v >> 8) & 0xFF)
        self[startIndex + off + 2] = UInt8((v >> 16) & 0xFF)
        self[startIndex + off + 3] = UInt8((v >> 24) & 0xFF)
    }
    mutating func appendU32(_ v: UInt32) {
        append(contentsOf: [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF),
                            UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)])
    }
}
