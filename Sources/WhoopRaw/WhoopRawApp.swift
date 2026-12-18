import SwiftUI

@main
struct WhoopRawApp: App {
    @StateObject private var ble = WhoopBluetoothManager()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(ble)
        }
    }
}
