import SwiftUI
import UniformTypeIdentifiers

struct FlashView: View {
    @EnvironmentObject var dev: DeviceController
    @State private var picked: URL?
    @State private var target: DeviceController.LivePartition?
    @State private var showPicker = false
    @State private var confirmText = ""
    @State private var showConfirm = false

    var body: some View {
        NavigationStack {
            Form {
                if !dev.connected {
                    Text("Connect first.").foregroundStyle(.secondary)
                } else {
                    Section("Image") {
                        Button(picked?.lastPathComponent ?? "Choose image…") { showPicker = true }
                        if let u = picked { Text(u.path).font(.caption2.monospaced()).foregroundStyle(.secondary) }
                    }
                    Section("Target partition") {
                        Picker("Partition", selection: $target.animation()) {
                            Text("—").tag(DeviceController.LivePartition?.none)
                            ForEach(dev.partitions) { lp in
                                Text("\(lp.p.name)\(lp.p.risky ? "  ⚠︎" : "")").tag(Optional(lp))
                            }
                        }
                        if let t = target, t.p.risky {
                            Label("Boot-chain partition — a bad write needs Allwinner FEL USB recovery. Have it ready.",
                                  systemImage: "exclamationmark.triangle.fill")
                                .font(.caption).foregroundStyle(.orange)
                        }
                    }
                    Section {
                        Button("Flash (backs up first, verifies after)") { showConfirm = true }
                            .disabled(dev.busy || picked == nil || target == nil)
                            .buttonStyle(.borderedProminent)
                    } footer: {
                        Text("A full read-back CRC-32 verify runs after writing. The current partition is dumped to Files before writing.")
                    }
                }
                if dev.busy { ProgressView().frame(maxWidth: .infinity) }
                Section("Status") { Text(dev.statusLine).font(.caption) }
            }
            .navigationTitle("Flash")
            .fileImporter(isPresented: $showPicker, allowedContentTypes: [.data]) { res in
                if case .success(let u) = res { picked = u }
            }
            .alert("Confirm flash", isPresented: $showConfirm) {
                TextField("type the partition name", text: $confirmText)
                Button("Cancel", role: .cancel) {}
                Button("Flash", role: .destructive) {
                    guard let u = picked, let t = target, confirmText == t.p.name else { return }
                    Task {
                        // security-scoped resource for the picked file
                        let needs = u.startAccessingSecurityScopedResource()
                        defer { if needs { u.stopAccessingSecurityScopedResource() } }
                        _ = await dev.flash(u, to: t)
                    }
                }
            } message: {
                Text("Type “\(target?.p.name ?? "")” to confirm writing to \(target?.p.byNamePath ?? "").")
            }
        }
    }
}
