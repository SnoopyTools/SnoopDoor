import Foundation

/// Standard zlib / PKZIP CRC-32 (poly 0xEDB88320 reflected, init/xorout 0xFFFFFFFF).
/// Bit-exact match to the doorbell's ciapp crc routine @0x17e74 (its 256-entry
/// table equals this one). Verified: crc32("123456789") == 0xCBF43926.
enum CRC32 {
    static let table: [UInt32] = {
        var t = [UInt32](repeating: 0, count: 256)
        for n in 0..<256 {
            var c = UInt32(n)
            for _ in 0..<8 {
                c = (c & 1) != 0 ? (0xEDB8_8320 ^ (c >> 1)) : (c >> 1)
            }
            t[n] = c
        }
        return t
    }()

    /// Running CRC. Seed `crc` with 0 for a fresh checksum; feed chunks in order.
    static func update(_ crc: UInt32, _ data: some Sequence<UInt8>) -> UInt32 {
        var c = ~crc
        for b in data {
            c = table[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8)
        }
        return ~c
    }

    static func checksum(_ data: some Sequence<UInt8>) -> UInt32 {
        update(0, data)
    }
}
