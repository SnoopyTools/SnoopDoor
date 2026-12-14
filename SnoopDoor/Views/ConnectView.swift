import SwiftUI

struct ConnectView: View {
    @EnvironmentObject var dev: DeviceController
    var body: some View {
        NavigationStack {
            Form {
                Section("Doorbell (adb over Wi-Fi)") {
                    TextField("IP address", text: $dev.host)
                        .keyboardType(.decimalPad).textInputAutocapitalization(.never)
                    TextField("Port", text: $dev.port).keyboardType(.numberPad)
                    HStack {
                        if dev.connected {
                            Button("Disconnect", role: .destructive) { Task { await dev.disconnect() } }
                            Spacer(); Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        } else {
                            Button("Connect") { Task { await dev.connect() } }.disabled(dev.busy)
                        }
                    }
                }
                if dev.connected {
                    Section("Device") {
                        Text(dev.banner).font(.caption.monospaced()).textSelection(.enabled)
                        Button("Make adb-TCP persistent (survives reboot)") { Task { await dev.persistAdbTcp() } }
                    }
                }
                Section("Enabling adb over Wi-Fi") {
                    Text("""
                    First time only, one USB-adb session on a PC:
                      adb shell "sed -i 's/^#\\(ADB_TRANSPORT_PORT=5555\\)/\\1/' /etc/init.d/adbd"
                      adb shell "mount -o remount,rw / ; sync" ; adb reboot
                    After reboot the doorbell listens on TCP 5555. Then connect above.
                    """).font(.caption)
                }
                Section("Status") {
                    Text(dev.statusLine).font(.caption)
                }
                Section("Log") {
                    if dev.log.isEmpty {
                        Text("—").font(.caption).foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(dev.log.suffix(12).enumerated()), id: \.offset) { _, line in
                            Text(line).font(.caption2.monospaced()).textSelection(.enabled)
                        }
                    }
                }
            }
            .navigationTitle("SnoopDoor")
        }
    }
}
