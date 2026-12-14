import Foundation
import Combine

/// High-level orchestration over ADBClient: connect, enumerate partitions,
/// dump (with progress), and flash (backup-first + read-back CRC verify).
@MainActor
final class DeviceController: ObservableObject {
    @Published var host: String = UserDefaults.standard.string(forKey: "host") ?? "192.168.1.100"
    @Published var port: String = "5555"
    @Published var connected = false
    @Published var banner = ""
    @Published var partitions: [LivePartition] = []
    @Published var busy = false
    @Published var statusLine = ""
    @Published var progress: Double = 0
    @Published var log: [String] = []

    private let adb = ADBClient()

    struct LivePartition: Identifiable, Hashable {
        let id = UUID()
        let p: Partition
        var sizeBytes: Int?       // from /proc/mtd when known
        var mtd: String?          // e.g. "mtd4"
    }

    private func logln(_ s: String) { log.append(s); if log.count > 500 { log.removeFirst() } }

    var docs: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }

    // MARK: connect

    func connect() async {
        guard !busy else { return }
        busy = true; statusLine = "Connecting…"; defer { busy = false }
        do {
            UserDefaults.standard.set(host, forKey: "host")
            let p = UInt16(port) ?? 5555
            logln("TCP connecting to \(host):\(p) …")
            try await adb.openTCP(host: host, port: p)
            logln("TCP open. adb handshake …")
            statusLine = "Handshaking…"
            try await adb.performHandshake()
            banner = await adb.banner
            connected = true
            logln("Connected. Banner: \(banner.isEmpty ? "(empty)" : banner)")
            await refreshPartitions()
            statusLine = "Connected"
        } catch {
            connected = false
            await adb.disconnect()
            statusLine = "Connect failed: \(error.localizedDescription)"
            logln(statusLine)
        }
    }

    func disconnect() async {
        await adb.disconnect(); connected = false; statusLine = "Disconnected"
    }

    func refreshPartitions() async {
        do {
            let mtd = try await adb.shell("cat /proc/mtd")
            logln("/proc/mtd:\n\(mtd)")
            var byName: [String: (mtd: String, size: Int)] = [:]
            for line in mtd.split(separator: "\n") {
                // mtd4: 00280000 00020000 "rootfs"
                let parts = line.split(separator: " ", omittingEmptySubsequences: true)
                guard parts.count >= 4, parts[0].hasPrefix("mtd") else { continue }
                let dev = String(parts[0].dropLast())            // "mtd4"
                let size = Int(parts[1], radix: 16) ?? 0
                let name = parts[3].trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                byName[name] = (dev, size)
            }
            partitions = Partitions.all.map {
                LivePartition(p: $0, sizeBytes: byName[$0.name]?.size, mtd: byName[$0.name]?.mtd)
            }
        } catch {
            partitions = Partitions.all.map { LivePartition(p: $0, sizeBytes: nil, mtd: nil) }
            logln("refreshPartitions: \(error.localizedDescription)")
        }
    }

    // MARK: dump

    @discardableResult
    func dump(_ lp: LivePartition) async -> URL? {
        guard !busy else { return nil }
        busy = true; progress = 0; defer { busy = false }
        let out = docs.appendingPathComponent("\(lp.p.name)_\(Int(Date().timeIntervalSince1970)).bin")
        statusLine = "Dumping \(lp.p.name)…"
        do {
            // exec: raw stdout, no PTY mangling. dd reads the whole partition.
            let data = try await adb.execCollect("dd if=\(lp.p.byNamePath) bs=65536 2>/dev/null")
            try data.write(to: out)
            logln("Dumped \(lp.p.name) -> \(out.lastPathComponent) (\(data.count) bytes)")
            statusLine = "Dumped \(lp.p.name) (\(data.count) bytes)"
            return out
        } catch {
            statusLine = "Dump failed: \(error.localizedDescription)"; logln(statusLine); return nil
        }
    }

    // MARK: flash (backup-first + verify)

    func flash(_ fileURL: URL, to lp: LivePartition) async -> Bool {
        guard !busy else { return false }
        busy = true; progress = 0; defer { busy = false }
        do {
            let data = try Data(contentsOf: fileURL)
            // 1) mandatory backup of the current partition
            statusLine = "Backing up \(lp.p.name) before flash…"
            guard let backup = await dumpInline(lp) else {
                statusLine = "Aborted: backup failed"; return false
            }
            logln("Backup saved: \(backup.lastPathComponent)")
            busy = true  // dumpInline cleared it
            // 2) push image to /tmp
            let remote = "/tmp/snoopdoor_flash.bin"
            statusLine = "Uploading image…"
            try await adb.push(data, to: remote)
            // 3) write to partition
            statusLine = "Writing \(lp.p.name)…"
            let w = try await adb.shell("dd if=\(remote) of=\(lp.p.byNamePath) bs=65536 2>&1; echo RC=$?")
            logln("dd: \(w)")
            guard w.contains("RC=0") else { statusLine = "Write failed (see log)"; return false }
            // 4) verify: read back len bytes and CRC-compare
            statusLine = "Verifying…"
            let want = CRC32.checksum(data)
            let back = try await adb.execCollect("dd if=\(lp.p.byNamePath) bs=65536 count=\((data.count + 65535) / 65536) 2>/dev/null")
            let have = CRC32.checksum(back.prefix(data.count))
            if have == want {
                statusLine = "Flashed \(lp.p.name) OK (CRC 0x\(String(want, radix: 16)))"
                logln(statusLine); return true
            } else {
                statusLine = "VERIFY MISMATCH want 0x\(String(want,radix:16)) got 0x\(String(have,radix:16)) — restore from backup!"
                logln(statusLine); return false
            }
        } catch {
            statusLine = "Flash failed: \(error.localizedDescription)"; logln(statusLine); return false
        }
    }

    private func dumpInline(_ lp: LivePartition) async -> URL? {
        busy = false                     // let dump() run
        let u = await dump(lp)
        return u
    }

    /// Make adb-over-TCP persistent across reboot (needs an existing session).
    func persistAdbTcp() async {
        guard !busy else { return }
        busy = true; defer { busy = false }
        do {
            let s = try await adb.shell("""
            mount -o remount,rw / 2>/dev/null; \
            sed -i 's/^#\\(ADB_TRANSPORT_PORT=5555\\)/\\1/' /etc/init.d/adbd; \
            grep ADB_TRANSPORT_PORT /etc/init.d/adbd
            """)
            logln("persistAdbTcp: \(s)")
            statusLine = "adb-TCP persistence set (reboot to take effect)"
        } catch { statusLine = "persist failed: \(error.localizedDescription)" }
    }
}
