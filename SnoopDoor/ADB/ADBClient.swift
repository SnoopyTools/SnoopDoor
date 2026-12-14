import Foundation
import Network

/// Minimal async ADB-over-TCP client (one stream at a time, which is all the
/// dump/flash flows need). Built on NWConnection.
///
/// UNTESTED against the real device from this environment — written to the AOSP
/// protocol spec and meant to be iterated on-device. Likely tuning points are
/// marked `// DEVICE:`. The happy path assumes ro.adb.secure=0 (no AUTH).
actor ADBClient {
    enum ADBError: Error, LocalizedError {
        case notConnected, handshakeFailed(String), streamRejected(String), timedOut(String), protocolError(String)
        var errorDescription: String? {
            switch self {
            case .notConnected: return "Not connected"
            case .handshakeFailed(let s): return "Handshake failed: \(s)"
            case .streamRejected(let s): return "Device rejected stream: \(s)"
            case .timedOut(let s): return s
            case .protocolError(let s): return "Protocol error: \(s)"
            }
        }
    }

    /// Guards a continuation against being resumed more than once (NWConnection
    /// state can change several times).
    private final class ResumeOnce: @unchecked Sendable {
        private var cont: CheckedContinuation<Void, Error>?
        private let lock = NSLock()
        init(_ c: CheckedContinuation<Void, Error>) { cont = c }
        func resume(throwing e: Error? = nil) {
            lock.lock(); defer { lock.unlock() }
            guard let c = cont else { return }
            cont = nil
            if let e { c.resume(throwing: e) } else { c.resume() }
        }
    }
    private final class ErrBox: @unchecked Sendable {
        private var e: Error?; private let lock = NSLock()
        func set(_ x: Error) { lock.lock(); e = x; lock.unlock() }
        func reason() -> String { lock.lock(); defer { lock.unlock() }
            return e?.localizedDescription ?? "no route or connection refused" }
    }

    private var conn: NWConnection?
    private var nextLocalId: UInt32 = 1
    private(set) var banner: String = ""

    // MARK: transport primitives

    /// Open the TCP connection with an 8s timeout. A refused/unreachable port
    /// shows up as `.waiting`, so we treat "never became ready in 8s" as failure
    /// and surface the OS reason instead of hanging on "Connecting…".
    func openTCP(host: String, port: UInt16) async throws {
        let c = NWConnection(host: .init(host), port: .init(rawValue: port) ?? 5555, using: .tcp)
        self.conn = c
        let box = ErrBox()
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                    let once = ResumeOnce(cont)
                    c.stateUpdateHandler = { st in
                        switch st {
                        case .ready: once.resume()
                        case .waiting(let e): box.set(e)             // keep waiting; timeout decides
                        case .failed(let e): once.resume(throwing: e)
                        case .cancelled: once.resume(throwing: ADBError.notConnected)
                        default: break
                        }
                    }
                    c.start(queue: .global(qos: .userInitiated))
                }
            }
            group.addTask {
                try await Task.sleep(nanoseconds: 8 * 1_000_000_000)
                c.cancel()   // unstick the waiting continuation
                throw ADBError.timedOut("Can't reach \(host):\(port) — \(box.reason()). Is adb-over-TCP enabled on the doorbell, the IP correct, and Local Network permission allowed for SnoopDoor?")
            }
            defer { group.cancelAll() }
            try await group.next()
        }
        conn?.stateUpdateHandler = nil
    }

    /// CNXN handshake with an 8s timeout (TCP open but adbd silent = wrong port/auth).
    func performHandshake() async throws {
        guard let c = conn else { throw ADBError.notConnected }
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { try await self.handshakeInner() }
            group.addTask {
                try await Task.sleep(nanoseconds: 8 * 1_000_000_000)
                c.cancel()
                throw ADBError.timedOut("TCP is open but no adb banner arrived — wrong service/port, or adbd wants an authorised key.")
            }
            defer { group.cancelAll() }
            try await group.next()
        }
    }

    func disconnect() {
        conn?.cancel(); conn = nil
    }

    private func sendRaw(_ data: Data) async throws {
        guard let c = conn else { throw ADBError.notConnected }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            c.send(content: data, completion: .contentProcessed { err in
                if let err { cont.resume(throwing: err) } else { cont.resume() }
            })
        }
    }

    /// Receive exactly `n` bytes.
    private func recvExactly(_ n: Int) async throws -> Data {
        guard let c = conn else { throw ADBError.notConnected }
        var buf = Data(); buf.reserveCapacity(n)
        while buf.count < n {
            let need = n - buf.count
            let chunk: Data = try await withCheckedThrowingContinuation { cont in
                c.receive(minimumIncompleteLength: 1, maximumLength: need) { data, _, isComplete, err in
                    if let err { cont.resume(throwing: err); return }
                    if let data, !data.isEmpty { cont.resume(returning: data) }
                    else if isComplete { cont.resume(throwing: ADBError.protocolError("connection closed")) }
                    else { cont.resume(returning: Data()) }
                }
            }
            buf.append(chunk)
        }
        return buf
    }

    private func send(_ cmd: ADBCommand, _ a0: UInt32, _ a1: UInt32, _ payload: Data = Data()) async throws {
        try await sendRaw(ADBMessage(command: cmd, arg0: a0, arg1: a1, payload: payload).encoded())
    }

    private struct Frame { let cmd: UInt32; let a0: UInt32; let a1: UInt32; let payload: Data }

    private func recvFrame() async throws -> Frame {
        let hdr = try await recvExactly(24)
        guard let h = ADBMessage.header(from: hdr) else { throw ADBError.protocolError("bad header") }
        let payload = h.len > 0 ? try await recvExactly(Int(h.len)) : Data()
        return Frame(cmd: h.cmd, a0: h.arg0, a1: h.arg1, payload: payload)
    }

    // MARK: handshake / auth

    private func handshakeInner() async throws {
        try await send(.cnxn, ADBConst.version, ADBConst.maxData,
                       ADBConst.systemIdentity.data(using: .utf8)!)
        var authAttempts = 0
        while true {
            let f = try await recvFrame()
            switch ADBCommand(rawValue: f.cmd) {
            case .cnxn:
                banner = String(data: f.payload, encoding: .utf8) ?? ""
                return
            case .auth:
                authAttempts += 1
                guard authAttempts <= 2 else { throw ADBError.handshakeFailed("auth not accepted (device likely requires a pre-authorised key)") }
                // DEVICE: only reached if ro.adb.secure=1. Sign the 20-byte token.
                let sig = try ADBAuthKey.shared.sign(token: f.payload)
                try await send(.auth, ADBAuthType.signature.rawValue, 0, sig)
                // if it fails again, offer our public key (would need on-device accept)
            default:
                throw ADBError.handshakeFailed("unexpected 0x\(String(f.cmd, radix: 16))")
            }
        }
    }

    // MARK: stream services

    /// Open a service ("exec:...", "shell:...", "sync:"), returns (localId, remoteId).
    private func openStream(_ service: String) async throws -> (UInt32, UInt32) {
        let localId = nextLocalId; nextLocalId += 1
        try await send(.open, localId, 0, (service + "\u{0}").data(using: .utf8)!)
        let f = try await recvFrame()
        switch ADBCommand(rawValue: f.cmd) {
        case .okay: return (localId, f.a0)       // a0 = remote id
        case .clse: throw ADBError.streamRejected(service)
        default:    throw ADBError.protocolError("open: unexpected 0x\(String(f.cmd, radix: 16))")
        }
    }

    /// Read a raw service stream (exec:) to completion and return all bytes.
    /// Used for binary dumps (exec:dd ...) so stdout isn't PTY-mangled.
    /// (Collects in memory — fine for these partition sizes; a 16 MB full dump
    /// is a few MB of RAM. Switch to a file-backed sink later if needed.)
    func execCollect(_ command: String) async throws -> Data {
        let (localId, remoteId) = try await openStream("exec:" + command)
        var out = Data()
        while true {
            let f = try await recvFrame()
            switch ADBCommand(rawValue: f.cmd) {
            case .wrte:
                out.append(f.payload)
                try await send(.okay, localId, remoteId)
            case .clse:
                try await send(.clse, localId, remoteId)
                return out
            case .okay:
                continue
            default:
                throw ADBError.protocolError("exec: unexpected 0x\(String(f.cmd, radix: 16))")
            }
        }
    }

    /// Run a shell command and return its combined output as text.
    func shell(_ command: String) async throws -> String {
        let out = try await execCollect(command)
        return String(data: out, encoding: .utf8) ?? ""
    }

    // MARK: sync (push a file to the device)

    /// Push `data` to `remotePath` (regular file, e.g. /tmp/img.bin) via sync SEND.
    func push(_ data: Data, to remotePath: String, mode: Int = 0o644) async throws {
        let (localId, remoteId) = try await openStream("sync:")
        func syncSend(_ id: String, _ payload: Data) async throws {
            var m = Data(id.utf8); m.appendU32(UInt32(payload.count)); m.append(payload)
            try await wrte(m, localId, remoteId)
        }
        // SEND "<path>,<mode>"
        let spec = "\(remotePath),\(mode)"
        try await syncSend("SEND", Data(spec.utf8))
        // DATA chunks (<=64KB)
        var off = 0
        let chunk = 64 * 1024
        while off < data.count {
            let end = min(off + chunk, data.count)
            var m = Data("DATA".utf8)
            m.appendU32(UInt32(end - off))
            m.append(data.subdata(in: off..<end))
            try await wrte(m, localId, remoteId)
            off = end
        }
        // DONE <mtime>
        var done = Data("DONE".utf8); done.appendU32(UInt32(Date().timeIntervalSince1970))
        try await wrte(done, localId, remoteId)
        // expect OKAY sub-response
        _ = try await drainUntilClose(localId, remoteId)
    }

    /// Send a WRTE and wait for the matching OKAY.
    private func wrte(_ payload: Data, _ localId: UInt32, _ remoteId: UInt32) async throws {
        try await send(.wrte, localId, remoteId, payload)
        while true {
            let f = try await recvFrame()
            switch ADBCommand(rawValue: f.cmd) {
            case .okay: return
            case .wrte: try await send(.okay, localId, remoteId)   // device chatter
            case .clse: throw ADBError.streamRejected("closed mid-write")
            default: continue
            }
        }
    }

    private func drainUntilClose(_ localId: UInt32, _ remoteId: UInt32) async throws -> Data {
        var out = Data()
        while true {
            let f = try await recvFrame()
            switch ADBCommand(rawValue: f.cmd) {
            case .wrte: out.append(f.payload); try await send(.okay, localId, remoteId)
            case .clse: try await send(.clse, localId, remoteId); return out
            case .okay: continue
            default: return out
            }
        }
    }
}
