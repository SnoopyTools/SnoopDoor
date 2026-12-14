import Foundation

/// Known partitions of the EKEN/AIWIT (Allwinner V837s) doorbell, as referenced
/// by ciapp via /dev/by-name/*. A/B dual-slot Tina/OpenWrt. Backing store is
/// MTD (/dev/by-name/<p> -> /dev/mtdblockN). Sizes are learned at runtime from
/// `cat /proc/mtd`; the dump offsets below are from the 16 MB ekon_r6.bin.
struct Partition: Identifiable, Hashable {
    let id = UUID()
    let name: String          // by-name
    let kind: String          // human description
    let dumpOffset: Int?      // offset in a full 16 MB dump, if known
    let risky: Bool           // writing it can brick without FEL recovery

    var byNamePath: String { "/dev/by-name/\(name)" }
}

enum Partitions {
    /// Canonical list; `risky` guards boot chain where a bad write needs FEL.
    static let all: [Partition] = [
        Partition(name: "boot0",   kind: "eGON SPL (boot0)",       dumpOffset: 0x000000, risky: true),
        Partition(name: "boot",    kind: "kernel A (ANDROID!)",    dumpOffset: 0x410000, risky: true),
        Partition(name: "boot2",   kind: "kernel B (ANDROID!)",    dumpOffset: 0x650000, risky: true),
        Partition(name: "rootfs",  kind: "squashfs rootfs A",      dumpOffset: 0x890000, risky: false),
        Partition(name: "rootfs2", kind: "squashfs rootfs B",      dumpOffset: 0xb10000, risky: false),
        Partition(name: "system",  kind: "squashfs system",        dumpOffset: 0xd90000, risky: false),
        Partition(name: "misc",    kind: "boot flags (A/B select)",dumpOffset: nil,      risky: true),
        Partition(name: "user",    kind: "user data",              dumpOffset: nil,      risky: false),
        Partition(name: "user2",   kind: "user data B",            dumpOffset: nil,      risky: false),
        Partition(name: "UDISK",   kind: "jffs2 overlay / config",  dumpOffset: nil,      risky: false),
    ]
}
