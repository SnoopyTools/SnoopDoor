import Foundation

/// ADB wire protocol constants + message framing.
/// Reference: AOSP system/core/adb/protocol.txt. The doorbell's adbd is AOSP
/// (ffs.adb gadget); when /etc/init.d/adbd has ADB_TRANSPORT_PORT set it also
/// listens on TCP. Doorbells run ro.adb.secure=0 in practice, so the CNXN is
/// usually accepted without the AUTH exchange (AUTH is implemented anyway).
enum ADBCommand: UInt32 {
    case cnxn = 0x4E584E43   // "CNXN"
    case auth = 0x48545541   // "AUTH"
    case open = 0x4E45504F   // "OPEN"
    case okay = 0x59414B4F   // "OKAY"
    case wrte = 0x45545257   // "WRTE"
    case clse = 0x45534C43   // "CLSE"
}

enum ADBAuthType: UInt32 {
    case token = 1
    case signature = 2
    case rsaPublicKey = 3
}

enum ADBConst {
    static let version: UInt32 = 0x0100_0000
    static let maxData: UInt32 = 256 * 1024     // negotiated down by device if needed
    static let systemIdentity = "host::snoopdoor\u{0}"
}

struct ADBMessage {
    var command: ADBCommand
    var arg0: UInt32
    var arg1: UInt32
    var payload: Data

    /// 24-byte header + payload. data_check is the byte-sum of the payload
    /// (protocol v1); magic = command ^ 0xFFFFFFFF.
    func encoded() -> Data {
        var d = Data()
        d.appendU32(command.rawValue)
        d.appendU32(arg0)
        d.appendU32(arg1)
        d.appendU32(UInt32(payload.count))
        d.appendU32(payload.reduce(UInt32(0)) { $0 &+ UInt32($1) })
        d.appendU32(command.rawValue ^ 0xFFFF_FFFF)
        d.append(payload)
        return d
    }

    static func header(from d: Data) -> (cmd: UInt32, arg0: UInt32, arg1: UInt32, len: UInt32)? {
        guard d.count >= 24 else { return nil }
        return (d.u32(0), d.u32(4), d.u32(8), d.u32(12))
    }
}
