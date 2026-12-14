import SwiftUI

/// EXPERIMENTAL. Native live-view needs the VCTP2P stack (KCP transport +
/// openfec FEC + HEVC) and, on the control channel, HZCrypt (AES-128-CBC).
/// Two realistic paths, neither finished:
///   1. Serve the cloud config with enable_encryption=0 (see the PC-side
///      fake_ota_server.py) to drop P2P to plaintext, then decode ff73=HEVC /
///      ff27=audio-FEC frames. Needs the config-off behaviour confirmed on-wire.
///   2. HEVC-divert via the cam_divert LD_PRELOAD shim (needs one USB session),
///      which mirrors already-encoded HEVC to the LAN for the app to decode with
///      VTDecompressionSession.
/// This screen is a placeholder wiring point; the decode pipeline is not built.
struct LiveView: View {
    @EnvironmentObject var dev: DeviceController
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label("Live-view is experimental and not yet functional.",
                          systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                Section("Plan") {
                    Text("""
                    • HZCrypt = AES-128-CBC on the control channel (key via an MD5 step).
                    • The cloud config has enable_encryption / enable_encryption2 /
                      enable_tls_encryption / heartbeat_xor_encryption toggles.
                    • Preferred path: run fake_ota_server.py, serve those as 0, and if the
                      device honours it the P2P media (ff73=HEVC, ff27=audio) is plaintext
                      and can be decoded with VTDecompressionSession.
                    • Fallback: cam_divert HEVC mirror (one USB session).
                    """).font(.caption)
                }
                Section("Next to build") {
                    Text("KCP reassembly → openfec recovery → HEVC NAL framing → VideoToolbox.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Live (experimental)")
        }
    }
}
