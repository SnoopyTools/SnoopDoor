import SwiftUI

struct DumpView: View {
    @EnvironmentObject var dev: DeviceController
    @State private var lastDump: URL?

    var body: some View {
        NavigationStack {
            List {
                if !dev.connected {
                    Text("Connect to the doorbell first.").foregroundStyle(.secondary)
                } else {
                    Section("Partitions (/dev/by-name)") {
                        ForEach(dev.partitions) { lp in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(lp.p.name).font(.body.monospaced())
                                    Text(lp.p.kind).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if let s = lp.sizeBytes { Text("\(s/1024) KiB").font(.caption.monospaced()) }
                                Button("Dump") { Task { lastDump = await dev.dump(lp) } }
                                    .buttonStyle(.borderedProminent).disabled(dev.busy)
                            }
                        }
                    }
                    Section("Full backup") {
                        Text("Dump rootfs + rootfs2 + system + boot + boot2 before any flash.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if dev.busy { ProgressView().frame(maxWidth: .infinity) }
                if let u = lastDump {
                    Section("Last dump") {
                        Text(u.lastPathComponent).font(.caption.monospaced())
                        ShareLink("Export", item: u)
                    }
                }
                Section("Status") { Text(dev.statusLine).font(.caption) }
            }
            .navigationTitle("Dump")
            .toolbar { Button { Task { await dev.refreshPartitions() } } label: { Image(systemName: "arrow.clockwise") } }
        }
    }
}
