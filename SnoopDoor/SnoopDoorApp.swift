import SwiftUI

@main
struct SnoopDoorApp: App {
    @StateObject private var dev = DeviceController()
    var body: some Scene {
        WindowGroup { RootView().environmentObject(dev) }
    }
}

struct RootView: View {
    @EnvironmentObject var dev: DeviceController
    var body: some View {
        TabView {
            ConnectView().tabItem { Label("Connect", systemImage: "antenna.radiowaves.left.and.right") }
            DumpView().tabItem { Label("Dump", systemImage: "square.and.arrow.down") }
            FlashView().tabItem { Label("Flash", systemImage: "bolt.horizontal") }
            ImageToolsView().tabItem { Label("Image", systemImage: "shippingbox") }
            LiveView().tabItem { Label("Live", systemImage: "video") }
        }
    }
}
